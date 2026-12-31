// Runs the pinned exported-CSV round trip for both delimiter rows against the native server.
import assert from "node:assert/strict"
import {execFileSync} from "node:child_process"
import {afterEach, before, beforeEach, describe} from "node:test"
import {readFile} from "node:fs/promises"
import path from "node:path"
import {fileURLToPath} from "node:url"
import {cases} from "./product-import-roundtrip-cases.mts"
import {csv2json, json2csv} from "../../parity/product-imports/csv.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// Unlike ./product-import.test.mjs, which reuses the CSVs the parity extraction already carries,
// this slice needs the two delimiter fixtures that only the pinned clone holds. They are vendored
// byte for byte in ./__fixtures__ (git hash-object matches the pinned blobs), so __dirname is this
// directory and the pinned path.join(__dirname, "__fixtures__", testcase.file) resolves here.
const __dirname = path.dirname(fileURLToPath(import.meta.url))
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

// The uploaded file part, without form-data, which is not locked for the contract run.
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

// Same wait as ./product-import.test.mjs: the pinned subscriber run is watched through the Admin
// notification an import completion writes, since an HTTP runner never holds the event bus.
//
// Reset only this fixture's import notices before each round trip.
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

describe("native Admin product import round trip", () => {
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

  // product-import.spec.ts 174-185: the two rows the pinned forEach walks. cases() registers the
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
    cases({api, adminHeaders, fs, path, __dirname, csv2json, json2csv, getUploadReq,
      prepareCSVForImport, TestEventUtils, eventBus, Modules, CommonEvents, testcase, ...fixture})
  }
})
