// Lane p15_customer, scope store: the Store cart-to-session binding. Market only, like the rest of
// native/ — directories()[0] is the native server at MARKET_BASE with the demo admin bearer.
//
// Locally authored. ../account/cart-customer.test.mjs already pins the five reused
// cart/store/cart.spec.ts bodies plus the cross-shopper refusal and the order carry-over, so nothing
// here repeats those assertions. This suite covers the two things that suite does not: whether the
// link survives the cart's own priced state, and what market does to a cart that a caller with no
// actor, or with someone else's actor, tries to claim.
//
// The binding market implements is shop.link_customer (native/sql/66_contacts.sql:243-267). It moves
// only cart.customer_id, cart.email and the details.email echo, bumps metadata.version and drops the
// quoted total; it never touches cart_line_item or the coupon list in metadata.details. The
// assertions below are the observable form of that, so a future binder that rebuilds the cart would
// fail here rather than silently re-price the shopper's basket.
//
// Note the deliberate absence of a guest-cart adoption case: market stamps metadata.subject at
// creation (native/sql/20_cart.sql:223) and every cart route re-checks it through shop.cart_access
// (native/sql/00_core.sql:31-37), so a cart opened before login can never be claimed by the subject
// who logs in later. The last body pins that as current behaviour instead of asserting Medusa's.
//
// Run: sh run.sh native contracts customer-store
import {before, describe, it} from "node:test"
import assert from "node:assert/strict"
import {randomUUID} from "node:crypto"
import {native, seedCatalog} from "../account/fixture.mjs"

const {api, admin} = native()
const owner = "alice"
const stranger = "bob"
const session = who => ({headers: {Authorization: "Bearer " + who}})
const any = status => status > 0
const tag = randomUUID().slice(0, 8)
const code = "CARTSESSION" + tag

const catalog = {}
const cart = {}

async function openLine(sessionToken) {
  const {data: {cart: opened}} = await api.post("/store/carts", {
    region_id: catalog.region,
    items: [{variant_id: catalog.variant.id, quantity: 1}],
  }, session(sessionToken))
  assert.ok(opened?.id, "market refused the storefront cart body")
  return opened
}

describe("native Store cart session binding", () => {
  before(async () => {
    Object.assign(catalog, await seedCatalog({api, admin, tag}))
    const {promotion} = await admin("promotions", {
      code, type: "standard", status: "active",
      application_method: {
        type: "fixed", target_type: "items", allocation: "across", currency_code: "usd",
        value: 100, apply_to_quantity: 1,
        target_rules: [{attribute: "items.product_id", operator: "in", values: [catalog.product.id]}],
      },
    })
    assert.ok(promotion?.id, "market created no coupon promotion")
  })

  it("refuses a cart link that carries no actor", async () => {
    Object.assign(cart, await openLine(owner))
    // /store/carts/{id}/customer is credential-exempt (admin/server.blood:555), so an anonymous
    // caller reaches the route guard rather than the transport refusal, and gets the same
    // unauthorized projection as an actor-less registration.
    const anonymous = await api.post(`/store/carts/${cart.id}/customer`, {},
      {headers: {}, validateStatus: any})
    assert.equal(anonymous.status, 401)
    assert.deepEqual(anonymous.data, {type: "unauthorized", message: "Unauthorized"})
    const held = await api.get(`/store/carts/${cart.id}`, session(owner))
    assert.equal(held.data.cart.customer, null)
    assert.equal(held.data.cart.customer_id ?? null, null)
  })

  it("refuses another session's cart without moving it", async () => {
    const {data: {cart: theirs}} = await api.post("/store/carts", {
      region_id: catalog.region,
      items: [{variant_id: catalog.variant.id, quantity: 1}],
    }, session(stranger))
    const stolen = await api.post(`/store/carts/${theirs.id}/customer`, {},
      {...session(owner), validateStatus: any})
    assert.equal(stolen.status, 404)
    // shop.link_customer takes shop.owned first, so the refusal happens before any UPDATE.
    const after = await api.get(`/store/carts/${theirs.id}`, {...session(owner), validateStatus: any})
    assert.equal(after.status, 404)
    const stillTheirs = await api.get(`/store/carts/${theirs.id}`, session(stranger))
    assert.equal(stillTheirs.data.cart.customer, null)
    assert.equal(stillTheirs.data.cart.items.length, 1)
  })

  it("keeps the cart's lines and applied promotion when its own session links", async () => {
    Object.assign(cart, await openLine(owner))
    const priced = await api.post(`/store/carts/${cart.id}`, {promo_codes: [code]}, session(owner))
    assert.equal(priced.status, 200)
    const lines = priced.data.cart.items
    const promotions = priced.data.cart.promotions
    assert.equal(lines.length, 1, "the priced cart lost its line")
    assert.ok(promotions.length > 0, "the coupon priced no promotion, so nothing below can prove survival")
    assert.ok(lines.some(line => (line.adjustments ?? []).some(adj => adj.code === code)),
      "the applied coupon left no line adjustment to preserve")

    const linked = await api.post(`/store/carts/${cart.id}/customer`, {}, session(owner))
    assert.equal(linked.status, 200)
    assert.deepEqual(linked.data.cart.items, lines, "linking the customer rewrote the cart lines")
    assert.deepEqual(linked.data.cart.promotions, promotions, "linking the customer dropped the promotion")

    const {data: {customer}} = await api.get("/store/customers/me", session(owner))
    assert.equal(linked.data.cart.customer?.id, customer.id)
    assert.equal(linked.data.cart.email, customer.email)
  })

  it("refuses a cart that a later session did not open", async () => {
    // The gap behind Medusa's "guest cart binds on login": the subject is fixed at creation, so the
    // shopper who signs in afterwards cannot adopt the basket the anonymous session left behind.
    const {data: {cart: earlier}} = await api.post("/store/carts", {
      region_id: catalog.region,
      items: [{variant_id: catalog.variant.id, quantity: 1}],
    }, session(stranger))
    const claimed = await api.post(`/store/carts/${earlier.id}/customer`, {},
      {...session("newbie"), validateStatus: any})
    assert.equal(claimed.status, 404)
    assert.equal((await api.get(`/store/carts/${earlier.id}`, session(stranger))).data.cart.customer, null)
  })
})
