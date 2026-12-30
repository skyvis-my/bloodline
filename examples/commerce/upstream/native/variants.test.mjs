import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {afterEach, before, beforeEach, describe} from "node:test"
import {cases} from "../catalog/variant-discovery.mjs"
import {cases as productScope} from "../catalog/product-scope.mjs"
import {cases as cartScope} from "../cart/cart-scope.mjs"
import {directories} from "../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
assert.ok(process.env.MARKET_BASE)
const [{api: client, adminHeaders, storeHeaders: shopper}] = directories()
const api = client.create({headers: shopper.headers})
const prefix = "variant-" + randomUUID()
const post = async (path, body) => (await client.post("/admin/" + path, body, adminHeaders)).data

let serial = 0
const unique = label => prefix + "-" + label + "-" + (++serial)
const channel = async name => (await post("sales-channels", {name: unique(name)})).channel
const keyPath = key => "api-keys/" + key.id
const keyChannels = (key, ids) => post(keyPath(key) + "/sales-channels", {add: ids})
const channelProducts = (channelId, productId) =>
  post("sales-channels/" + channelId + "/products", {add: [productId]})

async function publishedProduct(salesChannel) {
  const {product} = await post("products", {
    id: unique("product"), title: salesChannel.name, unit_price: 2575, stock: 0,
  })
  await channelProducts(salesChannel.id, product.id)
  const {data: {variants}} = await api.get("/store/products/" + product.id + "/variants")
  assert.equal(variants.length, 1)
  return {product, variant: variants[0]}
}

describe("native Store product variant discovery", () => {
  const salesChannel1 = {}
  const salesChannel2 = {}
  const product1 = {}
  const product2 = {}
  const variant1 = {}
  const variant2 = {}
  const publishableKey = {}
  const storeHeaders = {headers: {}}
  const region = {id: "reg_us"}
  const keys = []

  async function key(title) {
    const {api_key} = await post("api-keys", {title: unique(title), type: "publishable"})
    keys.push(api_key)
    // The native storefront uses the public key handle returned in the Admin response.
    return {...api_key, token: api_key.id}
  }

  before(async () => {
    Object.assign(salesChannel1, await channel("east"))
    Object.assign(salesChannel2, await channel("west"))
    const first = await publishedProduct(salesChannel1)
    const second = await publishedProduct(salesChannel2)
    Object.assign(product1, first.product)
    Object.assign(product2, second.product)
    Object.assign(variant1, first.variant)
    Object.assign(variant2, second.variant)
  })

  beforeEach(async t => {
    Object.assign(publishableKey, await key("key"))
    storeHeaders.headers["x-publishable-api-key"] = publishableKey.token
    if (/^(retrieves a variant|returns 404|returns calculated price)/.test(t.name))
      await keyChannels(publishableKey, [salesChannel1.id])
  })

  afterEach(async () => {
    for (const created of keys.splice(0)) await client.delete("/admin/" + keyPath(created), adminHeaders)
  })

  function getContainer() {
    const services = {
      sales_channel: {createSalesChannels: async ([data]) => [await channel(data.name)]},
      stock_location: {createStockLocations: async ([data]) => [
        (await post("stock-locations", {...data, name: unique("warehouse")})).stock_location,
      ]},
      inventory: {
        createInventoryItems: async ([data]) => [
          (await post("inventory-items", {...data, sku: unique("inventory")})).inventory_item,
        ],
        createInventoryLevels: async ([{inventory_item_id, ...level}]) =>
          post("inventory-items/" + inventory_item_id + "/location-levels", level),
      },
      product: {createProducts: async data => (await post("products", {
        ...data, title: unique("inventory-product"),
        variants: data.variants.map(variant => ({
          ...variant, sku: unique("sku"), manage_inventory: false,
          prices: [{currency_code: "usd", amount: 2575}],
        })),
      })).product},
      api_key: {createApiKeys: async ([data]) => [await key(data.title)]},
      remoteLink: {create: async links => {
        const productId = links.find(link => link.product?.product_id)?.product.product_id
        for (const {product, sales_channel, stock_location, inventory, api_key} of links) {
          if (api_key) {
            await keyChannels({id: api_key.publishable_key_id}, [sales_channel.sales_channel_id])
          } else if (stock_location) {
            await post("stock-locations/" + stock_location.stock_location_id + "/sales-channels",
              {add: [sales_channel.sales_channel_id], remove: []})
          } else if (inventory) {
            const path = "products/" + productId + "/variants/" + product.variant_id
            await post(path + "/inventory-items", {inventory_item_id: inventory.inventory_item_id, required_quantity: 1})
            await post(path, {manage_inventory: true})
          } else {
            await channelProducts(sales_channel.sales_channel_id, product.product_id)
          }
        }
      }},
    }
    return {resolve: name => services[name]}
  }

  cases({api, publishableKey, salesChannel1, salesChannel2, adminHeaders, storeHeaders,
    product1, product2, variant1, variant2, region, getContainer})
  productScope({api, adminHeaders, publishableKey, salesChannel1, salesChannel2, product1, product2})
  describe("cart channel changes", () => {
    const cart = {}
    beforeEach(async () => {
      await keyChannels(publishableKey, [salesChannel1.id])
      const {data} = await api.post("/store/carts", {sales_channel_id:salesChannel1.id}, storeHeaders)
      Object.assign(cart, data.cart)
    })
    cartScope({api, cart, salesChannel:salesChannel1, otherSalesChannel:salesChannel2, scopedStoreHeaders:storeHeaders})
  })
})
