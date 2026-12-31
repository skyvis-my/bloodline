// Native Admin product export: the six pinned declarations in ./product-export-cases.mjs, taken
// byte for byte from the commit in ../../sources.json and run against the market server only, the
// way the rest of native/ works. The Jest runner, its database snapshot and the in-process module
// registry are replaced here by seeding through Admin HTTP, so every setup request below sends the
// pinned body and reads the pinned envelope key: a server that refuses it fails the case instead
// of being handed a substitute shape.
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {afterEach, beforeEach, describe} from "node:test"
import {cases} from "./product-export-cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// integration-tests/helpers/fixtures.ts, transcribed without its type annotation. The exported
// columns come straight out of these bodies, so the whole default body is sent.
const getProductFixture = (overrides) => ({
  title: "Test fixture",
  description: "test-product-description",
  status: "draft",
  images: [{url: "test-image.png"}, {url: "test-image-2.png"}],
  options: [{title: "size", values: ["large", "small"]}, {title: "color", values: ["green"]}],
  variants: [{
    title: "Test variant",
    prices: [
      {currency_code: "usd", amount: 100},
      {currency_code: "eur", amount: 45},
      {currency_code: "dkk", amount: 30},
    ],
    options: {size: "large", color: "green"},
  }],
  ...overrides,
})

// The pinned suite decodes the exported file with json-2-csv csv2json, whose default parseValue is
// JSON.parse on every field. That package is not a dependency of this harness and adding it would
// edit the shared upstream/package.json, so this keeps the same RFC 4180 splitting and the same
// JSON.parse-with-string-fallback typing, including "" staying "" and true becoming true.
const typed = (value) => {
  try { return JSON.parse(value) } catch { return value }
}
function csv2json(text) {
  const rows = []
  let row = [], value = "", quoted = false, at = 0
  while (at < text.length) {
    const char = text[at]
    if (quoted) {
      if (char !== "\"") { value += char; at++; continue }
      if (text[at + 1] === "\"") { value += "\""; at += 2; continue }
      quoted = false; at++; continue
    }
    if (char === "\"" && value === "") { quoted = true; at++; continue }
    if (char === ",") { row.push(value); value = ""; at++; continue }
    if (char === "\r") { at++; continue }
    if (char === "\n") { row.push(value); rows.push(row); row = []; value = ""; at++; continue }
    value += char; at++
  }
  if (value !== "" || row.length) { row.push(value); rows.push(row) }
  const header = rows.shift() ?? []
  return rows.map((fields) => Object.fromEntries(header.map((name, index) => [name, typed(fields[index] ?? "")])))
}

// Upstream getCSVContents maps the notification file URL onto a file in the Jest host's temporary
// directory, reads it and deletes it. The native server keeps the exported sheet in its own
// artifact store and answers GET /admin/uploads/:id with the record, so the URL is fetched over
// Admin HTTP instead and the stored text is decoded here. The id and timestamp replacement is the
// upstream one, which is what keeps the pinned assertions value independent.
const normalise = (row) => {
  const copy = {...row}
  for (const col of Object.keys(copy)) {
    if (col.includes("Updated At") || col.includes("Created At") || col.includes("Deleted At")) {
      copy[col] = "<DateTime>"
    }
    if (col.includes("Id") || col.startsWith("Product Category ")) {
      copy[col] = "<ID>"
    }
  }
  return copy
}
const getCSVContents = async (url) => {
  const {data} = await api.get(url, adminHeaders)
  const content = typeof data === "string" ? data : data?.artifact?.content ?? data?.content
  assert.equal(typeof content, "string", "native answered no sheet for " + url)
  return csv2json(content).map(normalise)
}

// The original suite blocks on the in-process event bus until the notification subscriber of
// export-products finishes. There is no bus here, so the wait observes the row that subscriber
// writes: a new record in the Admin notification feed. The snapshot is taken when the body
// subscribes, before its export request, because this shared server has no route to empty the feed
// and a leftover row from another suite must not settle the wait. A server whose subscriber never
// runs fails the case on the event it is waiting for rather than hanging.
const BUDGET = 20000
const Modules = {NOTIFICATION: "notification"}
const CommonEvents = {CREATED: "created"}
const feed = async () => {
  const {data} = await api.get("/admin/notifications", adminHeaders).catch(() => ({}))
  return (data?.notifications ?? []).map(({id}) => id)
}
const eventBus = {
  async wait() {
    const seen = new Set(await feed())
    const started = Date.now()
    for (;;) {
      if ((await feed()).some((id) => !seen.has(id))) return
      if (Date.now() - started > BUDGET) {
        assert.fail("native emitted no notification.created for the product export")
      }
      await new Promise((resolve) => setTimeout(resolve, 250))
    }
  },
}
const TestEventUtils = {
  waitSubscribersExecution(event, bus) {
    assert.equal(event, Modules.NOTIFICATION + ".notification." + CommonEvents.CREATED,
      "the runner can only observe the notification created subscriber")
    return bus.wait()
  },
}

// Medusa restores its database snapshot between cases. This server cannot roll back, so every
// pinned beforeAll record is recreated per case and the rows a body minted are unwound afterwards.
const creates = {
  "/admin/products": "product",
  "/admin/regions": "region",
  "/admin/collections": "collection",
  "/admin/shipping-profiles": "shipping_profile",
  "/admin/product-types": "product_type",
  "/admin/product-categories": "product_category",
  "/admin/product-tags": "product_tag",
  "/admin/sales-channels": "sales_channel",
}
const baseProduct = {}, proposedProduct = {}, baseRegion = {}, baseCollection = {}
const publishedCollection = {}, baseType = {}, baseCategory = {}
const baseTag1 = {}, baseTag2 = {}, newTag = {}, shippingProfile = {}
const created = []
const empty = (row) => {
  for (const key of Object.keys(row)) delete row[key]
}
const create = async (path, body, target, ...keys) => {
  const {data} = await api.post(path, body, adminHeaders)
  const row = keys.map((key) => data[key]).find((record) => record?.id)
  assert.ok(row?.id, "native refused " + JSON.stringify(body))
  if (target) { empty(target); Object.assign(target, row) }
  return row
}

// Both the setup and the cases create records through api.post, so the deletion list is collected
// from the responses in creation order and unwound last-created-first.
api.interceptors.response.use((response) => {
  if (response.config.method !== "post") return response
  const route = (response.config.url ?? "").split("?")[0]
  const key = creates[route]
  const id = response.data[key]?.id ?? response.data.category?.id
  if (key && id) created.push(route + "/" + id)
  return response
})

describe("native Admin product export", () => {
  const seed = async () => {
    await create("/admin/regions", {name: "Test region", currency_code: "USD"}, baseRegion, "region")
    await create("/admin/collections", {title: "base-collection"}, baseCollection, "collection")
    await create("/admin/collections", {title: "proposed-collection"}, publishedCollection, "collection")
    await create("/admin/shipping-profiles", {name: "Test", type: "default"}, shippingProfile, "shipping_profile")
    await create("/admin/product-types", {value: "test-type"}, baseType, "product_type")
    await create("/admin/product-categories", {name: "Test", is_internal: false, is_active: true},
      baseCategory, "product_category", "category")
    await create("/admin/product-tags", {value: "tag-123"}, baseTag1, "product_tag")
    await create("/admin/product-tags", {value: "tag-456"}, baseTag2, "product_tag")
    await create("/admin/product-tags", {value: "new-tag"}, newTag, "product_tag")
    await create("/admin/products", getProductFixture({
      title: "Base product",
      description: "test-product-description\ntest line 2",
      shipping_profile_id: shippingProfile.id,
      collection_id: baseCollection.id,
      type_id: baseType.id,
      categories: [{id: baseCategory.id}],
      tags: [{id: baseTag1.id}, {id: baseTag2.id}],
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
        {
          title: "Test variant 2",
          prices: [
            {currency_code: "usd", amount: 200},
            {currency_code: "eur", amount: 65},
            {currency_code: "dkk", amount: 50},
          ],
          options: {size: "small", color: "green"},
        },
      ],
    }), baseProduct, "product")
    await create("/admin/products", getProductFixture({
      title: "Proposed product",
      status: "proposed",
      tags: [{id: newTag.id}],
      type_id: baseType.id,
      shipping_profile_id: shippingProfile.id,
    }), proposedProduct, "product")
  }
  const cleanup = async () => {
    while (created.length) await api.delete(created.pop(), adminHeaders).catch(() => {})
  }
  beforeEach(async () => {
    await cleanup()
    // Restore the empty catalog and feed used by the upstream database snapshot.
    const {data} = await api.get("/admin/products?limit=200", adminHeaders)
    for (const row of data.products) await api.delete("/admin/products/" + row.id, adminHeaders)
    assert.ok(process.env.CATALOG_FIXTURE_PASSWORD)
    execFileSync("psql", ["-Xq", "-v", "ON_ERROR_STOP=1", "-U", "catalog_fixture",
      "-c", "DELETE FROM public.catalog_fixture_notices"], {
      env: {...process.env, PGPASSWORD: process.env.CATALOG_FIXTURE_PASSWORD},
    })
    await seed()
  })
  afterEach(() => cleanup())
  cases({api, adminHeaders, baseProduct, proposedProduct, baseRegion, baseTag1, baseTag2,
    shippingProfile, Modules, CommonEvents, TestEventUtils, eventBus, getCSVContents, getProductFixture})
})
