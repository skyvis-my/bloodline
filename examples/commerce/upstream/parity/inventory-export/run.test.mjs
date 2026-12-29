import {after,afterEach,before,beforeEach,describe} from "node:test"
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {readFileSync,rmSync} from "node:fs"
import path from "node:path"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// @medusajs/utils exports these two as enums; the pinned spec only reads those members.
const Modules = {NOTIFICATION: "notification"}
const CommonEvents = {CREATED: "created"}
const CREATED_EXPORT = `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`

const TestEventUtils = {
  waitSubscribersExecution(event, bus) {
    assert.equal(event, CREATED_EXPORT, "the pinned spec waits on the created notification only")
    return bus.waitFor(event)
  },
}

// The pinned integration-tests helper, kept as written apart from its TypeScript cast.
function getProductFixture(overrides) {
  return {
    title: "Test fixture",
    description: "test-product-description",
    status: "draft",
    images: [{ url: "test-image.png" }, { url: "test-image-2.png" }],
    options: [
      { title: "size", values: ["large", "small"] },
      { title: "color", values: ["green"] },
    ],
    variants: [
      {
        title: "Test variant",
        prices: [
          { currency_code: "usd", amount: 100 },
          { currency_code: "eur", amount: 45 },
          { currency_code: "dkk", amount: 30 },
        ],
        options: { size: "large", color: "green" },
      },
    ],
    ...(overrides ?? {}),
  }
}

// json-2-csv splits outside quotes, unwraps doubled quotes inside them, reads a digit-only
// cell back as a number, and hands an empty cell back as an empty string. The leading zero
// is what keeps a UPC textual, and json-2-csv does not widen a cell that starts with one.
function csv2json(text) {
  const rows = []
  let row = [], cell = "", quoted = false
  for (let at = 0; at < text.length; at++) {
    const char = text[at]
    if (quoted) {
      if (char !== '"') cell += char
      else if (text[at + 1] === '"') cell += '"', at++
      else quoted = false
      continue
    }
    if (char === '"') quoted = true
    else if (char === ",") row.push(cell), cell = ""
    else if (char === "\r") continue
    else if (char === "\n") row.push(cell), rows.push(row), row = [], cell = ""
    else cell += char
  }
  if (cell !== "" || row.length) row.push(cell), rows.push(row)
  const [head, ...body] = rows
  return body.map((values) => Object.fromEntries(head.map((key, at) => {
    const cell = values[at] ?? ""
    return [key, /^-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][-+]?\d+)?$/.test(cell) ? Number(cell) : cell]
  })))
}

// Upstream reads the exported sheet off the disk the local file provider wrote it to. That
// provider keeps the application's static folder under the staged Medusa root and labels the
// file with its default backend URL, which the original helper rewrites onto the same folder.
function sheetReader() {
  const medusaRoot = path.resolve(path.dirname(process.env.MARKET_FIXTURES), "..", "medusa")
  return async (filePath) => {
    const asLocalPath = filePath.replace("http://localhost:9000", medusaRoot)
    const fileContent = readFileSync(asLocalPath, { encoding: "utf-8" })
    rmSync(asLocalPath, { force: true })
    return csv2json(fileContent)
  }
}

// The original wait subscribes to the in-process event bus and settles once the export
// subscriber finishes. The runner has Admin HTTP only, so it settles on the notification row
// those subscribers write, read back through the list endpoint the cases assert on next.
function notificationBus({api, adminHeaders}) {
  const listed = async () =>
    (await api.get("/admin/notifications", adminHeaders)).data.notifications ?? []
  let waiting = true
  async function waitFor(event) {
    const known = new Set((await listed()).map(({id}) => id))
    waiting = true
    for (let tick = 0; tick < 100; tick++) {
      await new Promise((settle) => setTimeout(settle, 200))
      if (!waiting) return
      const fresh = (await listed()).filter(({id}) => !known.has(id))
      // The notification is complete once the workflow has attached the exported file.
      if (fresh.some((row) => row.data?.file?.url)) return
    }
  }
  return {waitFor, stop() { waiting = false }}
}

// The original beforeAll ends with dbUtils.snapshot() and every case starts from it. The
// runner rebuilds that starting point between cases: the items and products each case adds go
// back out through the same Admin endpoints that created them, and the notification table,
// which no public endpoint clears, goes back out through the disposable database.
function quiet({name, api, adminHeaders}) {
  const database = name === "market" ? "postgres" : "medusa"
  const statement = name === "market" ? "DELETE FROM market.notifications" : "DELETE FROM notification"
  return execFileSync("psql", ["-Xq", "-v", "ON_ERROR_STOP=1", "-d", database, "-c", statement],
    {encoding: "utf8"})
}

for (const server of directories()) {
  const {name, api, adminHeaders} = server
  const stockLocation1 = {}, stockLocation2 = {}, inventoryItem1 = {}, inventoryItem2 = {}
  const bus = notificationBus(server)
  // The staged Medusa application seeds two tracked products, so an unfiltered export carries
  // them alongside these rows; the original suite runs on a database holding only these two.
  const shelf = [
    {item: inventoryItem1, sku: "SHIRT", title: "Shirt",
     levels: [{at: stockLocation1, stocked: 10, incoming: 5}, {at: stockLocation2, stocked: 20}]},
    {item: inventoryItem2, sku: "PANTS", title: "Pants",
     levels: [{at: stockLocation2, stocked: 30}]},
  ]
  const standing = new Set()
  const added = {items: [], products: []}
  let tracked

  describe(name + " Admin inventory export", () => {
    before(async () => {
      Object.assign(stockLocation1,
        (await api.post("/admin/stock-locations", {name: "Location 1"}, adminHeaders)).data.stock_location)
      Object.assign(stockLocation2,
        (await api.post("/admin/stock-locations", {name: "Location 2"}, adminHeaders)).data.stock_location)
      for (const {item, sku, title, levels} of shelf) {
        // Medusa takes the levels inline with the item. Market registers the item by sku and
        // files each level on its own, and has no incoming quantity on a level.
        const created = name === "market"
          ? {sku}
          : {sku, title, location_levels: levels.map(({at, stocked, incoming}) =>
            ({location_id: at.id, stocked_quantity: stocked, ...(incoming ? {incoming_quantity: incoming} : {})}))}
        Object.assign(item, (await api.post("/admin/inventory-items", created, adminHeaders)).data.inventory_item)
        standing.add(item.id)
        if (name !== "market") continue
        for (const {at, stocked} of levels) {
          await api.post("/admin/inventory-items/" + item.id + "/location-levels",
            {location_id: at.id, stocked_quantity: stocked}, adminHeaders)
        }
      }
      tracked = api.interceptors.response.use((response) => {
        const item = response.data?.inventory_item?.id
        const product = response.data?.product?.id
        // Only the rows a case adds are retired later, so the standing fixture is skipped.
        if (item && !standing.has(item)) added.items.push(item)
        if (product && !standing.has(product)) added.products.push(product)
        return response
      })
    })
    after(() => api.interceptors.response.eject(tracked))
    beforeEach(async () => {
      for (const id of added.products.splice(0)) await api.delete("/admin/products/" + id, adminHeaders)
      for (const id of added.items.splice(0)) await api.delete("/admin/inventory-items/" + id, adminHeaders)
      quiet(server)
    })
    // The original afterEach drops the in-process listeners between cases.
    afterEach(() => bus.stop())
    cases({api, adminHeaders, inventoryItem1, inventoryItem2, stockLocation1,
      Modules, CommonEvents, TestEventUtils, eventBus: bus,
      getCSVContents: sheetReader(), getProductFixture})
  })
}
