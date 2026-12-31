// Payment provider selection on one collection, against the native server.
//
// Canonical selection replaces a pending session. Inspect refusals through the read-only
// Admin endpoint so that verification cannot replace the session being checked.
import assert from "node:assert/strict"
import {describe, it} from "node:test"
import {expect} from "expect"
import {nativePayments, refusalMessage} from "./fixture.mjs"

const fixture = await nativePayments()
const {api, storeHeaders, providerId, amount, regionWithoutProvider, selectSession,
  patchSession, createPaymentCollection, createPaymentSession} = fixture

// 23_sessions.sql:94-95
const COLLECTION_KEYS = ["amount", "currency_code", "id", "payment_sessions"]
// 23_sessions.sql:90-91
const SESSION_KEYS = ["amount", "currency_code", "data", "id", "provider_id", "status"]

// Every accepted selection projects exactly one session; every refusal is checked to leave that
// session untouched, so a helper that reads the projection back keeps the cases honest.
async function selected(response) {
  const {data} = await response
  assert.deepEqual(Object.keys(data.payment_collection).sort(), COLLECTION_KEYS)
  assert.equal(data.payment_collection.payment_sessions.length, 1)
  const [session] = data.payment_collection.payment_sessions
  assert.deepEqual(Object.keys(session).sort(), SESSION_KEYS)
  assert.equal(data.payment_session.id, session.id)
  assert.equal(session.amount, amount)
  assert.equal(session.currency_code, "usd")
  assert.equal(session.status, "pending")
  return session
}

async function refused(collection, body, status) {
  const error = await selectSession(collection.id, body).catch(caught => caught)
  assert.equal(error.response?.status, status, `${JSON.stringify(body)} must be refused`)
  assert.equal(error.response.data.message, refusalMessage(status))
  return error
}

describe("native Store payment provider selection", () => {
  it("serves the canonical provider and the storefront alias from one session", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession(providerId)
    assert.equal(paymentSession.provider_id, providerId)

    // The alias carries the extra offline flag because shop.session matches request bodies exactly
    // (native/sql/23_sessions.sql:118-119); a bare {"provider_id":"offline"} is a different body.
    const aliased = await selected(selectSession(paymentCollection.id,
      {provider_id: "offline", offline: true}))

    assert.equal(aliased.id, paymentSession.id)
    assert.equal(aliased.provider_id, "offline")
    expect(aliased).toEqual(expect.objectContaining({status: "pending", amount}))
  })

  it("answers the alias first and the canonical id second with the same stored row", async () => {
    const {paymentCollection} = await createPaymentCollection()
    const opened = await selected(selectSession(paymentCollection.id,
      {provider_id: "offline", offline: true}))
    const canonical = await selected(selectSession(paymentCollection.id, {provider_id: providerId}))

    assert.equal(canonical.id, opened.id)
    assert.equal(canonical.provider_id, providerId)
    assert.deepEqual(canonical.data, {}, "a stored session carries no client data yet")
  })

  it("refuses a provider change on a collection that already has a session", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession(providerId)

    // pp_external is a real installed provider but is not linked to reg_us outside
    // provider_payment.enable (native/payments/outbox.sql:42-46), so this well-shaped body passes the
    // arms at 23_sessions.sql:120-124 and is then refused for enablement at :152-160 - the same code
    // the stored-provider comparison at :177-180 would return for a linked second provider.
    await refused(paymentCollection, {provider_id: "external",
      data: {payment_reference: "pi_nativeSwitchRefusal"}}, 409)

    const stored = await fixture.readPayment(paymentSession.id)
    assert.equal(stored.id, paymentSession.id)
  })

  it("refuses a provider the cart's region does not enable", async () => {
    // This region carries no link at all (native/sql/23_sessions.sql:152-160). It is quoted without a
    // destination because a fresh region has no country rows, and shop.session reads the stored basis
    // rather than the quote for the default provider (native/sql/23_sessions.sql:145).
    const {paymentCollection, cart} = await createPaymentCollection(regionWithoutProvider.id, {quote: false})

    const disabled = await selectSession(paymentCollection.id, {provider_id: providerId}).catch(e => e)
    assert.equal(disabled.response?.status, 400)
    assert.equal(disabled.response.data.message,
      `Payment provider pp_system_default is not enabled in the cart's region ${regionWithoutProvider.id}.`)
    // External payment references require a destination quote before provider selection.
    await refused(paymentCollection, {provider_id: "external",
      data: {payment_reference: "pi_nativeRegionRefusal"}}, 412)

    // A refusal opens nothing, so the collection still reports an empty session list when read back
    // through the create path (native/sql/23_sessions.sql:72-82).
    const {payment_collection: replayed} =
      (await api.post(fixture.collectionPath, {cart_id: cart.id}, storeHeaders)).data
    assert.equal(replayed.id, paymentCollection.id)
    assert.deepEqual(replayed.sessions, [])
  })

  it("refuses a body the selection whitelist does not carry", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession(providerId)
    const bodies = [
      {provider_id: "pp_pending-auth_pending-auth"},
      {provider_id: "offline"},
      {provider_id: "pp_system_default", data: {}},
      {provider_id: "external"},
      {provider_id: "external", data: {payment_reference: "pi native"}},
      {provider_id: providerId, extra: 1},
    ]
    // Each body fails the exact-match arms (native/sql/23_sessions.sql:116-132) before the collection
    // lookup, so none of them can reach a state or enablement refusal.
    for (const body of bodies) {
      await refused(paymentCollection, body, 400)
    }

    const stored = await fixture.readPayment(paymentSession.id)
    assert.equal(stored.id, paymentSession.id)
  })

  it("refuses a payment method body because no adapter is configured", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession(providerId)

    // {provider_id:"external",data:{payment_method}} is the one whitelisted body whose stored session
    // would open in pending_authorization (native/sql/23_sessions.sql:170-176), and it is unreachable
    // here: provider_payment.authorize rejects before writing when Stripe is off
    // (native/payments/outbox.sql:61-63), so the whole selection is refused.
    await refused(paymentCollection, {provider_id: "external",
      data: {payment_method: "pm_card_visa"}}, 409)

    const stored = await fixture.readPayment(paymentSession.id)
    assert.equal(stored.id, paymentSession.id)
    assert.equal(stored.status, "pending")
  })

  it("keeps the live session patchable after a refused switch", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession(providerId)
    await refused(paymentCollection, {provider_id: "pp_stripe_stripe"}, 400)

    const patched = await patchSession(paymentCollection.id, paymentSession.id,
      {browser_info: {language: "en-US"}})
    const [session] = patched.data.payment_collection.payment_sessions
    assert.equal(session.id, paymentSession.id)
    assert.equal(session.provider_id, "offline", "the patch response reports the storefront alias")
    assert.deepEqual(session.data.client, {browser_info: {language: "en-US"}})
  })
})
