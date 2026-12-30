import assert from "node:assert/strict"
import {after, afterEach, before, describe} from "node:test"
import {directories} from "../currency/currency-fixture.mjs"
import {cases as categories} from "../visibility/visibility-category.mjs"
import {cases as collections} from "../visibility/visibility-collection.mjs"
import {cases as tags} from "../visibility/visibility-tag.mjs"
import {cases as types} from "../visibility/visibility-type.mjs"

const [{api, adminHeaders, storeHeaders}] = directories()

describe("native Store taxonomy publication", () => {
  const caseResources = []
  const suiteResources = []
  const tagRows = [{}, {}]
  const typeRows = [{}, {}]
  const baseCollection = {}
  const wholesaleChannel = {}
  let retailChannel
  let observer

  const post = async (path, body) => (await api.post(path, body, adminHeaders)).data
  const create = async (path, key, body, resources = suiteResources) => {
    const row = (await post(path, body))[key]
    assert.ok(row?.id, path + " setup returned no ID")
    resources.push(path + "/" + row.id)
    return row
  }
  const remove = async resources => {
    while (resources.length) await api.delete(resources.pop(), adminHeaders)
  }

  // The catalog suite already creates test1 and test2. Reuse those rows when
  // present so the pinned value-based lookups never encounter duplicate labels.
  async function taxonomyRows(path, listKey, detailKey, fixtures) {
    const {data} = await api.get(path + "?q=test", adminHeaders)
    for (const [index, fixture] of fixtures.entries()) {
      const value = "test" + (index + 1)
      const row = data[listKey].find(entry => entry.value === value)
      Object.assign(fixture, row ?? await create(path, detailKey, {value}))
    }
  }

  before(async () => {
    retailChannel = await create("/admin/sales-channels", "sales_channel", {name: "Visibility retail"})
    Object.assign(wholesaleChannel,
      await create("/admin/sales-channels", "sales_channel", {name: "Visibility wholesale"}))
    const key = await create("/admin/api-keys", "api_key", {title: "Retail visibility", type: "publishable"})
    await post("/admin/api-keys/" + key.id + "/sales-channels", {add: [retailChannel.id]})
    storeHeaders.headers["x-publishable-api-key"] = key.id

    await taxonomyRows("/admin/product-tags", "product_tags", "product_tag", tagRows)
    await taxonomyRows("/admin/product-types", "product_types", "product_type", typeRows)
    Object.assign(baseCollection,
      await create("/admin/collections", "collection", {title: "Visibility fixture"}))

    // Several original cases create their products directly.
    observer = api.interceptors.response.use(response => {
      if (response.config.method === "post" && response.config.url === "/admin/products")
        caseResources.push("/admin/products/" + response.data.product.id)
      return response
    })
  })

  afterEach(async () => remove(caseResources))
  after(async () => {
    if (observer !== undefined) api.interceptors.response.eject(observer)
    await remove(suiteResources)
  })

  const createProduct = async (title, status, channelId = retailChannel.id, relation = {}) => {
    const {product} = await post("/admin/products", {
      title, status, sales_channels: [{id: channelId}], ...relation,
      options: [{title: "size", values: ["one"]}],
      variants: [{title: "one", options: {size: "one"}, sku: title + "-sku",
        prices: [{currency_code: "usd", amount: 10}]}]
    })
    return product
  }
  const seed = async (relation = {}) => [
    await createProduct("draft product", "draft", retailChannel.id, relation),
    await createProduct("published product", "published", retailChannel.id, relation),
    await createProduct("wholesale product", "published", wholesaleChannel.id, relation)
  ]
  async function createCategory(input, add) {
    const path = "/admin/product-categories"
    const category = await create(path, "product_category", {
      ...input, name: "Visibility " + input.name
    }, caseResources)
    if (add.length) await post(path + "/" + category.id + "/products", {add, remove: []})
    return category
  }

  describe("product tags", () => tags({
    api, storeHeaders, adminHeaders, tag1: tagRows[0], tag2: tagRows[1], wholesaleChannel,
    seed: () => seed({tags: [{id: tagRows[0].id}]}),
    createTaggedProduct: (title, status, id) => createProduct(title, status, retailChannel.id, {tags: [{id}]})
  }))
  describe("product types", () => types({
    api, storeHeaders, adminHeaders, tag1: typeRows[0], tag2: typeRows[1], wholesaleChannel,
    seed: () => seed({type_id: typeRows[0].id}),
    createTypedProduct: (title, status, id) => createProduct(title, status, retailChannel.id, {type_id: id})
  }))
  describe("collections", () => collections({
    api, storeHeaders, baseCollection,
    async seed(collectionId) {
      const products = await seed()
      await post("/admin/collections/" + collectionId + "/products", {add: products.map(({id}) => id)})
    }
  }))
  describe("categories", () => categories({api, storeHeaders, wholesaleChannel, createProduct, createCategory}))
})
