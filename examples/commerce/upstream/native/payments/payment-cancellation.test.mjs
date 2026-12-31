// Native payment cancellation, driven entirely through the routes the native build serves.
//
// The pinned upstream bodies in ../../payments/replace-sessions.mjs are not imported here. Every one
// of them reaches the replacement gate through container.resolve(Modules.PAYMENT) - authorizePaymentSession,
// capturePayment, refundPayment, cancelPayment - and compares the gate's {type:"not_allowed"} reply,
// which is the market server's shape (admin/server.blood:258-260). The native server has no module
// container in this group, and answers a frozen-session write with a bare status (native/sql/
// 70_session_update.sql:52-59). Each behaviour is therefore re-expressed on the native lanes below,
// with no direct SQL and no provider call leaving the process:
//
//   authorized, captured and partially refunded sessions stay frozen - the session takes a payment row
//     through POST /admin/payments/{id}/capture (native/sql/41_capture.sql:1-30), the patch is then 409
//     (native/sql/70_session_update.sql:52-59), a repeat capture returns the stored row instead of
//     writing a second one (native/sql/41_capture.sql:82-90), and the admin session route refuses to
//     open another session on the settled collection (native/admin/orders/40_payments.sql:231-235).
//   a canceled payment unlocks a replacement - the unsettled claim is withdrawn with
//     DELETE /admin/payment-collections/{id} and re-claimed, which mints a new session and a new handle
//     (native/admin/orders/40_payments.sql:336-355).
//   a pending_authorization session is refused with 400 - unreachable in this profile. The only request
//     body that opens one needs the Stripe adapter, which the payments group does not configure
//     (native/sql/23_sessions.sql:170-176, native/payments/outbox.sql:61-63).
import assert from "node:assert/strict"
import {describe, it} from "node:test"
import {randomUUID} from "node:crypto"
import {nativePayments, refusalMessage} from "./fixture.mjs"

const fixture = await nativePayments()
const {api, adminHeaders, storeHeaders, providerId, amount, patchSession, readPayment,
  createPaymentSession} = fixture
const foreign = {headers: {Authorization: "Bearer second-admin"}}
const ghostSession = "paysess_" + "0".repeat(32)
const ghostCollection = "paycol_" + "0".repeat(32)
const ghostOrder = "cart_" + "0".repeat(32)

// 40_payment.sql:17-25, minus the pp_external-only capture_status at 40_payment.sql:26-28.
const PAYMENT_KEYS = ["amount", "capture", "captured_at", "captures", "collection_id", "created_at",
  "currency", "currency_code", "id", "provider", "refunds", "status", "version"]
// 40_payment.sql:35-37
const CAPTURE_KEYS = ["amount", "created_at", "created_by", "currency", "id"]
// 40_payment.sql:41-44, minus the pp_external-only status
const REFUND_ROW_KEYS = ["amount", "created_at", "currency", "id", "note", "reason"]
// 42_refund.sql:113-117, minus the pp_external-only status
const REFUND_KEYS = ["amount", "created_at", "currency", "id", "order_id", "reason"]
// 40_payments.sql:64-72
const COLLECTION_KEYS = ["amount", "captured_amount", "cart_id", "created_at", "currency", "id", "manual",
  "order_id", "payment_sessions", "payments", "requested_by", "reversals", "status"]
// 40_payments.sql:81-85
const SESSION_KEYS = ["amount", "created_at", "currency_code", "data", "id", "provider", "provider_id", "status"]
// 40_payments.sql:96-99
const PAYMENT_ENTRY_KEYS = ["amount", "captured_at", "created_at", "created_by", "currency", "id",
  "provider_id", "session_id"]
// 40_payments.sql:107-110
const REVERSAL_KEYS = ["amount", "currency", "kind", "receipt", "session_id"]

// 34_admin_orderread.sql:75-114 accepts exactly these payment picks, and the derived payment_status is
// emitted only when it is picked (34_admin_orderread.sql:224). There is no GET /admin/payment-collections
// route in this build (upstream/routes.txt), so a settled collection is read back through mark-as-paid,
// which returns the stored document without writing when the collection already carries a capture
// (native/admin/orders/40_payments.sql:321).
const ORDER_FIELDS = "?fields=+payment_status,*payment_collections,*payment_collections.payment_sessions," +
  "*payment_collections.payments"
const readOrder = async id => (await api.get(`/admin/orders/${id}${ORDER_FIELDS}`, adminHeaders)).data.order
const readCollection = (id, order_id) =>
  api.post(`/admin/payment-collections/${id}/mark-as-paid`, {order_id}, adminHeaders)
    .then(response => response.data.payment_collection)
const capture = (session, headers = adminHeaders) => api.post(`/admin/payments/${session}/capture`, undefined,
  {headers: {...headers.headers, "Idempotency-Key": randomUUID(), Prefer: "return=representation"}})
// The capture route now reads an optional {amount} in minor units; an omitted body captures all.
const captureWith = (session, body) => api.post(`/admin/payments/${session}/capture`, body,
  {headers: {...adminHeaders.headers, "Idempotency-Key": randomUUID(), Prefer: "return=representation"}})
const refund = (session, body) => api.post(`/admin/payments/${session.id}/refund`, body,
  {headers: {...adminHeaders.headers, "Idempotency-Key": randomUUID(), Prefer: "return=representation"}})
const cancel = (order, body = {}, headers = adminHeaders) => api.post(`/admin/orders/${order}/cancel`, body, headers)
const openSession = (collection, body) =>
  api.post(`/admin/payment-collections/${collection}/payment-sessions`, body, adminHeaders)

// Completion is guarded by the quoted cart version and an idempotency key, which the storefront client
// always pairs (storefront/verify.blood:12-15), and it keys the order by the cart
// (native/sql/30_checkout.sql:107-114). Prefer keeps the order document in the reply, as
// upstream/native/orders/orders-seed.mjs:71-77 sends it.
async function placedOrder() {
  const {cart, paymentCollection, paymentSession} = await createPaymentSession(providerId)
  const {data} = await api.post(`/store/carts/${cart.id}/complete`, {}, {headers: {...storeHeaders.headers,
    "Idempotency-Key": randomUUID(), "If-Match": `"${cart.version}"`, Prefer: "return=representation"}})
  const orderId = data.order?.id ?? cart.order_id ?? cart.id
  assert.equal(orderId, cart.id, "native checkout keys the order by the cart id")
  return {cart, paymentCollection, paymentSession, orderId}
}

async function refused(promise, status, note = "") {
  const error = await promise.catch(caught => caught)
  assert.equal(error.response?.status, status, `expected a ${status} refusal${note}`)
  const collection = error.config.url.match(/^\/admin\/payment-collections\/([^/]+)\/payment-sessions$/)
  assert.equal(error.response.data.message, status === 404 && collection
    ? "PaymentCollection id not found: " + collection[1] : refusalMessage(status))
  return error
}

describe("native payment cancellation", () => {
  it("captures a settled order's session once and answers a repeat with the stored row", async () => {
    const {paymentCollection, paymentSession, orderId} = await placedOrder()

    // An offline session that was never captured leaves the order pending: 34_admin_orderread.sql:214-220
    // falls through to shop.order_payment (33_orderread.sql:1-12), which wants an authorized amount.
    const before = await readOrder(orderId)
    assert.equal(before.payment_status, "pending")
    assert.equal(before.status, "placed", "30_checkout.sql:107-114 files the order as placed")
    assert.deepEqual(before.payment_collections[0].payments, [])
    assert.equal(before.payment_collections[0].payment_sessions.length, 1)
    assert.equal(before.payment_collections[0].payment_sessions[0].status, "pending")

    // Settlement commands are admin-only and tenant-scoped (native/http/provider_payment.blood:47-48).
    await refused(capture(paymentSession.id, storeHeaders), 403)
    await refused(capture(paymentSession.id, foreign), 404)
    await refused(capture(ghostSession), 404)

    const {data: first} = await capture(paymentSession.id)
    const recorded = first.payment_session
    assert.deepEqual(Object.keys(recorded).sort(), PAYMENT_KEYS)
    assert.equal(recorded.id, paymentSession.id)
    assert.equal(recorded.collection_id, paymentCollection.id)
    assert.equal(recorded.provider, "offline", "shop.payment_get names the storefront alias (40_payment.sql:19-21)")
    assert.equal(recorded.status, "authorized", "record_capture parks the session on authorized (41_capture.sql:19-21)")
    assert.ok(recorded.captured_at, "a recorded capture reports its timestamp")
    assert.equal(recorded.version, paymentCollection.version)
    assert.deepEqual(recorded.refunds, [])
    assert.equal(recorded.captures.length, 1)
    const [captureRow] = recorded.captures
    assert.deepEqual(Object.keys(captureRow).sort(), CAPTURE_KEYS)
    assert.equal(captureRow.amount, amount)
    assert.equal(captureRow.created_by, "admin")
    assert.deepEqual(recorded.capture, captureRow, "capture is the newest capture entry (40_payment.sql:24)")

    assert.equal((await readPayment(paymentSession.id)).capture.id, captureRow.id)
    assert.equal((await readOrder(orderId)).payment_status, "captured")
    const settled = await readCollection(paymentCollection.id, orderId)
    assert.deepEqual(Object.keys(settled).sort(), COLLECTION_KEYS)
    assert.equal(settled.status, "completed", "40_payments.sql:69-71 derives status from the captured balance")
    assert.equal(settled.captured_amount, amount)
    assert.deepEqual(settled.reversals, [])

    // A repeat capture finds the stored payment row and returns it instead of writing a second one
    // (native/sql/41_capture.sql:82-90), so the write is frozen rather than merely refused.
    const {data: repeat} = await capture(paymentSession.id)
    assert.equal(repeat.payment_session.capture.id, captureRow.id)
    assert.equal(repeat.payment_session.captures.length, 1)
    assert.equal((await readCollection(paymentCollection.id, orderId)).captured_amount, amount)
  })

  it("captures part of an authorization, adds a second capture, and bounds refunds to the captures",
    async () => {
    const {paymentCollection, paymentSession, orderId} = await placedOrder()
    const part = Math.max(1, Math.floor(amount / 3))

    // A malformed amount is refused before the ledger is read, and an amount over the remaining
    // authorization is refused as a balance conflict.
    for (const [body, status] of [[{amount: 0}, 400], [{amount: -5}, 400], [{amount: 1.5}, 400],
      [{amount: "5"}, 400], [{currency: "usd"}, 400], [{amount: amount + 1}, 409]]) {
      await refused(captureWith(paymentSession.id, body), status, JSON.stringify(body))
    }
    assert.deepEqual((await readPayment(paymentSession.id)).captures, [])

    const {data: {payment_session: partial}} = await captureWith(paymentSession.id, {amount: part})
    assert.deepEqual(partial.captures.map(row => row.amount), [part])
    assert.equal(partial.captured_at, null, "a partial capture does not complete the payment")
    assert.equal(partial.status, "authorized", "the session still reports its authorization")
    assert.equal((await readOrder(orderId)).payment_status, "partially_captured")
    const held = await readCollection(paymentCollection.id, orderId)
    assert.equal(held.status, "partially_captured", "a capture is not reported as a refund")
    assert.equal(held.captured_amount, part)
    assert.equal(held.payments.length, 1)

    // The refund ceiling is the captured total, never the authorization.
    await refused(refund(paymentSession, {amount: part + 1, reason: "Over the capture"}), 409)

    // An additional capture takes the remainder and completes the authorization.
    const {data: {payment_session: added}} = await captureWith(paymentSession.id, {amount: amount - part})
    assert.deepEqual(added.captures.map(row => row.amount), [part, amount - part])
    assert.ok(added.captured_at, "the closing capture stamps the payment")
    const settled = await readCollection(paymentCollection.id, orderId)
    assert.equal(settled.status, "completed")
    assert.equal(settled.captured_amount, amount)
    assert.equal(settled.payments.length, 2, "each capture is its own payment entry")
    assert.equal(settled.payments.reduce((sum, row) => sum + row.amount, 0), amount, "no amount is dropped")
    assert.equal((await readOrder(orderId)).payment_status, "captured")

    // Nothing remains, so a further capture returns the stored rows instead of writing an empty one.
    const {data: {payment_session: repeated}} = await captureWith(paymentSession.id, {})
    assert.deepEqual(repeated.captures.map(row => row.amount), [part, amount - part])
    const {data: {payment_session: overshot}} = await captureWith(paymentSession.id, {amount: 1})
    assert.deepEqual(overshot.captures.map(row => row.amount), [part, amount - part])

    const {data: {refund: reversal}} = await refund(paymentSession, {amount, reason: "Broken lid"})
    assert.equal(reversal.amount, amount)
    assert.deepEqual((await readPayment(paymentSession.id)).refunds.map(row => row.amount), [amount])
    assert.deepEqual((await readPayment(paymentSession.id)).captures.map(row => row.amount),
      [part, amount - part], "a refund never removes the captures it reverses")
    assert.equal((await readOrder(orderId)).payment_status, "refunded")
    await refused(refund(paymentSession, {amount: 1, reason: "Nothing left"}), 409)
  })

  it("freezes the session and its collection once the payment is recorded", async () => {
    const {paymentCollection, paymentSession, orderId} = await placedOrder()
    const {data: {payment_session: recorded}} = await capture(paymentSession.id)
    assert.ok(recorded.captured_at)

    // The upstream gate answers "can't be replaced because it has an authorized or captured payment"
    // with 400 {type:"not_allowed"} (replace-sessions.mjs:28, admin/server.blood:192-193). The native
    // patch refuses the same write with 409 on two independent guards: the session is no longer pending
    // and its collection is settled (native/sql/70_session_update.sql:53-59).
    await refused(patchSession(paymentCollection.id, paymentSession.id, {frozen: true}), 409)

    // The admin lane refuses a second session on the settled collection for the same reason
    // (native/admin/orders/40_payments.sql:231-235), and nothing was retired: the one session is still
    // the one that was captured (40_payments.sql:229-240 keeps a pending row, and 238 is not reached).
    await refused(openSession(paymentCollection.id, {provider_id: "offline"}), 409)

    const kept = await readCollection(paymentCollection.id, orderId)
    assert.equal(kept.payment_sessions.length, 1, "a settled session is kept, not replaced")
    assert.deepEqual(Object.keys(kept.payment_sessions[0]).sort(), SESSION_KEYS)
    assert.equal(kept.payment_sessions[0].id, paymentSession.id)
    assert.equal(kept.payment_sessions[0].status, "authorized")
    assert.equal(kept.payments.length, 1)
    assert.deepEqual(Object.keys(kept.payments[0]).sort(), PAYMENT_ENTRY_KEYS)
    assert.equal(kept.payments[0].session_id, paymentSession.id)
    assert.equal(kept.payments[0].provider_id, "offline")
    assert.equal(kept.reversals.length, 0)
    assert.equal((await readOrder(orderId)).payment_status, "captured")
  })

  it("refuses a refund the capture cannot cover, in shape and in balance", async () => {
    const {paymentSession, orderId} = await placedOrder()
    const {data: {payment_session: recorded}} = await capture(paymentSession.id)
    assert.ok(recorded.captured_at)

    // shop.refund takes {amount, reason} only, wants a non-blank printable reason, and reads amount as
    // a positive integer of minor units (native/sql/42_refund.sql:26-45).
    const shapes = [
      {},
      {amount: 1},
      {reason: ""},
      {amount: 1, reason: ""},
      {amount: 1, reason: "   "},
      {amount: 1, reason: "broken\nlid"},
      {amount: 1, reason: "broken\tlid"},
      {amount: "1", reason: "Broken lid"},
      {amount: 0, reason: "Broken lid"},
      {amount: -5, reason: "Broken lid"},
      {amount: 1.5, reason: "Broken lid"},
      {amount: 1, reason: "Broken lid", currency_code: "usd"},
    ]
    for (const body of shapes) {
      await refused(refund(paymentSession, body), 400, JSON.stringify(body))
    }
    // A refusal writes nothing: the refund list is still the empty one the capture returned.
    assert.deepEqual((await readPayment(paymentSession.id)).refunds, [])

    // One unit over the captured balance passes the shape arms and fails the balance arms
    // (native/sql/42_refund.sql:96-101).
    await refused(refund(paymentSession, {amount: amount + 1, reason: "Over the balance"}), 409)
    assert.deepEqual((await readPayment(paymentSession.id)).refunds, [])

    // The exact balance is refundable.
    const {data: whole} = await refund(paymentSession, {amount, reason: "Broken lid"})
    assert.deepEqual(Object.keys(whole.refund).sort(), REFUND_KEYS)
    assert.match(whole.refund.id, /^refund_[a-f0-9]{32}$/)
    assert.equal(whole.refund.order_id, orderId)
    assert.equal(whole.refund.amount, amount)
    assert.equal(whole.refund.currency, "usd")
    assert.equal(whole.refund.reason, "Broken lid")
    assert.ok(whole.refund.created_at)

    const refunded = await readPayment(paymentSession.id)
    assert.equal(refunded.refunds.length, 1)
    assert.deepEqual(Object.keys(refunded.refunds[0]).sort(), REFUND_ROW_KEYS)
    assert.equal(refunded.refunds[0].amount, amount)
    assert.equal(refunded.refunds[0].reason, "Broken lid")
    assert.equal(refunded.refunds[0].note, "Broken lid")
    assert.equal(refunded.captures.length, 1, "a refund never removes the capture it reverses")
    assert.equal((await readOrder(orderId)).payment_status, "refunded")

    // With the balance gone the same shape is refused on amount (42_refund.sql:98-100).
    await refused(refund(paymentSession, {amount: 1, reason: "Nothing left"}), 409)
  })

  it("reverses the outstanding balance on cancellation and refuses a second one", async () => {
    const {paymentCollection, paymentSession, orderId} = await placedOrder()
    await capture(paymentSession.id)
    const {data: partial} = await refund(paymentSession, {amount: 1, reason: "Broken lid"})
    assert.equal(partial.refund.amount, 1)

    // Before the cancellation the collection documents one reversal of one unit against the same session.
    const held = await readCollection(paymentCollection.id, orderId)
    assert.equal(held.captured_amount, amount - 1, "the document reports captured minus refunded (40_payments.sql:69)")
    assert.equal(held.reversals.length, 1)
    assert.deepEqual(Object.keys(held.reversals[0]).sort(), REVERSAL_KEYS)
    assert.equal(held.reversals[0].kind, "refund")
    assert.equal(held.reversals[0].amount, 1)
    assert.equal(held.reversals[0].session_id, paymentSession.id)
    assert.equal((await readOrder(orderId)).payment_status, "partially_refunded")

    // A partially refunded session is still frozen (replace-sessions.mjs:52-64; natively the payment row
    // and the settled collection both fire at 70_session_update.sql:53-59).
    await refused(patchSession(paymentCollection.id, paymentSession.id, {late: true}), 409)

    // Cancellation takes no body, so a stray field is refused while the order is still cancellable
    // (native/admin/orders/ops.blood:104-106), and another tenant cannot cancel it (:103).
    await refused(cancel(orderId, {internal_note: "customer asked"}), 400)
    await refused(cancel(orderId, {}, foreign), 404)

    const {data: canceled} = await cancel(orderId)
    assert.equal(canceled.order.id, orderId)
    assert.equal(canceled.order.status, "cancelled")
    assert.ok(canceled.order.canceled_at)
    assert.equal(canceled.order.payment_collections.length, 1)
    // shop.cancel_payments refunds what the earlier refund left and files one credit line per succeeded
    // refund (native/sql/50_fulfill.sql:56-77, pinned at ops.blood:109-123).
    const lines = canceled.order.credit_lines
    assert.equal(lines.length, 2, "the partial refund and the cancellation refund both credit the order")
    assert.equal(lines.reduce((sum, line) => sum + line.amount, 0), amount)
    assert.equal(canceled.order.summary.current_order_total, 0)
    assert.equal(canceled.order.summary.transaction_total, 0)
    assert.equal(canceled.order.summary.pending_difference, 0)
    assert.equal((await readOrder(orderId)).payment_status, "refunded")

    // The cancellation refund is recorded on the same payment, with the server's own note
    // (native/sql/50_fulfill.sql:60-62), and the captured session keeps its authorized status because a
    // capture exists (:79-87).
    const reversed = await readPayment(paymentSession.id)
    assert.equal(reversed.refunds.length, 2)
    assert.deepEqual(reversed.refunds.map(row => row.amount), [1, amount - 1])
    assert.equal(reversed.refunds[1].reason, "Order canceled")
    assert.equal(reversed.status, "authorized")
    assert.equal(reversed.captures.length, 1)

    // Afterwards the order refuses further reversals from every direction: the cancelled-order arm of
    // the refund (42_refund.sql:98), the repeat cancellation (ops.blood:124) and an authorization on a
    // cancelled order (40_payments.sql:383).
    await refused(refund(paymentSession, {amount: 1, reason: "After cancellation"}), 409)
    await refused(cancel(orderId), 400)
    await refused(api.post(`/admin/orders/${orderId}/payment-sessions/authorize`,
      {payment_session_id: paymentSession.id}, adminHeaders), 409)
  })

  it("opens a fresh session once the unsettled claim is withdrawn", async () => {
    const {paymentCollection, paymentSession, orderId} = await placedOrder()

    // An unsettled collection is withdrawable: nothing has been captured and no payment row exists
    // (native/admin/orders/40_payments.sql:342-347).
    const {data: removed} = await api.delete(`/admin/payment-collections/${paymentCollection.id}`, adminHeaders)
    assert.deepEqual(removed, {id: paymentCollection.id, object: "payment-collection", deleted: true})
    assert.deepEqual(Object.keys(removed).sort(), ["deleted", "id", "object"])

    // The session went with the collection, so the order is unpaid again and the handle is gone
    // (payadmin.blood:213-221 proves the same set of refusals).
    assert.equal((await readOrder(orderId)).payment_status, "not_paid")
    await refused(api.get(`/admin/payments/${paymentSession.id}`, adminHeaders), 404)
    await refused(api.delete(`/admin/payment-collections/${paymentCollection.id}`, adminHeaders), 404)
    await refused(openSession(paymentCollection.id, {provider_id: "offline"}), 404)
    // A well-formed handle that was never minted is indistinguishable from a withdrawn one
    // (40_payments.sql:22-26).
    await refused(openSession(ghostCollection, {provider_id: "offline"}), 404, " on an absent collection")

    // A replacement claim mints a new collection with no session, and the first session request opens one
    // (40_payments.sql:157-164 lets a claim land once the earlier one is soft-deleted).
    const {data: claimed} = await api.post("/admin/payment-collections", {order_id: orderId, amount}, adminHeaders)
    const replacement = claimed.payment_collection
    assert.deepEqual(Object.keys(replacement).sort(), COLLECTION_KEYS)
    assert.ok(replacement.id.startsWith("paycol_"))
    assert.notEqual(replacement.id, paymentCollection.id, "a withdrawn claim's handle is not reused")
    assert.equal(replacement.manual, true)
    assert.equal(replacement.requested_by, "admin")
    assert.equal(replacement.currency, "usd")
    assert.equal(replacement.status, "pending")
    assert.equal(replacement.captured_amount, 0)
    assert.equal(replacement.order_id, orderId)
    assert.deepEqual(replacement.payment_sessions, [])
    assert.deepEqual(replacement.payments, [])

    const {data: opened} = await openSession(replacement.id,
      {provider_id: "offline", data: {reference: "counter-7"}})
    const [session] = opened.payment_collection.payment_sessions
    assert.deepEqual(Object.keys(session).sort(), SESSION_KEYS)
    assert.ok(session.id.startsWith("paysess_"))
    assert.notEqual(session.id, paymentSession.id, "the replacement is a new session")
    assert.equal(session.provider, "offline")
    assert.equal(session.status, "pending")
    assert.deepEqual(session.data, {reference: "counter-7"})
    assert.equal(opened.payment_collection.captured_amount, 0)

    // Repeating the request keeps the pending row instead of adding a second one
    // (40_payments.sql:229-240).
    const {data: again} = await openSession(replacement.id, {provider_id: "offline"})
    assert.equal(again.payment_collection.payment_sessions.length, 1)
    assert.equal(again.payment_collection.payment_sessions[0].id, session.id)
  })

  it("settles a replacement claim once and refuses to withdraw or stack it", async () => {
    const {paymentCollection, orderId} = await placedOrder()
    await api.delete(`/admin/payment-collections/${paymentCollection.id}`, adminHeaders)
    const {data: {payment_collection: claimed}} =
      await api.post("/admin/payment-collections", {order_id: orderId, amount}, adminHeaders)
    const {data: {payment_collection: opened}} =
      await openSession(claimed.id, {provider_id: "offline"})
    const session = opened.payment_sessions[0].id
    assert.equal(opened.payment_sessions[0].status, "pending")

    // mark-as-paid runs the same offline capture as the store lane, against the order it settles.
    const paid = (await api.post(`/admin/payment-collections/${claimed.id}/mark-as-paid`,
      {order_id: orderId}, adminHeaders)).data.payment_collection
    assert.equal(paid.status, "completed")
    assert.equal(paid.captured_amount, amount)
    assert.equal(paid.payments.length, 1)
    assert.equal(paid.payments[0].session_id, session)
    assert.equal(paid.payments[0].amount, amount)
    assert.ok(paid.payments[0].captured_at)
    assert.deepEqual(paid.reversals, [])
    assert.equal((await readOrder(orderId)).payment_status, "captured")

    // A repeat settles nothing twice (40_payments.sql:321 returns the stored document early), and the
    // settled collection can no longer be withdrawn (:342-347).
    const twice = await readCollection(claimed.id, orderId)
    assert.equal(twice.payments.length, 1)
    assert.equal(twice.payment_sessions.length, 1)
    assert.equal(twice.captured_amount, amount)
    await refused(api.delete(`/admin/payment-collections/${claimed.id}`, adminHeaders), 409)

    // The order is already covered, so a second claim is refused instead of stacked (:157-164), and a
    // claim aimed at an order the collection does not belong to is refused (:314).
    await refused(api.post("/admin/payment-collections", {order_id: orderId, amount}, adminHeaders), 409)
    await refused(api.post(`/admin/payment-collections/${claimed.id}/mark-as-paid`,
      {order_id: ghostOrder}, adminHeaders), 409)
    await refused(api.post(`/admin/payment-collections/${claimed.id}/payment-sessions`,
      {provider_id: "offline"}, foreign), 404)
  })
})
