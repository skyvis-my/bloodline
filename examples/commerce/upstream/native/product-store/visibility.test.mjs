// Store-side catalogue scope that upstream never pins, so it is a local regression and stays
// out of the source counts. Upstream's publishable-key cases already run natively:
// ../catalog/product-scope.mjs through ./../variants.test.mjs and
// ../visibility/channel-errors.mjs through ./../channel-errors.test.mjs, and the 70 pinned
// bodies in ../parity/store-products, ../parity/store-product-inventory and
// ../parity/store-product-taxes complete the 78 declarations of
// integration-tests/http/__tests__/product/store/product.spec.ts. Nothing here repeats them.
//
// What is added is the part of "only published variants in an enabled channel" that Medusa's
// spec leaves out: a channel can leave the key's scope by being disabled rather than by being
// unlinked, and both routes have to hide the same rows. The listing and the direct read are
// checked together because a catalogue that filters only the listing would still hand out a
// product by ID. The field-selection checks then confirm that narrowing the scope also narrows
// the projection, and that a publishable key never receives the private external_id it did not
// ask for.
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {after, before, describe, it} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"

assert.equal(process.env.COMMERCE_SUBJECT, "native")
const [{api: client, adminHeaders, storeHeaders: shopper}] = directories()
// The bearer identity selects the tenant, so every Store call here is authenticated as well as
// scoped by the publishable key.
const api = client.create({headers: shopper.headers})
const fixtures = "product-store-" + randomUUID().slice(0, 8)
const storeHeaders = {headers: {}}
const post = async (path, body) => (await client.post("/admin/" + path, body, adminHeaders)).data
const channelIds = []
const productIds = []
const keys = []
const listing = {}

async function createChannel(name) {
  const {sales_channel: channel} = await post("sales-channels",
    {name: fixtures + " " + name, description: fixtures})
  assert.ok(channel.id, "sales-channel setup returned no ID")
  channelIds.push(channel.id)
  return channel
}

async function createProduct(title, attributes) {
  const {product} = await post("products", {
    title, status: "published", shipping_profile_id: listing.profile.id,
    options: [{title: "size", values: ["one"]}],
    variants: [{title: "one", options: {size: "one"}, manage_inventory: false,
      prices: [{amount: 3000, currency_code: "usd"}]}],
    ...attributes,
  })
  assert.ok(product.id, "product setup returned no ID")
  productIds.push(product.id)
  return product
}

const rows = async query => (await api.get("/store/products" + (query ?? ""), storeHeaders)).data
const listed = async query => (await rows(query)).products.map(row => row.id)

describe("native Store catalogue channel scope", () => {
  const channel = {}
  const sibling = {}
  const hidden = {}
  const outside = {}

  before(async () => {
    listing.profile = (await post("shipping-profiles", {name: fixtures, type: "default"}))
      .shipping_profile
    assert.ok(listing.profile.id, "shipping-profile setup returned no ID")
    Object.assign(channel, await createChannel("enabled"))
    Object.assign(sibling, await createProduct(fixtures + " visible",
      {sales_channels: [{id: channel.id}], external_id: fixtures + "-visible"}))
    Object.assign(hidden, await createProduct(fixtures + " draft",
      {status: "draft", sales_channels: [{id: channel.id}]}))
    Object.assign(outside, await createProduct(fixtures + " unlinked", {external_id: fixtures}))
    const {api_key: key} = await post("api-keys", {title: fixtures, type: "publishable"})
    assert.ok(key.id, "publishable-key setup returned no handle")
    keys.push(key.id)
    const {data} = await client.post("/admin/api-keys/" + key.id + "/sales-channels",
      {add: [channel.id]}, adminHeaders)
    assert.deepEqual(data.sales_channels.map(row => row.id), [channel.id])
    storeHeaders.headers["x-publishable-api-key"] = key.id
  })

  after(async () => {
    for (const id of productIds.splice(0)) await client.delete("/admin/products/" + id, adminHeaders)
    for (const id of keys.splice(0)) await client.delete("/admin/api-keys/" + id, adminHeaders)
    for (const id of channelIds.splice(0)) {
      await client.delete("/admin/sales-channels/" + id, adminHeaders)
    }
    if (listing.profile.id) {
      await client.delete("/admin/shipping-profiles/" + listing.profile.id, adminHeaders)
    }
  })

  it("lists only the products the key's enabled channel carries", async () => {
    assert.deepEqual(await listed(), [sibling.id])
    const {count} = await rows()
    assert.equal(count, 1)
    await api.get("/store/products/" + sibling.id, storeHeaders)
  })

  it("keeps a draft in that same enabled channel out of both reads", async () => {
    assert.deepEqual(await listed(), [sibling.id])
    const direct = await api.get("/store/products/" + hidden.id, storeHeaders)
      .then(() => null, error => error.response?.status)
    assert.equal(direct, 404)
  })

  it("keeps a published product outside the key's scope out of both reads", async () => {
    assert.deepEqual(await listed(), [sibling.id])
    const direct = await api.get("/store/products/" + outside.id, storeHeaders)
      .then(() => null, error => error.response?.status)
    assert.equal(direct, 404)
  })

  it("drops every row when the sole channel is disabled instead of unlinked", async () => {
    await post("sales-channels/" + channel.id, {is_disabled: true})
    assert.deepEqual(await listed(), [])
    assert.equal((await rows()).count, 0)
    const direct = await api.get("/store/products/" + sibling.id, storeHeaders)
      .then(() => null, error => error.response?.status)
    assert.equal(direct, 404)
  })

  it("restores the same rows when the channel is enabled again", async () => {
    await post("sales-channels/" + channel.id, {is_disabled: false})
    assert.deepEqual(await listed(), [sibling.id])
    await api.get("/store/products/" + sibling.id, storeHeaders)
  })

  it("hides the row once the product leaves the channel", async () => {
    await post("sales-channels/" + channel.id + "/products", {remove: [sibling.id]})
    assert.deepEqual(await listed(), [])
    const direct = await api.get("/store/products/" + sibling.id, storeHeaders)
      .then(() => null, error => error.response?.status)
    assert.equal(direct, 404)
    await post("sales-channels/" + channel.id + "/products", {add: [sibling.id]})
    assert.deepEqual(await listed(), [sibling.id])
  })

  it("answers a field request with nothing but the requested field and the id", async () => {
    const {products} = await rows("?fields=handle")
    assert.deepEqual(products.map(row => row.id), [sibling.id])
    assert.deepEqual(Object.keys(products[0]), ["handle", "id"])
    assert.ok(products[0].handle.length > 0, "handle selection returned no handle")
  })

  it("keeps external_id off the catalogue until the caller asks for it by name", async () => {
    const plain = (await rows()).products.find(row => row.id === sibling.id)
    assert.equal(plain.external_id, undefined)
    const asked = (await rows("?fields=+external_id")).products
      .find(row => row.id === sibling.id)
    assert.equal(asked.external_id, fixtures + "-visible")
  })
})
