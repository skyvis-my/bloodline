// Native (Bloodline) driver for the api-key-links slice: the key to sales-channel link
// contract, run against the native/market server only.
//
// Pinned bodies live in ./api-key-links-cases.mjs, byte-identical to Medusa v2.25.6 commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9 at
//   integration-tests/http/__tests__/api-key/admin/api-key.spec.ts
//     212-257, 259-293, 295-319, 321-385, 387-461
//   integration-tests/http/__tests__/api-key/admin/publishable-key.spec.ts
//     161-177, 211-235, 237-264, 266-295
// The same ranges are in ./api-key-links.ranges.json, checked with
//   node examples/commerce/upstream/native/settings/source-check.mjs /tmp/medusa-ref api-key-links
//
// Native adaptations, all of them setup rather than case text, so no pinned body is touched:
//   - directories() index 0 is the native server and index 1 is reference Medusa. Only index 0
//     is bound here; the reference server is never called.
//   - Admin calls carry Authorization: Bearer admin (adminHeaders) and the storefront shopper is
//     Bearer alice (storeHeaders).
//   - The usable Store token for a publishable key is the returned api_key.id, sent as
//     x-publishable-api-key, exactly as native/channel-errors.test.mjs establishes.
//   - ApiKeyType is passed in as the two enum strings from
//     packages/core/utils/src/api-key/api-key-type.ts instead of imported from @medusajs/utils.
//   - pubKey1, salesChannel1 and salesChannel2 are re-created before every test. Upstream seeds
//     the key once in beforeAll (publishable-key.spec.ts 16-37) and the channels in beforeEach
//     (187-209) on a database snapshot per test; natively the links are durable rows, so a reused
//     key would carry the previous test's links into an equality assertion.
//   - Keys and channels minted inside the pinned bodies are collected with a response interceptor
//     (the technique native/visibility.test.mjs uses for products), because the pinned text owns
//     those calls and the suite cannot reach the IDs any other way. after() deletes every key,
//     channel and product this suite leaves behind.
//
// Boundary with native/channel-errors.test.mjs: that suite links a channel as setup only and
// pins the Store-side errors for a channel the key never held (GET /store/products with a foreign
// sales_channel_id). This suite owns the admin link contract itself - add, idempotent re-add,
// list, remove, the zero-channel state, and the revoke and delete cascade that detaches links -
// plus the Store consequence of removing a channel the key did hold. No case is repeated between
// them.
//
// Unverified until a run, because no server is up here and this suite was never executed:
//   - GET /admin/api-keys/:id is expected to carry sales_channels with no fields parameter, which
//     the publishable-key scope bodies (211-235, 237-264, 266-295) assert. The api-key bodies use
//     ?fields=*sales_channels, so the default projection is the open question.
//   - revoked_by is asserted as a user_ identifier (387-461, 161-177). Native admin auth is a
//     static Bearer admin token, so whether an actor id is recorded at all is an open question.
//   - the exact error strings for a secret key and an unknown channel (259-293, 295-319).
import assert from "node:assert/strict"
import {after, before, beforeEach, describe, it} from "node:test"
import {directories} from "../../currency/currency-fixture.mjs"
import {cases} from "./api-key-links-cases.mjs"

const [{api, adminHeaders, storeHeaders}] = directories()
// The two ApiKeyType members the pinned payloads send, from @medusajs/utils upstream.
const ApiKeyType = {PUBLISHABLE: "publishable", SECRET: "secret"}

describe("native API key sales-channel links", () => {
  const pubKey1 = {}
  const salesChannel1 = {}
  const salesChannel2 = {}
  const keys = []
  const channels = []
  const products = []
  let observer

  const create = async (path, listKey, input, tracked) => {
    const {data} = await api.post(path, input, adminHeaders)
    const row = data[listKey]
    assert.ok(row?.id, path + " setup returned no ID")
    if (tracked) tracked.push(row.id)
    return row
  }
  const sweep = async (path, ids) => {
    while (ids.length) await api.delete(path + "/" + ids.pop(), adminHeaders).catch(() => {})
  }
  const link = (id, input) => api.post("/admin/api-keys/" + id + "/sales-channels", input, adminHeaders)
  const linked = async id =>
    (await api.get("/admin/api-keys/" + id + "?fields=*sales_channels", adminHeaders)).data.api_key

  before(() => {
    observer = api.interceptors.response.use(response => {
      const {config, data} = response
      if (config.method === "post" && config.url === "/admin/api-keys" && data?.api_key?.id)
        keys.push(data.api_key.id)
      if (config.method === "post" && config.url === "/admin/sales-channels" && data?.sales_channel?.id)
        channels.push(data.sales_channel.id)
      return response
    })
  })

  after(async () => {
    if (observer !== undefined) api.interceptors.response.eject(observer)
    await sweep("/admin/products", products)
    await sweep("/admin/api-keys", keys)
    await sweep("/admin/sales-channels", channels)
  })

  beforeEach(async () => {
    Object.assign(pubKey1, await create("/admin/api-keys", "api_key",
      {title: "sample key", type: ApiKeyType.PUBLISHABLE}))
    Object.assign(salesChannel1, await create("/admin/sales-channels", "sales_channel",
      {name: "test name", description: "test description"}))
    Object.assign(salesChannel2, await create("/admin/sales-channels", "sales_channel",
      {name: "test name 2", description: "test description 2"}))
  })

  cases({api, adminHeaders, ApiKeyType, pubKey1, salesChannel1, salesChannel2})

  // No upstream body adds the same channel twice, so this is a native case rather than a pin.
  it("holds one link when the same channel is added twice", async () => {
    const first = (await link(pubKey1.id, {add: [salesChannel1.id]})).data.api_key
    const again = (await link(pubKey1.id, {add: [salesChannel1.id]})).data.api_key
    assert.deepEqual(first.sales_channels.map(channel => channel.id), [salesChannel1.id])
    assert.deepEqual(again.sales_channels.map(channel => channel.id), [salesChannel1.id])
    assert.deepEqual((await linked(pubKey1.id)).sales_channels.map(channel => channel.id),
      [salesChannel1.id])
  })

  it("starts unlinked and returns to zero channels after the last removal", async () => {
    const fresh = await create("/admin/api-keys", "api_key",
      {title: "Unlinked key", type: ApiKeyType.PUBLISHABLE})
    assert.deepEqual((await linked(fresh.id)).sales_channels, [])
    await link(fresh.id, {add: [salesChannel1.id]})
    await link(fresh.id, {add: [], remove: [salesChannel1.id]})
    assert.deepEqual((await linked(fresh.id)).sales_channels, [])
  })

  // The Store-facing half of removing a link: the pinned api-key bodies never leave admin.
  it("hides a product and its cart once the channel leaves the key", async () => {
    const channel = await create("/admin/sales-channels", "sales_channel", {name: "Storefront link"})
    const product = await create("/admin/products", "product", {
      title: "Linked product",
      status: "published",
      sales_channels: [{id: channel.id}],
      options: [{title: "size", values: ["one"]}],
      variants: [{title: "one", options: {size: "one"}, sku: "linked-product-sku",
        prices: [{currency_code: "usd", amount: 10}]}]
    }, products)
    const key = await create("/admin/api-keys", "api_key",
      {title: "Storefront link", type: ApiKeyType.PUBLISHABLE})
    await link(key.id, {add: [channel.id]})
    const scoped = {headers: {...storeHeaders.headers, "x-publishable-api-key": key.id}}
    const cart = (await api.post("/store/carts",
      {region_id: "reg_us", sales_channel_id: channel.id}, scoped)).data.cart
    const visible = async () =>
      (await api.get("/store/products", scoped)).data.products.map(row => row.id)

    assert.ok((await visible()).includes(product.id), "linked product is not listed")
    assert.equal((await api.get("/store/products/" + product.id, scoped)).data.product.id, product.id)
    assert.equal((await api.get("/store/carts/" + cart.id, scoped)).data.cart.id, cart.id)

    await link(key.id, {add: [], remove: [channel.id]})

    assert.ok(!(await visible()).includes(product.id), "product stayed listed after the unlink")
    await assert.rejects(api.get("/store/products/" + product.id, scoped),
      error => error.response?.status === 404)
    await assert.rejects(api.get("/store/carts/" + cart.id, scoped),
      error => error.response?.status === 404)
  })
})
