import assert from "node:assert/strict"
import {afterEach, before, beforeEach, describe} from "node:test"
import {readFile} from "node:fs/promises"
import path from "node:path"
import {fileURLToPath} from "node:url"
import {cases} from "./product-import-cases.mjs"
import {csv2json, json2csv} from "../../parity/product-imports/csv.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// The pinned spec reads its uploads from the spec directory. Those three CSVs are already
// carried, byte for byte, by the verified parity extraction, so this runner points __dirname at
// that directory instead of copying the fixtures next to itself.
const __dirname = fileURLToPath(new URL("../../parity/product-import/", import.meta.url))
const fs = {readFile}

const Modules = {NOTIFICATION: "notification"}
const CommonEvents = {CREATED: "created"}

// The columns a product export carries that an import must not accept, and the normalisation step
// of the pinned spec, kept field for field apart from the TypeScript spellings.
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
  CSVFileAsJSON.forEach((row) => {
    UNALLOWED_EXPORTED_COLUMNS.forEach((col) => {
      delete row[col]
    })
  })

  return json2csv(CSVFileAsJSON)
}

// integration-tests/helpers/fixtures.ts, so the product the import updates is the upstream one.
const getProductFixture = (overrides) => ({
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

// form-data is not locked here, so this writes the single part the upstream helper appends:
// name="file", the fixture filename and the CSV bytes.
const getUploadReq = (file) => {
  const boundary = "------------------------nativeCatalogAdmin"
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

describe("native Admin product import", () => {
  const ids = ["baseCollection", "baseType", "baseProduct", "baseRegion", "baseCategory",
    "baseTag1", "baseTag2", "baseTag3", "newTag", "shippingProfile"]
  const fixture = Object.fromEntries(ids.map((id) => [id, {}]))

  // Each setup sends the pinned request body and reads the pinned envelope key, so a refusal
  // fails the case instead of handing the body a substitute shape.
  const create = async (id, endpoint, body, field) => {
    const {data} = await api.post(endpoint, body, adminHeaders)
    assert.ok(data?.[field]?.id, "native refused the upstream " + endpoint + " body")
    Object.assign(fixture[id], data[field])
  }

  // Upstream resolves Medusa's event bus and waits on the notification subscriber that closes an
  // import. An HTTP runner never holds that bus, so the shim watches the persisted record of the
  // same event through Admin notifications and reports a miss rather than letting a case that
  // never finished read a half-applied catalog.
  const completed = (record) => record?.data?.title === "Product import" &&
    record?.data?.description === "Product import of file test.csv completed successfully!"
  const settled = async () => {
    const {data} = await api.get("/admin/notifications?limit=100", adminHeaders)
      .catch(() => ({data: {}}))
    return (data.notifications ?? []).filter(completed).length
  }
  const eventBus = {}
  const TestEventUtils = {
    waitSubscribersExecution() {
      return (async () => {
        const opened = await settled()
        const deadline = Date.now() + 60000
        while (Date.now() < deadline) {
          if (await settled() > opened) return
          await new Promise((resolve) => setTimeout(resolve, 500))
        }
        assert.fail("native never recorded a completed product import notification")
      })()
    },
  }

  // The pinned suite seeds its shared records once, snapshots the database and restores it per
  // case. Collections, types, tags, the profile and the category are read-only to these bodies, so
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
    await create("baseProduct", "/admin/products", getProductFixture({
      title: "Base product",
      tags: [{id: fixture.baseTag1.id}, {id: fixture.baseTag2.id}],
      shipping_profile_id: fixture.shippingProfile.id,
    }), "product")
    // The pinned beforeAll also mints a region. None of the three ported bodies read it, but the
    // seed stays field for field so a later case can.
    await create("baseRegion", "/admin/regions",
      {name: "Test region", currency_code: "USD"}, "region")
    await create("baseCategory", "/admin/product-categories",
      {name: "Test", is_internal: false, is_active: true}, "product_category")
  })

  const purge = async () => {
    for (let pass = 0; pass < 6; pass++) {
      const {data} = await api.get("/admin/products?limit=100", adminHeaders)
        .catch(() => ({data: {}}))
      const products = data.products ?? []
      if (!products.length) return
      for (const {id} of products) await api.delete("/admin/products/" + id, adminHeaders).catch(() => {})
    }
    assert.fail("native kept products that refuse deletion")
  }

  beforeEach(async () => {
    await purge()
    await create("baseProduct", "/admin/products", getProductFixture({
      title: "Base product",
      tags: [{id: fixture.baseTag1.id}, {id: fixture.baseTag2.id}],
      shipping_profile_id: fixture.shippingProfile.id,
    }), "product")
  })
  afterEach(purge)

  cases({api, adminHeaders, fs, path, __dirname, getUploadReq, prepareCSVForImport,
    TestEventUtils, eventBus, Modules, CommonEvents, ...fixture})
})
