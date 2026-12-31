// Inventory import survey at the pin (Medusa 099ee0fc6e36300f7b5d654fbfd157ab573014e9):
//   - No inventory import HTTP contract exists. The Admin inventory-items route tree holds
//     only export: packages/medusa/src/api/admin/inventory-items/export/route.ts, and
//     `git grep -nE "inventory-items/import"` over packages/medusa/src/api and www returns
//     nothing.
//   - The only import surface is products: packages/medusa/src/api/admin/products/import/route.ts,
//     products/import/[transaction_id]/confirm/route.ts, products/imports/route.ts and
//     products/imports/[transaction_id]/confirm/route.ts, which is what the market allowlists at
//     examples/commerce/upstream/routes.txt:371-374.
//   - There is no /admin/batch-jobs route at the pin: no such directory under
//     packages/medusa/src/api/admin and no route registration for it in packages. The surviving
//     mention is the note at integration-tests/http/__tests__/product/admin/product-import.spec.ts:247,
//     "The batch endpoints moved to the domain routes (admin/batch-jobs -> /admin/products/import)".
//   So inventory enters through POST /admin/inventory-items, POST /admin/inventory-items/:id and
//   the nested variants[].inventory_items links, not through an import job.
import {after, afterEach, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {cases} from "./export-cases.mjs"
import {listAll} from "./paged.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

// Native means the market server only.
const [{api, adminHeaders}] = directories()

// @medusajs/utils exports these two as enums; the pinned bodies only read these members.
const Modules = {NOTIFICATION: "notification"}
const CommonEvents = {CREATED: "created"}
const CREATED_EXPORT = `${Modules.NOTIFICATION}.notification.${CommonEvents.CREATED}`

const TestEventUtils = {
  waitSubscribersExecution(event, bus) {
    assert.equal(event, CREATED_EXPORT, "the pinned bodies wait on the created notification only")
    return bus.waitFor(event)
  },
}

// json-2-csv is not installed under examples/commerce/upstream, so the reader keeps its three
// behaviors the bodies depend on: quotes are split outside and unwrapped inside, a digit-only
// cell comes back as a number, and an empty cell stays an empty string. The leading zero is what
// keeps a UPC textual, and a cell that starts with one is never widened to a number.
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

// The pinned integration-tests/helpers/fixtures.ts builder, kept as written apart from its cast.
function getProductFixture(overrides) {
  return {
    title: "Test fixture",
    description: "test-product-description",
    status: "draft",
    images: [{url: "test-image.png"}, {url: "test-image-2.png"}],
    options: [
      {title: "size", values: ["large", "small"]},
      {title: "color", values: ["green"]},
    ],
    variants: [
      {
        title: "Test variant",
        prices: [
          {currency_code: "usd", amount: 100},
          {currency_code: "eur", amount: 45},
          {currency_code: "dkk", amount: 30},
        ],
        options: {size: "large", color: "green"},
      },
    ],
    ...(overrides ?? {}),
  }
}

// Upstream waits on the in-process event bus and then reads the sheet off the temp folder that
// the local file provider wrote. The runner has Admin HTTP only: the market files the notification
// inside the export request (native/admin/catalog/imports.sql:334-342), so the wait settles on the
// notification row carrying the attachment, and the artifact comes back through the download route
// the notification names, parsed in memory instead of from disk (fs and os are not seams here).
function notificationBus() {
  const listed = async () =>
    (await api.get("/admin/notifications", adminHeaders)).data.notifications ?? []
  let waiting = true
  async function waitFor() {
    const known = new Set((await listed()).map(({id}) => id))
    waiting = true
    for (let tick = 0; tick < 25; tick++) {
      if (!waiting) return
      const fresh = (await listed())
        .filter((row) => !known.has(row.id) && row.data?.file?.url)
      if (fresh.length) return
      await new Promise((settle) => setTimeout(settle, 200))
    }
  }
  return {waitFor, stop() { waiting = false }}
}

const bus = notificationBus()

const readCSV = async (filePath) => {
  const response = await api.get(filePath,
    {...adminHeaders, responseType: "text", transformResponse: [(text) => text]})
  const sheet = String(response.data)
  // The upstream helper removes the file it just read; the market artifact is retired the same way.
  const artifact = decodeURIComponent(filePath.split("/").pop()).replace(/-inventory-item-exports\.csv$/, "")
  await api.delete("/admin/uploads/" + artifact, adminHeaders).catch(() => {})
  return csv2json(sheet)
}

describe("native Admin inventory export", () => {
  const stockLocation1 = {}, stockLocation2 = {}, inventoryItem1 = {}, inventoryItem2 = {}
  // Bodies 3 and 4 create products, and each product drags its own inventory item along, so the
  // rows a case adds are retired before the next one runs.
  const added = {products: []}
  let tracked
  const shelf = (row) => row.location_id ?? row.location
  // The two rows the original beforeAll leaves behind, filed the way it filed them.
  const seeding = [
    [inventoryItem1, "SHIRT", "Shirt", [[stockLocation1, 10], [stockLocation2, 20]]],
    [inventoryItem2, "PANTS", "Pants", [[stockLocation2, 30]]],
  ]

  const listedLevels = async (item) => {
    const data = await api.get(`/admin/inventory-items/${item}/location-levels`, adminHeaders)
      .then((response) => response.data, () => ({}))
    return data.inventory_levels ?? data.location_levels ?? []
  }
  const dropLevels = async (item) => {
    const rows = await listedLevels(item)
    if (!rows.length) return
    await api.post(`/admin/inventory-items/${item}/location-levels/batch`,
      {delete: rows.map((row) => row.id), force: true}, adminHeaders).catch(() => {})
    for (const row of await listedLevels(item))
      await api.delete(`/admin/inventory-items/${item}/location-levels/${shelf(row)}`, adminHeaders).catch(() => {})
  }
  const file = async (sku, title, levels) => {
    const {data} = await api.post("/admin/inventory-items",
      {sku, title, location_levels: levels.map(([location, stocked]) =>
        ({location_id: location.id, stocked_quantity: stocked}))}, adminHeaders)
    return data.inventory_item
  }

  before(async () => {
    Object.assign(stockLocation1,
      (await api.post("/admin/stock-locations", {name: "Location 1"}, adminHeaders)).data.stock_location)
    Object.assign(stockLocation2,
      (await api.post("/admin/stock-locations", {name: "Location 2"}, adminHeaders)).data.stock_location)
    // The market level row carries no incoming quantity, so the fixture files the stocked half of
    // the upstream seed; body 1 asserts the export omits an Incoming Quantity column.
    for (const [holder, sku, title, levels] of seeding) Object.assign(holder, await file(sku, title, levels))
    tracked = api.interceptors.response.use((response) => {
      if (response.data?.product?.id) added.products.push(response.data.product.id)
      return response
    })
  })

  after(() => api.interceptors.response.eject(tracked))

  // Upstream replays dbUtils.snapshot() between cases, which leaves the tenant holding exactly the
  // two items above. An unfiltered export carries every item, so the foreign rows go back out first
  // and the "Test" shipping label goes with them: public.shipping_profile is unique on name, and
  // bodies 3 and 4 each post that label.
  beforeEach(async () => {
    // Restore the empty export feed from the upstream snapshot before each HTTP case.
    assert.ok(process.env.INVENTORY_FIXTURE_PASSWORD)
    execFileSync("psql", ["-Xq", "-v", "ON_ERROR_STOP=1", "-U", "inventory_fixture",
      "-c", "DELETE FROM public.inventory_export_notices"], {
      env: {...process.env, PGPASSWORD: process.env.INVENTORY_FIXTURE_PASSWORD},
    })
    for (const id of added.products.splice(0)) await api.delete("/admin/products/" + id, adminHeaders).catch(() => {})
    // A hold keeps its item undeletable, so the holds go before the items: otherwise the retry below
    // is swallowed and the survivor lands in the next case's exact-count assertion.
    const held = await listAll(api, adminHeaders, "/admin/reservations", "reservations").catch(() => [])
    for (const row of held) await api.delete("/admin/reservations/" + row.id, adminHeaders).catch(() => {})
    for (const row of await listAll(api, adminHeaders, "/admin/inventory-items", "inventory_items")) {
      if (row.id === inventoryItem1.id || row.id === inventoryItem2.id) continue
      if (await api.delete("/admin/inventory-items/" + row.id, adminHeaders).then(() => false, () => true)) {
        await dropLevels(row.id)
        await api.delete("/admin/inventory-items/" + row.id, adminHeaders).catch(() => {})
      }
    }
    const profiles = await api.get("/admin/shipping-profiles", adminHeaders)
      .then((response) => response.data.shipping_profiles ?? [], () => [])
    for (const row of profiles.filter((profile) => profile.name === "Test"))
      await api.delete("/admin/shipping-profiles/" + row.id, adminHeaders).catch(() => {})
    for (const [holder, sku, title, levels] of seeding)
      if (!await api.get(`/admin/inventory-items/${holder.id}`, adminHeaders).then(() => true, () => false))
        Object.assign(holder, await file(sku, title, levels))
  })

  // Upstream drops the in-process listeners between cases; the settled wait is per case here.
  afterEach(() => bus.stop())

  cases({api, adminHeaders, inventoryItem1, inventoryItem2, stockLocation1,
    Modules, CommonEvents, TestEventUtils, eventBus: bus,
    getCSVContents: readCSV, getProductFixture})
})
