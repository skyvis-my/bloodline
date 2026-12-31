import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {afterEach, before, beforeEach, describe, it} from "node:test"
import {cases} from "./cases.mjs"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api: client, adminHeaders, storeHeaders: shopper}] = directories()
const api = client.create({headers: shopper.headers})
const fixtures = "store-products-" + randomUUID().slice(0, 8)
const post = async (path, body) => (await client.post("/admin/" + path, body, adminHeaders)).data
const shippingProfile = {}
const publishableKey = {}
const publishableKey1 = {}
const salesChannel1 = {}
const salesChannel2 = {}
const defaultSalesChannel = {}
const region = {id:"reg_us"}
const customerGroup = {}
const storeHeadersWithCustomer = {headers:{...shopper.headers}}
const storeHeaders = {headers: {}}
const collection = {}
const linkedProduct = {}
const unlinkedProduct = {}
const product1 = {}
const product = {}
const product2 = {}
const product3 = {}
const keys = []
const categories = []
let caseNumber = 0

function assign(target, source) {
  for (const key of Object.keys(target)) delete target[key]
  Object.assign(target, source)
}

async function createProducts(body) {
  const {product} = await post("products", {...body,
    shipping_profile_id: body.shipping_profile_id ?? shippingProfile.id})
  assert.ok(product.id)
  return [product, product.variants]
}

async function createCategory(body, ids) {
  const {product_category: category} = await post("product-categories", body)
  categories.unshift(category.id)
  if (ids.length) await post("product-categories/" + category.id + "/products", {add: ids, remove: []})
  return category
}

async function createSalesChannel(body, ids) {
  const {sales_channel: channel} = await post("sales-channels", body)
  if (ids.length) await post("sales-channels/" + channel.id + "/products", {add: ids})
  return channel
}

async function createKey(channelId) {
  const {api_key: key} = await post("api-keys", {title: fixtures, type: "publishable"})
  keys.push(key.id)
  if (channelId) await post("api-keys/" + key.id + "/sales-channels", {add: [channelId]})
  return {...key, token: key.id}
}

function getOptionValueId(product, optionTitle, value) {
  return product.options?.find(option => option.title === optionTitle)
    ?.values?.find(choice => choice.value === value)?.id
}

async function fixtureProduct(title, variant, attributes = {}) {
  const [result] = await createProducts({
    title, status: "published", ...attributes,
    options: Object.entries(variant.options).map(([title, values]) => ({title, values})),
    variants: [{
      title: variant.title, options: Object.fromEntries(
        Object.entries(variant.options).map(([title, values]) => [title, values[0]])),
      prices: [{amount: 3000, currency_code: "usd"}], manage_inventory: false,
      ...(variant.codes ?? {}),
    }],
  })
  return result
}

const size = {size: ["large", "small"]}
const shades = {color: ["green"]}
const photo = [{url: "image-one"}, {url: "image-two"}]
async function loadListFixtures() {
  const {collection: group} = await post("collections", {title: fixtures + "-collection"})
  assign(collection, group)
  const {product_tag: tag} = await post("product-tags", {value: fixtures + "-tag"})
  assign(product, await fixtureProduct("test product 1", {
    title: "test variant 1", options: {...size, ...shades},
    codes: {sku: fixtures + "-sku", ean: "test-ean", upc: "test-upc", barcode: "test-barcode"},
  }, {collection_id: group.id, external_id: "my-prod-001", tags: [{id: tag.id}], images: photo}))
  assign(product2, await fixtureProduct("test product 2 uniquely", {
    title: "test variant 2", options: {...size, material: ["cotton", "polyester"]},
  }))
  assign(product3, await fixtureProduct("product not in price list", {
    title: "test variant 3", options: size,
  }))
  const draft = await fixtureProduct("draft product", {title: "test variant 4", options: size}, {status: "draft"})
  assign(defaultSalesChannel, await createSalesChannel({name: fixtures + "-list"},
    [product.id, product2.id, product3.id, draft.id]))
}

async function loadDetailFixtures() {
  assign(product, await fixtureProduct("test product detail", {title: "test variant 1", options: size}, {images: photo}))
  assign(defaultSalesChannel, await createSalesChannel({name: fixtures + "-detail"}, [product.id]))
}

describe("native Store product discovery", () => {
  before(async () => {
    const {data: {products: original}} = await client.get("/admin/products?fields=id", adminHeaders)
    // This suite replaces the two known fixtures in its disposable native database.
    assert.deepEqual(original.map(row => row.id).sort(), ["mug", "tea"])
    for (const row of original) await client.delete("/admin/products/" + row.id, adminHeaders)
    const {shipping_profile} = await post("shipping-profiles", {name: fixtures, type: "default"})
    assign(shippingProfile, shipping_profile)
    const {data: {sales_channels}} = await client.get("/admin/sales-channels", adminHeaders)
    if (!sales_channels.length) sales_channels.push(await createSalesChannel({name: fixtures + "-default"}, []))
    assert.equal(sales_channels.length, 1)
    assign(salesChannel1, sales_channels[0])
  })

  beforeEach(async t => {
    ++caseNumber
    if (caseNumber === 1) {
      assign(publishableKey, await createKey())
    } else if (caseNumber === 2) {
      assign(linkedProduct, await fixtureProduct("linked product", {title: "Linked", options: size}))
      assign(unlinkedProduct, await fixtureProduct("unlinked product", {title: "Unlinked", options: size}))
      await post("sales-channels/" + salesChannel1.id + "/products", {add: [linkedProduct.id]})
      assign(publishableKey, await createKey(salesChannel1.id))
    } else {
      if (caseNumber === 3) {
        for (const row of [linkedProduct, unlinkedProduct]) await client.delete("/admin/products/" + row.id, adminHeaders)
        await loadListFixtures()
      }
      if (t.name === "should return 404 for a product outside the only sales channel") await loadDetailFixtures()
      assign(publishableKey, await createKey(defaultSalesChannel.id))
      if (t.name === "should list products by id" || (caseNumber > 34 && t.name === "should list all products for a sales channel")) {
        assign(salesChannel1, await createSalesChannel({name: fixtures + "-first"}, [product.id]))
        assign(salesChannel2, await createSalesChannel({name: fixtures + "-second"}, [product2.id]))
        assign(publishableKey1, await createKey(salesChannel1.id))
      }
    }
    storeHeaders.headers["x-publishable-api-key"] = publishableKey.token

    storeHeadersWithCustomer.headers["x-publishable-api-key"] = publishableKey.token
    if (t.name.includes("price list")) {
      await client.get("/store/customers/me",storeHeadersWithCustomer)
      assign(customerGroup,(await post("customer-groups",{name:fixtures+"-"+caseNumber})).customer_group)
      await post("customer-groups/"+customerGroup.id+"/customers",{add:["alice"]})
    }
    if (caseNumber === 3) {
      for (const row of [product, product2]) {
        const {data} = await api.get("/store/products/" + row.id +
          "?fields=options.id,options.title,options.values.id,options.values.value", storeHeaders)
        row.options = data.product.options
      }
    }
  })

  afterEach(async () => {
    if (customerGroup.id) {
      await post("customer-groups/"+customerGroup.id+"/customers",{remove:["alice"]})
      assign(customerGroup,{})
    }
    for (const id of keys.splice(0)) await client.delete("/admin/api-keys/" + id, adminHeaders)
    for (const id of categories.splice(0)) await client.delete("/admin/product-categories/" + id, adminHeaders)
  })

  cases({api,region,customerGroup,storeHeadersWithCustomer,adminHeaders,storeHeaders,publishableKey,salesChannel1,salesChannel2,
    publishableKey1,defaultSalesChannel,linkedProduct,unlinkedProduct,product,product1,product2,product3,
    collection,shippingProfile,createProducts,createCategory,createSalesChannel,getOptionValueId})

  it("limits overlapping price lists to current group members on the same channel", async () => {
    const endpoint = "/store/products/" + product.id + "?region_id=" + region.id
    const price = async user => {
      const {data} = await client.get(endpoint, {
        headers:{...storeHeaders.headers, Authorization:"Bearer " + user}
      })
      return data.product.variants[0].calculated_price
    }
    for (const [type, amount] of [["override",4100],["sale",3200]]) {
      await post("price-lists", {
        title:fixtures + type, description:type, status:"active", type,
        prices:[{variant_id:product.variants[0].id,currency_code:"usd",amount}],
        rules:{"customer.groups.id":[customerGroup.id]}
      })
    }
    const member = await price("alice")
    assert.equal(member.original_amount,4100)
    assert.equal(member.calculated_amount,3200)
    assert.equal(member.original_price.price_list_type,"override")
    assert.equal(member.calculated_price.price_list_type,"sale")
    const regular = await price("bob")
    assert.equal(regular.calculated_amount,3000)
    assert.equal(regular.calculated_price.price_list_id,null)
    await post("customer-groups/"+customerGroup.id+"/customers",{remove:["alice"]})
    assign(customerGroup,{})
    assert.deepEqual(await price("alice"),regular)
  })

  it("keeps region currency and field selection scoped to each product request", async () => {
    const {region:other} = await post("regions", {name:fixtures,currency_code:"eur"})
    const path = "/store/products/" + product.id
    const read = async query => (await api.get(path + "?" + query,storeHeaders)).data.product
    const eur = await read("region_id=" + other.id)
    assert.equal(eur.variants[0].calculated_price,null)
    assert.deepEqual(await read("region_id=" + region.id + "&fields=id"),{id:product.id})
    assert.equal((await read("fields=variants.id")).variants[0].calculated_price,undefined)
    await api.get(path + "?region_id=missing", {...storeHeaders,validateStatus:s=>s===400})
  })
})
