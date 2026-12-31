// Native Store pending payment completion: the checkout that leaves an order unpaid, and the Admin
// authorization arc that settles it - all of it on routes the native build serves.
//
// The four pinned Medusa v2.25.6 bodies in ../../payments/pending-orders.mjs are not imported here,
// because three of their expectations are not in the native vocabulary and the fourth needs a module
// container this group does not have:
//   order.status "pending"        native checkout files the order as placed (native/sql/30_checkout.sql:107-114)
//   payment_status "awaiting"     no such member: 34_admin_orderread.sql:214-220 derives not_paid,
//                                 refunded/partially_refunded, captured/partially_captured, canceled,
//                                 else shop.order_payment (33_orderread.sql:1-12) = authorized or pending
//   session "pending_authorization" the only body that opens one needs the Stripe adapter, which this
//                                 profile does not configure (23_sessions.sql:170-176,
//                                 native/payments/outbox.sql:61-63), and the handle the pinned cases
//                                 select is refused outright (40_payments.sql:308-310)
//   updatePaymentSession({data:{payment_received:true}}) is container.resolve(Modules.PAYMENT) with a
//                                 provider receipt behind it; natively the admin authorize command
//                                 *is* the confirmation (40_payments.sql:385-391).
// What the pinned cases pin - an order placed while payment is outstanding, an authorization poll that
// answers false until the balance arrives, one payment row when it does, and one order per completion -
// is reproduced below without a provider call.
import assert from "node:assert/strict"
import {describe, it} from "node:test"
import {randomUUID} from "node:crypto"
import {nativePayments, refusalMessage} from "./fixture.mjs"

const fixture = await nativePayments()
const {api, adminHeaders, storeHeaders, providerId, amount, readPayment, createPaymentSession} = fixture
const buyer = {headers: {Authorization: "Bearer bob"}}
const foreign = {headers: {Authorization: "Bearer second-admin"}}
const ghostSession = "paysess_" + "0".repeat(32)
const pendingAuthProviderId = "pp_pending-auth_pending-auth"

// 34_admin_orderread.sql:75-114, and payment_status only when picked (:224).
const ORDER_FIELDS = "?fields=+payment_status,*payment_collections,*payment_collections.payment_sessions," +
  "*payment_collections.payments"
const readOrder = async id => (await api.get(`/admin/orders/${id}${ORDER_FIELDS}`, adminHeaders)).data.order
const authorize = (order, body, headers = adminHeaders) =>
  api.post(`/admin/orders/${order}/payment-sessions/authorize`, body, headers)
const claim = (order_id, amount_minor) =>
  api.post("/admin/payment-collections", {order_id, amount: amount_minor}, adminHeaders)
const openSession = (collection, body) =>
  api.post(`/admin/payment-collections/${collection}/payment-sessions`, body, adminHeaders)
const markPaid = (collection, body) =>
  api.post(`/admin/payment-collections/${collection}/mark-as-paid`, body, adminHeaders)
// A settled collection is read back through mark-as-paid, which returns the stored document without
// writing once the collection carries a capture (40_payments.sql:321). This build has no
// GET /admin/payment-collections route (upstream/routes.txt).
const readCollection = async (id, order_id) => (await markPaid(id, {order_id})).data.payment_collection

// Completion is guarded by the quoted cart version paired with an idempotency key
// (storefront/verify.blood:12-15, native/sql/30_checkout.sql:14-19), and keys the order by the cart id
// (native/sql/30_checkout.sql:107-114). Prefer keeps the order document in the reply, the way
// upstream/native/orders/orders-seed.mjs:71-77 sends it.
const complete = (cart, {key = randomUUID(), version = cart.version, representation = true,
  headers = storeHeaders} = {}) =>
  api.post(`/store/carts/${cart.id}/complete`, representation ? {} : undefined, {headers: {...headers.headers,
    ...(key === null ? {} : {"Idempotency-Key": key}),
    ...(version === null ? {} : {"If-Match": `"${version}"`}),
    ...(representation ? {Prefer: "return=representation"} : {})}})

async function placedOrder() {
  const {cart, paymentCollection, paymentSession} = await createPaymentSession(providerId)
  const {data} = await complete(cart)
  const orderId = data.order?.id ?? cart.order_id ?? cart.id
  assert.equal(orderId, cart.id, "native checkout keys the order by the cart id")
  return {cart, paymentCollection, paymentSession, orderId}
}

async function refused(promise, status, note = "") {
  const error = await promise.catch(caught => caught)
  assert.equal(error.response?.status, status, `expected a ${status} refusal${note}`)
  assert.equal(error.response.data.message, refusalMessage(status))
  return error
}

describe("native Store pending payment completion", () => {
  it("places the order while its offline payment is still outstanding", async () => {
    const {cart, paymentCollection, paymentSession, orderId} = await placedOrder()

    // This is the state the pinned cases call a pending completion: an order that exists, with the
    // session still pending and no payment recorded against it.
    const order = await readOrder(orderId)
    assert.equal(order.id, cart.id)
    assert.equal(order.status, "placed")
    assert.equal(order.payment_status, "pending", "shop.order_payment has no awaiting member (33_orderread.sql:1-12)")
    assert.equal(order.currency_code, "usd")
    assert.equal(order.payment_collections.length, 1)
    const [collection] = order.payment_collections
    assert.equal(collection.id, paymentCollection.id)
    assert.equal(collection.amount, amount)
    assert.equal(collection.currency_code, "usd")
    assert.deepEqual(collection.payments, [], "an outstanding session records no payment row yet")
    assert.equal(collection.payment_sessions.length, 1)
    assert.deepEqual(collection.payment_sessions[0],
      {id: paymentSession.id, provider_id: providerId, status: "pending"})

    // The storefront still reports the session as pending, keyed by the collection it was opened on.
    const held = await readPayment(paymentSession.id)
    assert.equal(held.id, paymentSession.id)
    assert.equal(held.collection_id, paymentCollection.id)
    assert.equal(held.status, "pending")
    assert.equal(held.provider, "offline")
    assert.equal(held.captured_at, null)
    assert.deepEqual(held.captures, [])
  })

  it("refuses an unguarded, stale or foreign completion and places no order", async () => {
    const {cart, paymentSession} = await createPaymentSession(providerId)

    // A completion without a key carries no trusted version, and the command needs one
    // (native/sql/30_checkout.sql:14-19, prototype/checks/checkout.blood:32-37).
    await refused(complete(cart, {key: null, version: null, representation: false}), 400, " without a key")
    await refused(complete(cart, {version: 0, representation: false}), 400, " at revision zero")
    // Any version that is not the quoted one is refused before the order is written
    // (native/sql/30_checkout.sql:90-93, prototype/checks/checkout.blood:38).
    await refused(complete(cart, {version: cart.version + 1, representation: false}), 412, " at a moved revision")
    // Another subject cannot complete this cart, and is not told it exists (checkout.blood:26-28).
    await refused(complete(cart, {headers: buyer, representation: false}), 404, " for another shopper")

    // Every refusal left nothing behind: no order, and the session is still the pending one.
    await refused(api.get(`/admin/orders/${cart.id}`, adminHeaders), 404, " after refused checkouts")
    assert.equal((await readPayment(paymentSession.id)).status, "pending")
  })

  it("replays one keyed completion instead of placing a second order", async () => {
    const {cart, paymentSession} = await createPaymentSession(providerId)
    const key = randomUUID()

    const first = await complete(cart, {key, representation: false})
    assert.equal(first.data.decision, "applied")
    assert.equal(first.headers["idempotent-replayed"], undefined)

    // The replayed reply is the stored decision alone (storefront/retries/replay_check.blood:11-15,
    // prototype/checks/checkout.blood:44-66), so the order is not placed a second time.
    const second = await complete(cart, {key, representation: false})
    assert.deepEqual(second.data, {decision: "replayed"})
    assert.equal(second.headers["idempotent-replayed"], "true")

    // A new key cannot drive a second completion of the same cart either: the cart is closed
    // (native/sql/00_core.sql:40-47, ahead of the revision check at 30_checkout.sql:90-93).
    await refused(complete(cart, {representation: false}), 409, " on a completed cart")

    const order = await readOrder(cart.id)
    assert.equal(order.id, cart.id)
    assert.equal(order.payment_collections.length, 1, "the replay must not link a second collection")
    assert.equal(order.payment_collections[0].payment_sessions.length, 1)
    assert.equal(order.payment_collections[0].payment_sessions[0].id, paymentSession.id)
    assert.equal(order.payment_status, "pending")
  })

  it("authorizes the outstanding session and settles the order", async () => {
    const {paymentCollection, paymentSession, orderId} = await placedOrder()
    assert.equal((await readOrder(orderId)).payment_status, "pending")

    // The admin authorize command records the offline capture itself when the session carries no
    // payment yet, so the balance arriving is the confirmation (40_payments.sql:385-391).
    const {data: settled} = await authorize(orderId, {payment_session_id: paymentSession.id})
    assert.deepEqual(Object.keys(settled).sort(), ["is_authorized", "order"])
    assert.equal(settled.is_authorized, true)
    assert.equal(settled.order.id, orderId)
    assert.equal(settled.order.payment, "authorized", "33_orderread.sql:1-12 reads the settled collection")
    assert.equal(settled.order.status, "placed")

    // The order now reports the full capture, with exactly one payment row - the pinned case's count.
    const order = await readOrder(orderId)
    assert.equal(order.payment_status, "captured")
    assert.equal(order.payment_collections[0].payments.length, 1)
    assert.deepEqual(Object.keys(order.payment_collections[0].payments[0]).sort(),
      ["amount", "id", "provider_id"])
    assert.equal(order.payment_collections[0].payments[0].amount, amount)
    assert.equal(order.payment_collections[0].payments[0].id, `pay_${paymentSession.id}`,
      "40_payments.sql:249 keys the payment by the session")

    // Unlike the store-lane capture, the admin command leaves the session pending
    // (40_payments.sql:276-291 updates the collection only, proven at payadmin.blood:173-177).
    const held = await readPayment(paymentSession.id)
    assert.equal(held.status, "pending")
    assert.ok(held.captured_at)
    assert.equal(held.capture.amount, amount)
    assert.equal(held.capture.created_by, "admin")
    assert.deepEqual(held.refunds, [])
    const collection = await readCollection(paymentCollection.id, orderId)
    assert.equal(collection.status, "completed")
    assert.equal(collection.captured_amount, amount)
    assert.deepEqual(collection.reversals, [])
  })

  it("stays unauthorized while the claim covers only part of the order", async () => {
    const {paymentCollection, orderId} = await placedOrder()
    await api.delete(`/admin/payment-collections/${paymentCollection.id}`, adminHeaders)
    const short = Math.floor(amount / 2)
    const {data: {payment_collection: claimed}} = await claim(orderId, short)
    assert.equal(claimed.status, "pending")
    assert.equal(claimed.captured_amount, 0)
    const {data: {payment_collection: opened}} = await openSession(claimed.id, {provider_id: "offline"})
    const session = opened.payment_sessions[0].id
    assert.equal(opened.payment_sessions[0].status, "pending")

    // A poll against a short claim answers false and repeating it changes nothing (40_payments.sql:
    // 385-400). Note what the two verdicts mean natively: is_authorized is the balance test - net
    // captured against the quoted total - while order.payment only asks whether a collection was
    // authorized at all (33_orderread.sql:5-11), so a partially settled order already reads
    // "authorized" while it is still refused as unauthorized. The market fixture's awaiting state has
    // no member here (34_admin_orderread.sql:214-220); the capture shows up as partially_captured.
    const premature = (await authorize(orderId, {payment_session_id: session})).data
    assert.equal(premature.is_authorized, false)
    assert.equal(premature.order.id, orderId)
    assert.equal(premature.order.payment, "authorized")
    const echoed = (await authorize(orderId, {payment_session_id: session})).data
    assert.equal(echoed.is_authorized, false)
    assert.deepEqual(echoed.order, premature.order, "a repeat poll must not record a second capture")
    assert.equal((await readOrder(orderId)).payment_status, "partially_captured")
    assert.deepEqual((await readPayment(session)).refunds, [])

    // mark-as-paid on the already-captured collection returns the stored document (40_payments.sql:321),
    // so a short settlement cannot be repeated into covering the order.
    const kept = await markPaid(claimed.id, {order_id: orderId})
    assert.equal(kept.data.payment_collection.payments.length, 1)
    assert.equal(kept.data.payment_collection.captured_amount, short)

    // And the missing balance cannot arrive as a second claim: one manual collection per order version
    // is enough coverage, so the request is refused instead of stacked (40_payments.sql:157-164).
    await refused(claim(orderId, amount - short), 409, " for the remainder")
    assert.equal((await authorize(orderId, {payment_session_id: session})).data.is_authorized, false)
  })

  it("refuses a poll it does not take, and the pending-auth handle the pinned cases need", async () => {
    const {paymentCollection, paymentSession, orderId} = await placedOrder()

    // The command takes exactly one key and one handle shape (40_payments.sql:367-371), the order must
    // belong to the caller's tenant (:372-378), and it is admin-only (payadmin.blood:90-93).
    await refused(authorize(orderId, {}), 400, " bare body")
    await refused(authorize(orderId, {payment_session_id: paymentCollection.id}), 400, " a collection handle")
    await refused(authorize(orderId, {payment_session_id: paymentSession.id, fields: "+payment_status"}), 400,
      " an extra key")
    await refused(authorize(orderId, {payment_session_id: ghostSession}), 404, " a stray session")
    await refused(authorize("cart_x", {payment_session_id: paymentSession.id}), 404, " a malformed order")
    await refused(authorize(paymentSession.id, {payment_session_id: paymentSession.id}), 404,
      " a session as the order")
    await refused(authorize(orderId, {payment_session_id: paymentSession.id}, storeHeaders), 403,
      " as a shopper")
    await refused(authorize(orderId, {payment_session_id: paymentSession.id}, buyer), 403, " as another shopper")
    await refused(authorize(orderId, {payment_session_id: paymentSession.id}, foreign), 404, " from another tenant")

    // What the pinned suite needs and this build does not offer: the pending-auth provider has no
    // entrance on either lane. The store whitelist refuses the handle outright
    // (23_sessions.sql:116-131) and the admin settlement command bans it by name
    // (40_payments.sql:308-310), so a session can never be parked in pending_authorization here.
    await refused(api.post(fixture.sessionsPath(paymentCollection.id),
      {provider_id: pendingAuthProviderId}, storeHeaders), 400, " on the store lane")
    await refused(markPaid(paymentCollection.id,
      {order_id: orderId, provider_id: pendingAuthProviderId}), 400, " on the admin lane")
    await refused(markPaid(paymentCollection.id, {order_id: orderId, provider_id: "pp_system_default_2"}), 409,
      " an unknown handle")
    await refused(openSession(paymentCollection.id, {provider_id: "stripe"}), 400, " an unlisted provider")
    await refused(api.post("/admin/payment-collections", {order_id: orderId, amount: 0}, adminHeaders), 400,
      " a zero claim")

    // None of the refusals settled anything.
    assert.equal((await readPayment(paymentSession.id)).status, "pending")
    assert.equal((await readOrder(orderId)).payment_status, "pending")
  })
})
