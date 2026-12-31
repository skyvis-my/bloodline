// Runs the pinned product-imports round trip for both delimiter rows against the native server.
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {afterEach, before, beforeEach, describe} from "node:test"
import {readFile} from "node:fs/promises"
import path, {extname} from "node:path"
import {fileURLToPath} from "node:url"
import {cases} from "./imports-roundtrip-cases.mts"
import {csv2json, json2csv} from "../../parity/product-imports/csv.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// The two delimiter fixtures only the pinned clone holds are already vendored, byte for byte, by
// ../catalog-admin/__fixtures__, so this points __dirname there instead of copying them again. The
// pinned path.join(__dirname, "__fixtures__", testcase.file) therefore resolves to that folder.
const __dirname = fileURLToPath(new URL("../catalog-admin/", import.meta.url))
const fs = {readFile}

const Modules = {NOTIFICATION: "notification"}
const CommonEvents = {CREATED: "created"}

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

let uploads = 0

// Upstream stores the CSV through the resolved file module and then names the handle in the batch
// body. Admin keeps an uploaded artifact under the handle the caller supplies, so the artifact is
// filed through the same Admin endpoint a client would use. Nothing the pinned body asserts is
// replaced here: the import endpoints and the confirm call stay upstream.
const fileModule = {
  async createFiles({filename, content, mimeType}) {
    const {data} = await api.post("/admin/uploads", {
      id: "lane-catalog-" + (++uploads), name: filename, media_type: mimeType, content,
    }, adminHeaders)
    assert.ok(data?.artifact?.id, "native refused the upload of " + filename)
    return {id: data.artifact.id}
  },
}

// The batch-job body the pinned helper builds from the stored handle: this endpoint names the
// artifact rather than posting the file bytes, and adminHeaders already carries the bearer identity.
const getUploadReq = (file) => ({
  body: {
    file_key: file.key,
    originalname: file.name,
    extension: extname(file.name),
    size: file.size,
    mime_type: "text/csv",
  },
  meta: {...adminHeaders},
})

// integration-tests/helpers/fixtures.ts, so the base product both runs start from is the upstream one.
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

// The pinned body waits on the in-process event bus for the notification the import completion
// emits. An HTTP runner holds no bus, so the wait watches the persisted record of that same event
// through Admin notifications and only counts this fixture's own import notices.
const completed = (record) => record?.data?.title === "Product import" &&
  record?.data?.description === "Product import of file test.csv completed successfully!"
const settled = async () => {
  const {data} = await api.get("/admin/notifications?limit=100", adminHeaders).catch(() => ({data: {}}))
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
    })()
  },
}

describe("native Admin product imports round trip", () => {
  const ids = ["baseCollection", "baseType", "baseProduct", "baseRegion", "baseCategory",
    "baseTag1", "baseTag2", "baseTag3", "newTag", "shippingProfile"]
  const fixture = Object.fromEntries(ids.map((id) => [id, {}]))

  const create = async (id, endpoint, body, field) => {
    const {data} = await api.post(endpoint, body, adminHeaders)
    assert.ok(data?.[field]?.id, "native refused the upstream " + endpoint + " body")
    Object.assign(fixture[id], data[field])
  }

  before(async () => {
    await create("baseCollection", "/admin/collections", {title: "base-collection"}, "collection")
    await create("baseType", "/admin/product-types", {value: "test-type"}, "product_type")
    for (const [id, value] of [["baseTag1", "tag-123"], ["baseTag2", "tag-123_1"],
      ["baseTag3", "tag-456"], ["newTag", "new-tag"]]) {
      await create(id, "/admin/product-tags", {value}, "product_tag")
    }
    await create("shippingProfile", "/admin/shipping-profiles",
      {name: "Test", type: "default"}, "shipping_profile")
    await create("baseRegion", "/admin/regions",
      {name: "Test region", currency_code: "USD"}, "region")
    await create("baseCategory", "/admin/product-categories",
      {name: "Test", is_internal: false, is_active: true}, "product_category")
  })

  const purge = async () => {
    for (let pass = 0; pass < 6; pass++) {
      const {data} = await api.get("/admin/products?limit=100", adminHeaders).catch(() => ({data: {}}))
      const products = data.products ?? []
      if (!products.length) return
      for (const {id} of products) await api.delete("/admin/products/" + id, adminHeaders).catch(() => {})
    }
    assert.fail("native kept products that refuse deletion")
  }

  // The pinned suite snapshots the seeded database and restores it per case. This body rewrites the
  // base product ids inside the uploaded CSV and asserts a two-product catalog afterwards, so the
  // base product is rebuilt for every registration to reproduce the snapshot.
  beforeEach(async () => {
    await purge()
    assert.ok(process.env.CATALOG_FIXTURE_PASSWORD)
    execFileSync("psql", ["-Xq", "-v", "ON_ERROR_STOP=1", "-U", "catalog_fixture",
      "-c", "DELETE FROM public.catalog_fixture_notices"], {
      env: {...process.env, PGPASSWORD: process.env.CATALOG_FIXTURE_PASSWORD},
    })
    await create("baseProduct", "/admin/products", getProductFixture({
      title: "Base product",
      tags: [{id: fixture.baseTag1.id}, {id: fixture.baseTag2.id}],
      shipping_profile_id: fixture.shippingProfile.id,
    }), "product")
  })
  afterEach(purge)

  // product-imports.spec.ts 177-188: the two rows the pinned forEach walks. cases() registers the
  // pinned declaration once per row, so both titles appear, as upstream.
  const rows = [
    {
      file: "products-comma.csv",
      name: "delimited with comma",
      delimiter: ",",
    },
    {
      file: "products-semicolon.csv",
      name: "delimited with semicolon",
      delimiter: ";",
    },
  ]
  for (const testcase of rows) {
    cases({api, adminHeaders, fs, path, __dirname, fileModule, csv2json, json2csv, getUploadReq,
      prepareCSVForImport, TestEventUtils, eventBus, Modules, CommonEvents, testcase, ...fixture})
  }
})
