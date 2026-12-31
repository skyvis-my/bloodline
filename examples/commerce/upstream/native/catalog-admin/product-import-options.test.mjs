// Runs the pinned global-option import cases against the native server.
import assert from "node:assert/strict"
import {afterEach, before, beforeEach, describe} from "node:test"
import {readFile} from "node:fs/promises"
import path from "node:path"
import {fileURLToPath} from "node:url"
import {cases} from "./product-import-options-cases.mts"
import {csv2json, json2csv} from "../../parity/product-imports/csv.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api, adminHeaders}] = directories()

// products-comma.csv is the fixture the pinned helper rebuilds every case from, so it is carried in
// ./__fixtures__ next to ./product-import-roundtrip.test.mjs, byte for byte from the pinned clone.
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

// The pinned bodies await their notification subscriber, watched through the Admin feed because an
// HTTP runner never holds the event bus.
//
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

describe("native Admin product import option linking", () => {
  // Rows the pinned beforeAll snapshot produced, rebuilt over Admin HTTP and kept in one identity
  // each so the helpers below read the same ids the pinned spec read.
  const baseProduct = {}
  const baseCollection = {}
  const baseType = {}
  const baseTag1 = {}
  const baseTag2 = {}
  const baseTag3 = {}
  const newTag = {}
  const shippingProfile = {}

  const create = async (target, endpoint, body, field) => {
    const {data} = await api.post(endpoint, body, adminHeaders)
    assert.ok(data?.[field]?.id, "native refused the upstream " + endpoint + " body")
    for (const key of Object.keys(target)) delete target[key]
    Object.assign(target, data[field])
  }

  // product-import.spec.ts 609-656, carried statement for statement and field for field with the
  // TypeScript spellings dropped; the object type at 613-617 declared no runtime behaviour.
  const buildCsvWithOptionMeta = async ({
    option1Id,
    option2IsExclusive,
    onlyHandle,
  }) => {
    let fileContent = await fs.readFile(
      path.join(__dirname, "__fixtures__", "products-comma.csv"),
      { encoding: "utf-8" }
    )

    fileContent = fileContent.replace(
      /prod_01J44RRJZ3M5F63NY82434RNM5/g,
      baseProduct.id
    )
    fileContent = fileContent.replace(
      /variant_01J44RRJZW1T9KQB6XG7Q6K61F/g,
      baseProduct.variants[0].id
    )
    fileContent = fileContent.replace(/pcol_\w*\d*/g, baseCollection.id)
    fileContent = fileContent.replace(/ptyp_\w*\d*/g, baseType.id)
    fileContent = fileContent.replace(/tag-123/g, baseTag1.id)
    fileContent = fileContent.replace(/tag-456/g, baseTag3.id)
    fileContent = fileContent.replace(/new-tag/g, newTag.id)
    fileContent = fileContent.replace(
      /import-shipping-profile*/g,
      shippingProfile.id
    )

    let rows = csv2json(prepareCSVForImport(fileContent))
    if (onlyHandle !== undefined) {
      rows = rows.filter(
        (row) => row["Product Handle"] === onlyHandle
      )
    }
    rows.forEach((row) => {
      if (option1Id !== undefined) {
        row["Variant Option 1 Id"] = option1Id
      }
      if (option2IsExclusive !== undefined) {
        row["Variant Option 2 Is Exclusive"] = option2IsExclusive
      }
    })
    return json2csv(rows)
  }

  // product-import.spec.ts 658-669, unchanged apart from the annotation on csv.
  const importAndConfirm = async (csv) => {
    const { form, meta } = getUploadReq({
      name: "test.csv",
      content: csv,
    })
    const res = await api.post("/admin/products/import", form, meta)
    await api.post(
      `/admin/products/import/${res.data.transaction_id}/confirm`,
      {},
      meta
    )
  }

  before(async () => {
    await create(baseCollection, "/admin/collections", {title: "base-collection"}, "collection")
    await create(baseType, "/admin/product-types", {value: "test-type"}, "product_type")
    await create(baseTag1, "/admin/product-tags", {value: "tag-123"}, "product_tag")
    await create(baseTag2, "/admin/product-tags", {value: "tag-123_1"}, "product_tag")
    await create(baseTag3, "/admin/product-tags", {value: "tag-456"}, "product_tag")
    await create(newTag, "/admin/product-tags", {value: "new-tag"}, "product_tag")
    await create(shippingProfile, "/admin/shipping-profiles",
      {name: "Test", type: "default"}, "shipping_profile")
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

  // Every case imports a CSV that rewrites the base product ids and may create global options, so
  // the product is rebuilt per case and the option registry is swept, reproducing the snapshot.
  const sweepOptions = async () => {
    const {data} = await api.get("/admin/product-options", adminHeaders).catch(() => ({data: {}}))
    for (const row of data.product_options ?? []) {
      await api.delete("/admin/product-options/" + row.id, adminHeaders).catch(() => {})
    }
  }

  beforeEach(async () => {
    await purge()
    await sweepOptions()
    await create(baseProduct, "/admin/products", getProductFixture({
      title: "Base product",
      tags: [{id: baseTag1.id}, {id: baseTag2.id}],
      shipping_profile_id: shippingProfile.id,
    }), "product")
  })
  afterEach(async () => {
    await purge()
    await sweepOptions()
  })

  cases({api, adminHeaders, TestEventUtils, eventBus, Modules, CommonEvents,
    buildCsvWithOptionMeta, importAndConfirm})
})
