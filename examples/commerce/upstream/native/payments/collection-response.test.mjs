// Native payment collection response contracts: what a collection is created with, re-created
// with, retired with, and read back as through Admin. Market only, like the rest of native/.
// Every key set here is the closed projection of the SQL that builds it, so an added or renamed
// field fails loudly instead of drifting: shop.collection and shop.session_response in
// examples/commerce/native/sql/23_sessions.sql, shop.payment_get in native/sql/40_payment.sql.
import assert from "node:assert/strict"
import {describe, it} from "node:test"
import {nativePayments} from "./fixture.mjs"

const fixture = await nativePayments()
const {quoteDetails, api, adminHeaders, storeHeaders, providerId, amount, regionWithProvider, product,
  selectSession, createPaymentCollection, createPaymentSession} = fixture

const collectionPath = fixture.collectionPath
const cartPath = id => `/store/carts/${id}`
// The fixture quotes each cart, which is what makes collection.amount the quoted total.
const create = async cart_id => (await api.post(collectionPath, {cart_id}, storeHeaders)).data.payment_collection
const select = (id, provider = providerId) => selectSession(id, {provider_id: provider})
const collect = async () => (await createPaymentCollection(regionWithProvider.id)).paymentCollection

// 23_sessions.sql:79-82
const CREATED_KEYS = ["amount", "amount_minor", "cart_id", "currency", "currency_code", "id", "sessions", "version"]
// 23_sessions.sql:94-95
const UPDATED_KEYS = ["amount", "currency_code", "id", "payment_sessions"]
// 23_sessions.sql:90-91
const SESSION_KEYS = ["amount", "currency_code", "data", "id", "provider_id", "status"]
// 40_payment.sql:17-25, minus the pp_external-only capture_status at 40_payment.sql:26-28
const ADMIN_KEYS = ["amount", "capture", "captured_at", "captures", "collection_id", "created_at", "currency",
  "currency_code", "id", "provider", "refunds", "status", "version"]

describe("native payment collection responses", () => {
  it("creates a collection with the quoted amount and an empty session list", async () => {
    const collection = await collect()
    assert.ok(collection.id.startsWith("paycol_"))
    assert.equal(collection.amount, amount)
    assert.equal(collection.amount_minor, amount)
    assert.equal(collection.currency_code, "usd")
    assert.equal(collection.currency, "usd")
    assert.ok(Number.isInteger(collection.version))
    assert.deepEqual(collection.sessions, [])
    assert.deepEqual(Object.keys(collection).sort(), CREATED_KEYS)
    // The native projection never emits requested_at or a status, unlike the upstream store DTO.
    assert.equal(collection.requested_at, undefined)
    assert.equal(collection.status, undefined)
  })

  it("re-creating for the same quoted cart returns the stored collection unchanged", async () => {
    const {cart, paymentCollection} = await createPaymentCollection(regionWithProvider.id)
    const again = await create(cart.id)
    assert.equal(again.id, paymentCollection.id)
    assert.equal(again.amount, paymentCollection.amount)
    assert.deepEqual(again, paymentCollection)
    const other = await collect()
    assert.notEqual(other.id, paymentCollection.id)
  })

  it("retires provider selection once the cart moves past the collection's quote", async () => {
    const {cart, paymentCollection} = await createPaymentCollection(regionWithProvider.id)
    const {data: {payment_session: opened}} = await select(paymentCollection.id)
    assert.equal(opened.version, paymentCollection.version)
    const {data: {cart: changed}} = await api.post(cartPath(cart.id) + "/line-items",
      {variant_id: product.variants[0].id, quantity: 1}, storeHeaders)
    assert.ok(changed.version > paymentCollection.version, "a line item must advance the cart version")
    // The line edit clears delivery and tax. Compare both carts at the same destination.
    const {data: {cart: refreshed}} = await api.post(cartPath(cart.id) + "/quote", quoteDetails, storeHeaders)
    assert.ok(refreshed.quote.total > paymentCollection.amount, "the retired collection no longer covers the cart")
    // The stale collection is retired, so re-selecting a provider on it is refused. Mirrors
    // native/cart.test.mjs, which proves the same rule through a promo code and a new collection.
    await assert.rejects(select(paymentCollection.id), error => error.response?.status === 412)
  })

  it("returns the collection carrying exactly one pending session after provider selection", async () => {
    const collection = await collect()
    const {data} = await select(collection.id)
    const updated = data.payment_collection
    assert.equal(updated.id, collection.id)
    assert.equal(updated.amount, amount)
    assert.equal(updated.currency_code, "usd")
    assert.deepEqual(Object.keys(updated).sort(), UPDATED_KEYS)
    assert.equal(updated.payment_sessions.length, 1)
    const [session] = updated.payment_sessions
    assert.ok(session.id.startsWith("paysess_"))
    assert.equal(session.provider_id, providerId)
    assert.equal(session.status, "pending")
    assert.equal(session.amount, amount)
    assert.equal(session.currency_code, "usd")
    assert.deepEqual(session.data, {})
    assert.deepEqual(Object.keys(session).sort(), SESSION_KEYS)
    assert.equal(data.payment_session.id, session.id)
    assert.equal(data.payment_session.collection_id, collection.id)
    assert.equal(data.payment_session.version, collection.version)
  })

  it("reads the selected session back through Admin with the payment_get fields", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()
    const {data: {payment_session: read}} = await api.get("/admin/payments/" + paymentSession.id, adminHeaders)
    assert.equal(read.id, paymentSession.id)
    assert.equal(read.collection_id, paymentCollection.id)
    assert.equal(read.provider, "offline")
    assert.equal(read.status, "pending")
    assert.equal(read.amount, amount)
    assert.equal(read.currency_code, "usd")
    assert.ok(read.created_at)
    assert.equal(read.captured_at, null)
    assert.equal(read.capture, null)
    assert.deepEqual(read.captures, [])
    assert.deepEqual(read.refunds, [])
    assert.deepEqual(Object.keys(read).sort(), ADMIN_KEYS)
    await assert.rejects(api.get("/admin/payments/paysess_" + "0".repeat(32), adminHeaders),
      error => error.response?.status === 404)
  })
})
