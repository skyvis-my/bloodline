// Store payment session patches against the native server. Two bodies of the pinned module
// ../../payments/update-payment-session.mjs cannot run here, so they are not imported:
//   "doesn't let the client overwrite data set by the provider" and "rejects a session that is being
//   authorized" both resolve Modules.PAYMENT, and in market mode that is psql over market.* views
//   (../../payments/payment-module.mjs:44-95) which the native database does not carry.
// The first pinned case is restated below with the provider the native projection reports:
// shop.session_update returns the session through session_response with provider hardcoded to the
// storefront alias (native/sql/70_session_update.sql:69, native/sql/23_sessions.sql:88-99), so the
// patch response never echoes pp_system_default.
import assert from "node:assert/strict"
import {describe, it} from "node:test"
import {expect} from "expect"
import {nativePayments, refusalMessage} from "./fixture.mjs"

const fixture = await nativePayments()
const {api, storeHeaders, amount, patchSession, createPaymentSession} = fixture

// 23_sessions.sql:94-95
const COLLECTION_KEYS = ["amount", "currency_code", "id", "payment_sessions"]
// 23_sessions.sql:90-91
const SESSION_KEYS = ["amount", "currency_code", "data", "id", "provider_id", "status"]

// The patch keeps the collection it was addressed to and carries exactly one session, so every case
// reads that session out of the collection projection rather than trusting the top-level echo.
async function patched(collection, session, client_data) {
  const {data} = await patchSession(collection.id, session.id, client_data)
  assert.deepEqual(Object.keys(data.payment_collection).sort(), COLLECTION_KEYS)
  assert.equal(data.payment_collection.id, collection.id)
  assert.equal(data.payment_collection.amount, amount)
  const [current] = data.payment_collection.payment_sessions
  assert.deepEqual(Object.keys(current).sort(), SESSION_KEYS)
  assert.equal(current.id, session.id)
  assert.equal(data.payment_session.id, session.id)
  return current
}

describe("native Store payment session updates", () => {
  it("stores the client data under data.client", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()
    assert.deepEqual(paymentSession.data, {})

    const updated = await patched(paymentCollection, paymentSession,
      {payment_method: {type: "scheme"}})

    assert.equal(updated.provider_id, "offline")
    assert.equal(updated.status, "pending")
    assert.equal(updated.amount, amount)
    assert.equal(updated.currency_code, "usd")
    assert.deepEqual(updated.data, {client: {payment_method: {type: "scheme"}}})
  })

  it("merges into the previous client data and clears properties set to null", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()

    await patchSession(paymentCollection.id, paymentSession.id,
      {payment_method: {type: "scheme"}, browser_info: {language: "en-US"}})
    const updated = await patched(paymentCollection, paymentSession,
      {payment_method: null, details: {threeDSResult: "abc"}})

    // `data.client || patch` keeps an explicit null instead of deleting the key
    // (native/sql/70_session_update.sql:61-67).
    assert.deepEqual(updated.data.client, {
      payment_method: null,
      browser_info: {language: "en-US"},
      details: {threeDSResult: "abc"},
    })
  })

  it("keeps client data out of the provider namespace", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()

    const first = await patched(paymentCollection, paymentSession, {payment_received: true})
    assert.equal(first.data.client.payment_received, true)
    // The projection only ever emits {client}, so a client patch cannot reach the level the module
    // reads provider receipts from (native/sql/70_session_update.sql:69-70,
    // pinned the same way for the store surface at native/http/session_patch.blood:65-72).
    assert.equal(Object.keys(first.data).length, 1)
    assert.equal(first.data.payment_received, undefined)

    const again = await patched(paymentCollection, paymentSession, {brand: "nativeshop"})
    assert.deepEqual(again.data.client, {payment_received: true, brand: "nativeshop"})
  })

  it("rejects a body with properties other than data", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()
    const url = `${fixture.sessionsPath(paymentCollection.id)}/${paymentSession.id}`

    // shop.session_update demands the body be exactly {session_id, client_data|data} once the route
    // injects the path id (native/sql/70_session_update.sql:15-20, pinned at session_patch.blood:53-54).
    const reserved = await api.post(url, {client_data: {browser_info: {}}, status: "authorized"}, storeHeaders)
      .catch(error => error)
    assert.equal(reserved.response?.status, 400)
    assert.equal(reserved.response.data.message, refusalMessage(400))

    for (const body of [{}, {client_data: "text"}, {data: null}, null]) {
      const error = await api.post(url, body, storeHeaders).catch(caught => caught)
      assert.equal(error.response?.status, 400, `${JSON.stringify(body)} is not a client patch`)
    }
  })

  it("treats an empty client patch as a no-op merge", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()
    const empty = await patchSession(paymentCollection.id, paymentSession.id, {}).catch(error => error)

    // An empty object is still an object, so the merge is a no-op rather than a refusal
    // (native/sql/70_session_update.sql:15-20,63-64).
    assert.equal(empty.data.payment_collection.id, paymentCollection.id)
    assert.deepEqual(empty.data.payment_collection.payment_sessions[0].data, {client: {}})
  })

  it("refuses a session that belongs to another payment collection", async () => {
    const {paymentCollection: owned, paymentSession} = await createPaymentSession()
    const {paymentCollection: other} = await createPaymentSession()
    assert.notEqual(other.id, owned.id)

    const error = await patchSession(other.id, paymentSession.id,
      {browser_info: {language: "en-US"}}).catch(caught => caught)
    // The session lookup is scoped to the addressed collection
    // (native/sql/70_session_update.sql:40-43, pinned for a foreign actor at session_patch.blood:49-51).
    assert.equal(error.response?.status, 404)
    assert.equal(error.response.data.message, `Payment session with id: ${paymentSession.id} was not found in payment collection ${other.id}`)

    // The owning collection still serves it, so the refusal was about the link and not the row.
    const survivor = await patched(owned, paymentSession, {browser_info: {language: "en-US"}})
    assert.equal(survivor.id, paymentSession.id)
    assert.deepEqual(survivor.data.client, {browser_info: {language: "en-US"}})
  })

  it("refuses a malformed collection or session identifier", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()
    const paths = [
      `${fixture.sessionsPath("paycol_short")}/${paymentSession.id}`,
      `${fixture.sessionsPath(paymentCollection.id)}/paysess_short`,
      `${fixture.sessionsPath(paymentCollection.id)}/paysess_${"0".repeat(24)}`,
    ]
    // Both identifiers are matched by shape before any row is read
    // (native/sql/70_session_update.sql:11-14).
    for (const path of paths) {
      const error = await api.post(path, {client_data: {}}, storeHeaders).catch(caught => caught)
      assert.equal(error.response?.status, 404, `${path} must not resolve`)
    }
  })

  it("keeps the session and its stored client data across repeated patches", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()
    const client_data = {payment_method: {type: "scheme"}, browser_info: {language: "en-US"}}

    const first = await patched(paymentCollection, paymentSession, client_data)
    const second = await patched(paymentCollection, paymentSession, client_data)

    assert.equal(second.id, first.id)
    assert.equal(second.id, paymentSession.id)
    assert.deepEqual(second.data.client, client_data)
    expect(second).toEqual(expect.objectContaining({provider_id: "offline", status: "pending", amount}))
  })

  it("carries nulls forward through successive patches", async () => {
    const {paymentCollection, paymentSession} = await createPaymentSession()

    await patchSession(paymentCollection.id, paymentSession.id,
      {browser_info: {language: "en-US"}, details: {result: "ok"}})
    await patchSession(paymentCollection.id, paymentSession.id, {details: null, three_ds: {attempt: 1}})
    const latest = await patched(paymentCollection, paymentSession, {three_ds: null})

    assert.deepEqual(latest.data.client, {
      browser_info: {language: "en-US"}, details: null, three_ds: null,
    })
  })
})
