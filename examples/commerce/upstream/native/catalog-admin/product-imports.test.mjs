import assert from "node:assert/strict"
import {afterEach, before, beforeEach, describe} from "node:test"
import {readFile} from "node:fs/promises"
import path, {extname} from "node:path"
import {fileURLToPath} from "node:url"
import {randomUUID} from "node:crypto"
import {cases} from "./product-imports-cases.mjs"
import {csv2json, json2csv} from "../../parity/product-imports/csv.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// The pinned spec reads two uploads from the spec directory and takes the third from an inline
// table. Those CSVs are already carried, byte for byte, by the verified parity extraction, so this
// runner points __dirname at that directory instead of copying the fixtures next to itself.
const __dirname = fileURLToPath(new URL("../../parity/product-imports/", import.meta.url))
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

// The pinned spec imports these from json-2-csv, which is not locked here; csv.mjs is the parity
// helper that reproduces the round trip the bodies rely on.
function prepareCSVForImport(fileContents, delimiter = ",") {
  const CSVFileAsJSON = csv2json(fileContents, {delimiter: {field: delimiter}})
  CSVFileAsJSON.forEach((row) => {
    UNALLOWED_EXPORTED_COLUMNS.forEach((col) => {
      delete row[col]
    })
  })

  return json2csv(CSVFileAsJSON)
}

// integration-tests/helpers/fixtures.ts, so the product the import prices is the upstream one.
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

// The variant prices the pinned fixture starts with, restored before each case so the region price
// cases see the variant they would have seen after a snapshot restore.
const PINNED_PRICES = [
  {currency_code: "usd", amount: 100},
  {currency_code: "eur", amount: 45},
  {currency_code: "dkk", amount: 30},
]

// The upload request the pinned spec builds from the stored file handle: this batch-job shape
// posts JSON naming the artifact, not the file bytes. adminHeaders is already an axios request
// config carrying the native bearer identity, so it is the whole meta.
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

describe("native Admin product imports", () => {
  const baseCollection = {}
  const baseType = {}
  const baseProduct = {}
  const baseRegion = {}
  const baseCategory = {}
  const baseTag1 = {}
  const baseTag2 = {}
  const baseTag3 = {}
  const newTag = {}
  const shippingProfile = {}

  // Every setup sends the pinned request body and reads the pinned envelope key, so a server that
  // refuses the request or answers in another shape fails the case instead of being substituted.
  const make = async (route, key, body) => {
    const {data} = await api.post(route, body, adminHeaders)
    assert.ok(data?.[key]?.id, "native refused POST " + route + " with " + JSON.stringify(body))
    return data[key]
  }
  const get = async (route) => (await api.get(route, adminHeaders).catch(() => ({}))).data ?? {}
  const listProducts = async () => ((await get("/admin/products?limit=100")).products ?? [])
    .map(({id}) => id)

  // The pinned suite resolves the file module to store the CSV and hands the resulting handle to
  // the batch job. Native Admin keeps an uploaded artifact under the caller's own id, which is why
  // each upload mints a fresh one.
  const fileModule = {
    async createFiles({filename, content, mimeType}) {
      const artifact = await make("/admin/uploads", "artifact",
        {id: "catalog-admin-" + randomUUID(), name: filename, media_type: mimeType, content})
      return {id: artifact.id}
    },
  }

  // The pinned suite waits on the in-process event bus for the notification.created event the
  // import workflow emits once its chunks are applied. There is no bus here, so the wait watches
  // the persisted record of that same event through Admin notifications and settles after the poll
  // budget if none arrives, leaving the case to reach its own assertions.
  const notified = async () => ((await get("/admin/notifications")).notifications ?? []).map(({id}) => id)
  const eventBus = {
    async wait() {
      const seen = new Set(await notified())
      for (let tick = 0; tick < 40; tick++) {
        await new Promise((settle) => setTimeout(settle, 250))
        if ((await notified()).some((id) => !seen.has(id))) return true
      }
      return false
    },
  }
  const TestEventUtils = {
    waitSubscribersExecution() {
      return eventBus.wait()
    },
  }

  async function seed() {
    for (const id of await listProducts()) await api.delete("/admin/products/" + id, adminHeaders)
    Object.assign(baseCollection, await make("/admin/collections", "collection", {title: "base-collection"}))
    Object.assign(baseType, await make("/admin/product-types", "product_type", {value: "test-type"}))
    Object.assign(baseTag1, await make("/admin/product-tags", "product_tag", {value: "tag-123"}))
    Object.assign(baseTag2, await make("/admin/product-tags", "product_tag", {value: "tag-123_1"}))
    Object.assign(baseTag3, await make("/admin/product-tags", "product_tag", {value: "tag-456"}))
    Object.assign(newTag, await make("/admin/product-tags", "product_tag", {value: "new-tag"}))
    Object.assign(shippingProfile, await make("/admin/shipping-profiles", "shipping_profile",
      {name: "Test", type: "default"}))
    Object.assign(baseProduct, await make("/admin/products", "product", getProductFixture({
      title: "Base product",
      tags: [{id: baseTag1.id}, {id: baseTag2.id}],
      shipping_profile_id: shippingProfile.id,
    })))
    Object.assign(baseRegion, await make("/admin/regions", "region",
      {name: "Test region", currency_code: "USD"}))
    Object.assign(baseCategory, await make("/admin/product-categories", "product_category",
      {name: "Test", is_internal: false, is_active: true}))
    assert.ok(baseProduct.variants?.[0]?.id, "native created no variant to import prices onto")
  }

  // Medusa rolls the database back to its snapshot between cases. Native keeps its rows, so each
  // case starts from the state the snapshot restores: the pinned product with its original prices,
  // no extra product and no linked category. The category is dropped and recreated because the
  // import links it, and this disposable database starts without the example
  // catalog.
  async function restore() {
    for (const id of await listProducts()) {
      if (id === baseProduct.id) continue
      await api.delete("/admin/products/" + id, adminHeaders).catch(() => {})
    }
    await api.delete("/admin/product-categories/" + baseCategory.id, adminHeaders).catch(() => {})
    Object.assign(baseCategory, await make("/admin/product-categories", "product_category",
      {name: "Test", is_internal: false, is_active: true}))
    await api.post("/admin/products/" + baseProduct.id + "/variants/" + baseProduct.variants[0].id,
      {prices: PINNED_PRICES}, adminHeaders).catch(() => {})
  }

  before(async () => seed())
  beforeEach(async () => restore())
  afterEach(async () => {
    for (const id of await listProducts()) {
      if (id === baseProduct.id) continue
      await api.delete("/admin/products/" + id, adminHeaders).catch(() => {})
    }
  })

  cases({api, adminHeaders, fs, path, __dirname, json2csv, prepareCSVForImport, getUploadReq,
    fileModule, TestEventUtils, eventBus, Modules, CommonEvents, baseProduct, baseCollection,
    baseType, baseCategory, baseRegion, baseTag1, baseTag3, newTag, shippingProfile})
})
