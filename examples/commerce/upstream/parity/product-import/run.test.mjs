import {afterEach, before, beforeEach, describe} from "node:test"
import assert from "node:assert/strict"
import {readFile} from "node:fs/promises"
import path from "node:path"
import {fileURLToPath} from "node:url"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

const Modules = {NOTIFICATION: "notification"}
const CommonEvents = {CREATED: "created"}

// Upstream reads its CSVs from the spec's __fixtures__ directory. The three files the ported
// bodies use are carried next to this runner byte for byte, so both servers get the same upload.
const __dirname = path.dirname(fileURLToPath(import.meta.url))
const fs = {readFile}

// json-2-csv is not a dependency of this harness. These two functions reproduce the round trip
// the upstream helper performs on the files under test: split on the field delimiter outside
// quotes, keep doubled quotes and quoted newlines, then write the surviving columns back in the
// header order the reader produced, quoting only what needs it.
function splitRows(text, delimiter) {
  const rows = []
  let row = []
  let field = ""
  let quoted = false
  let at = 0
  while (at < text.length) {
    const char = text[at]
    if (quoted) {
      if (char !== '"') { field += char; at += 1; continue }
      if (text[at + 1] === '"') { field += '"'; at += 2; continue }
      quoted = false
      at += 1
      continue
    }
    if (char === '"' && field === "") { quoted = true; at += 1; continue }
    if (char === delimiter) { row.push(field); field = ""; at += 1; continue }
    if (char === "\r") { at += 1; continue }
    if (char === "\n") { row.push(field); rows.push(row); row = []; field = ""; at += 1; continue }
    field += char
    at += 1
  }
  if (field !== "" || row.length) { row.push(field); rows.push(row) }
  return rows
}

function csv2json(text, options = {}) {
  const delimiter = options?.delimiter?.field ?? ","
  const rows = splitRows(text, delimiter)
  const header = rows.shift() ?? []
  return rows.map(values => Object.fromEntries(header.map((key, at) => [key, values[at] ?? ""])))
}

function json2csv(rows, options = {}) {
  const delimiter = options?.delimiter?.field ?? ","
  const keys = []
  for (const row of rows) {
    for (const key of Object.keys(row)) if (!keys.includes(key)) keys.push(key)
  }
  const cell = value => {
    if (value === undefined || value === null) return ""
    const text = String(value)
    return text.includes(delimiter) || text.includes('"') || text.includes("\n") || text.includes("\r")
      ? '"' + text.replaceAll('"', '""') + '"'
      : text
  }
  const lines = rows.map(row => keys.map(key => cell(row[key])).join(delimiter))
  return [keys.map(cell).join(delimiter), ...lines].join("\n")
}

// The columns a product export carries that an import must not accept, and the normalisation
// step from the spec, kept field for field apart from the TypeScript spellings.
const UNALLOWED_EXPORTED_COLUMNS = [
  "Product Is Giftcard",
  "Product Created At",
  "Product Updated At",
  "Product Deleted At",
  "Variant Product Id",
  "Variant Created At",
  "Variant Updated At",
  "Variant Deleted At",
]

function prepareCSVForImport(fileContents, delimiter = ",") {
  const CSVFileAsJSON = csv2json(fileContents, {delimiter: {field: delimiter}})
  CSVFileAsJSON.forEach(row => {
    UNALLOWED_EXPORTED_COLUMNS.forEach(col => {
      delete row[col]
    })
  })

  return json2csv(CSVFileAsJSON)
}

// integration-tests/helpers/fixtures.ts, so the base product both servers start from is the
// upstream one.
const getProductFixture = overrides => ({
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
})

for (const {name, api, adminHeaders} of directories()) describe(name + " Admin product import", () => {
  const ids = ["baseCollection", "baseType", "baseProduct", "baseCategory",
    "baseTag1", "baseTag2", "baseTag3", "newTag", "shippingProfile"]
  const fixture = Object.fromEntries(ids.map(id => [id, {}]))
  const keep = (id, row) => {
    const target = fixture[id]
    for (const key of Object.keys(target)) delete target[key]
    Object.assign(target, row)
  }
  // Each setup sends the pinned request body, so a server that refuses it fails the case
  // instead of being fed a substitute shape.
  const create = async (id, endpoint, body, field) => {
    const {data} = await api.post(endpoint, body, adminHeaders)
    assert.ok(data?.[field]?.id, name + " refused the upstream " + endpoint + " body")
    keep(id, data[field])
  }

  // form-data is not a dependency either. This writes the single part the upstream helper
  // appends: name="file", the fixture filename and the CSV bytes.
  const getUploadReq = file => {
    const boundary = "------------------------marketContractBoundary"
    const body = Buffer.concat([
      Buffer.from("--" + boundary +
        "\r\nContent-Disposition: form-data; name=\"file\"; filename=\"" + file.name + "\"\r\n\r\n"),
      Buffer.from(file.content),
      Buffer.from("\r\n--" + boundary + "--\r\n"),
    ])
    return {
      form: body,
      meta: {...adminHeaders, headers: {...(adminHeaders.headers ?? {}),
        "Content-Type": "multipart/form-data; boundary=" + boundary}},
    }
  }

  // Upstream resolves Medusa's event bus and waits for the notification subscriber that closes
  // an import. Neither server hands that bus to an HTTP runner, so the fixture observes the same
  // completion through the Admin notifications list. It reports a miss rather than letting a
  // case that never finished read a half-applied catalog.
  const completed = record => record?.data?.title === "Product import" &&
    record?.data?.description === "Product import of file test.csv completed successfully!"
  const eventBus = {
    async settled() {
      const {data} = await api.get("/admin/notifications?limit=100", adminHeaders)
        .catch(() => ({data: {}}))
      return (data.notifications ?? []).filter(completed).length
    },
  }
  const TestEventUtils = {
    waitSubscribersExecution(event, bus) {
      return (async () => {
        const opened = await bus.settled()
        const deadline = Date.now() + 60000
        while (Date.now() < deadline) {
          if (await bus.settled() > opened) return
          await new Promise(resolve => setTimeout(resolve, 500))
        }
        assert.fail(name + " never recorded a completed product import notification")
      })()
    },
  }

  // The spec seeds its shared records once and then restores a database snapshot per case.
  // Collections, types, tags, the profile and the category are read-only to these bodies, so
  // they are created once. Every case imports into products, so those are cleared and the base
  // product is rebuilt before each one to reproduce the snapshot.
  before(async () => {
    await create("baseCollection", "/admin/collections", {title: "base-collection"}, "collection")
    await create("baseType", "/admin/product-types", {value: "test-type"}, "product_type")
    for (const [id, value] of [["baseTag1", "tag-123"], ["baseTag2", "tag-123_1"],
      ["baseTag3", "tag-456"], ["newTag", "new-tag"]]) {
      await create(id, "/admin/product-tags", {value}, "product_tag")
    }
    await create("shippingProfile", "/admin/shipping-profiles",
      {name: "Test", type: "default"}, "shipping_profile")
    await create("baseCategory", "/admin/product-categories",
      {name: "Test", is_internal: false, is_active: true}, "product_category")
  })

  const purge = async strict => {
    for (let pass = 0; pass < 6; pass++) {
      const {data} = await api.get("/admin/products?limit=100", adminHeaders)
        .catch(() => ({data: {}}))
      const products = data.products ?? []
      if (!products.length) return
      for (const {id} of products) await api.delete("/admin/products/" + id, adminHeaders).catch(() => {})
    }
    // A leftover record is only reported on the way in, so it cannot mask the case that left it
    // behind.
    if (strict) assert.fail(name + " kept products that refuse deletion")
  }

  beforeEach(async () => {
    await purge(true)
    await create("baseProduct", "/admin/products", getProductFixture({
      title: "Base product",
      tags: [{id: fixture.baseTag1.id}, {id: fixture.baseTag2.id}],
      shipping_profile_id: fixture.shippingProfile.id,
    }), "product")
  })
  afterEach(() => purge(false))

  cases({api, adminHeaders, fs, path, __dirname, getUploadReq, prepareCSVForImport,
    TestEventUtils, eventBus, Modules, CommonEvents, ...fixture})
})
