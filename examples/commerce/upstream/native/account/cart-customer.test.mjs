// Native Store cart-to-customer linkage: the anonymous and unknown-cart refusals on
// POST /store/carts/:id/customer, linking a cart that has no customer, one that carries a guest email,
// and one the shopper already owns; then locally, which shopper a linked cart belongs to once it is
// refused for another shopper or completed into an order.
//
// Market only, like the rest of native/: directories()[0] is the native server at MARKET_BASE with the
// demo admin bearer; the reference Medusa server at index 1 is never used. Store calls carry a shopper
// bearer (alice, bob) plus the publishable key; the admin legs of the seeded checkout run as
// Bearer admin, which is staff rather than the cart owner (examples/commerce/storefront/auth.blood:8).
//
// Reuse only for the five pinned bodies: they are imported unchanged from
// ../../parity/store-cart-customer/cases.mjs, integration-tests/http/__tests__/cart/store/cart.spec.ts:8885-8891,
// :8893-8906, :8908-8925, :8927-8961 and :8963-9004 of Medusa v2.25.6 (commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9, recorded in that folder's ranges.json and verified by
// ../../check.mjs). ./source-check.mjs in this folder pins the ./-cases.mjs slices only.
//
// Locally authored: the market setup, copied from that suite's own runner
// ../../parity/store-cart-customer/run.test.mjs:7-45, and the two linkage bodies below, which stay in
// their own describe so a linked or completed cart never changes what the reused bodies see. The runner's
// native-only body at :30-37 already checks the version bump and the first-link rule; this slice covers
// ownership instead, so neither assertion is repeated.
import {beforeEach, describe, it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {expect} from "expect"
import {native, seedCatalog, seedOrder} from "./fixture.mjs"
import {cases as cartCustomer} from "../../parity/store-cart-customer/cases.mjs"

const {api, admin, adminHeaders} = native()
const owner = "alice"
const other = "bob"

// A key of this suite's own bound to the new retail channel, so a re-run never widens another
// suite's publishable scope.
const {sales_channel: channel} = await admin("sales-channels", {name:"Account retail"})
const {api_key: key} = await admin("api-keys", {title:"Account cart customer", type:"publishable"})
await admin("api-keys/" + key.id + "/sales-channels", {add: [channel.id]})
const storeHeaders = {headers: {"x-publishable-api-key": key.id}}
const actor = who => ({headers: {...storeHeaders.headers, Authorization: "Bearer " + who}})
const storeHeadersWithCustomer = actor(owner)

const {data: {customer}} = await api.get("/store/customers/me", storeHeadersWithCustomer)
const {data: {customer: otherCustomer}} = await api.get("/store/customers/me", actor(other))
// manage_inventory keeps the two linkage bodies off the level rows ./order-read.test.mjs reserves.
const {product} = await admin("products", {
  title: "Account satchel", status: "published", sales_channels: [{id: channel.id}],
  options: [{title: "Size", values: ["S"]}],
  variants: [{title: "Small", options: {Size: "S"}, manage_inventory: false,
    prices: [{currency_code: "usd", amount: 1000}]}],
})
assert.ok(product.variants?.[0]?.id, "native published no variant for the linkage cart")
assert.notEqual(customer.id, otherCustomer.id, "the closed bearer map bound both shoppers to one row")
const storeCart = (token, email) => api.post("/store/carts", {
  currency_code: "usd", region_id: "reg_us", sales_channel_id: channel.id,
  ...email ? {email} : {}, items: [{variant_id: product.variants[0].id, quantity: 1}],
}, actor(token))

const cart = {}

describe("native Store cart customer", () => {
  beforeEach(async () => {
    // Native carts bind to the session subject independently of the customer link, so every pinned
    // body starts from an unlinked cart of its own.
    Object.assign(cart, (await storeCart(owner)).data.cart)
    assert.equal(cart.customer, null)
  })

  cartCustomer({api, cart, customer, storeHeaders, storeHeadersWithCustomer})
})

describe("native Store cart customer linkage", () => {
  it("refuses another shopper's guest cart and links it for its own shopper", async () => {
    const {data: {cart: theirs}} = await storeCart(other, "guest@account.test")
    expect(theirs.email).toEqual("guest@account.test")
    expect(theirs.customer).toEqual({email:theirs.email,groups:[]})

    const stolen = await api.post(`/store/carts/${theirs.id}/customer`, {},
      {...storeHeadersWithCustomer, validateStatus: status => status === 200 || status === 404})
    expect(stolen.status).toEqual(404)
    expect((await api.get(`/store/carts/${theirs.id}`, actor(other))).data.cart.customer)
      .toEqual({email:theirs.email,groups:[]})

    const linked = (await api.post(`/store/carts/${theirs.id}/customer`, {}, actor(other))).data.cart
    expect(linked.customer).toEqual(expect.objectContaining({
      id: otherCustomer.id, email: otherCustomer.email,
    }))
    expect(linked.email).toEqual(otherCustomer.email)
    expect(linked.customer.id).not.toEqual(customer.id)
  })

  it("carries the linked cart customer onto the order completed from that cart", async () => {
    const catalog = await seedCatalog({api, admin, tag: randomUUID()})
    const placed = await seedOrder({api, admin, adminHeaders, catalog,
      email: customer.email, token: owner})

    // Native keys the order on the cart id and links them in order_cart
    // (examples/commerce/native/sql/30_checkout.sql:110-115), so the cart id is the order read and the
    // link survives checkout as customer_id. Admin projects customer.id as the host subject, not the
    // cust_ row (examples/commerce/native/sql/34_admin_orderread.sql:183-184), which is why the
    // comparison below uses customer_id.
    expect(placed.order.id).toEqual(placed.cart.id)
    const {data: {order}} = await api.get(`/admin/orders/${placed.cart.id}?fields=+customer_id,+email`,
      adminHeaders)
    expect(order.id).toEqual(placed.order.id)
    expect(order.email).toEqual(customer.email)
    expect(order.customer_id).toEqual(customer.id)
    expect(order.customer_id).not.toEqual(otherCustomer.id)
  })
})
