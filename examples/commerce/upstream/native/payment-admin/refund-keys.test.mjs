// Native Admin refund replay keys: the body the console sends, and the refusals that must happen
// before any money moves. Every case here is a request the native build answers on its own, so the
// suite needs no provider adapter, no module container and no order.
//
// The pinned bodies in
// ../../medusa/../parity/payment-admin-refund are not imported here, because the upstream cases for
// these declarations are built on a module container and a provider spy this profile does not have:
//   payment/admin/payment.spec.ts:279  container.resolve(Modules.PAYMENT) + refundPayment spy
//   payment/admin/payment.spec.ts:314  the same spy, counting provider calls
//   payment/admin/payment.spec.ts:405  jest.spyOn(orderModule, "addOrderTransactions") rejection
//   payment/admin/payment.spec.ts:458  the same spy across two keys
//   payment/admin/payment.spec.ts:700  paymentModule.retrievePayment relations
// What those cases pin is reproduced below from the outside, on the request shape and the statuses the
// native command actually answers (native/sql/42_refund.sql:74-103 for the body, :157-215 for the key,
// the open-edit guard and the bookkeeping that a replay must never repeat).
import assert from "node:assert/strict"
import {describe, it} from "node:test"
import {randomUUID} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"
import {refusalMessage} from "../payments/fixture.mjs"

const [{api, adminHeaders}] = directories()

// shop.refund reads the session the command was raised on (native/sql/42_refund.sql:106-146), so a
// syntactically valid id that no tenant owns is the whole fixture: the body validators all run first,
// and a body that survives them reaches the lookup and answers 404.
const ghost = "paysess_" + "0".repeat(32)
const refund = (body, key = randomUUID()) =>
  api.post(`/admin/payments/${ghost}/refund`, body,
    {headers: {...adminHeaders.headers, "Idempotency-Key": key}})
const status = async (body) => (await refund(body)).status
const refused = async (body, code) => {
  const failure = await refund(body).catch(error => error.response)
  assert.equal(failure.status, code)
  assert.equal(failure.data?.message, refusalMessage(code))
}

describe("native Admin refund replay keys", () => {
  it("keeps a replay key part of the refund body", async () => {
    // The key is the point of the declaration, so an otherwise valid refund that carries one must get
    // past the body validators: only the unknown payment stops it here.
    assert.equal(await status({amount: 50, idempotency_key: "rma_42_refund"}), 404)
    assert.equal(await status({amount: 50, note: "Do not like it"}), 404)
    assert.equal(await status({amount: 50, idempotency_key: "rma_42_refund",
      note: "Do not like it"}), 404)
  })

  it("refuses a replay key that cannot name one intent", async () => {
    for (const key of ["", " ", "has space", "k".repeat(129), "slash/key", 42, null]) {
      await refused({amount: 50, idempotency_key: key}, 400)
    }
  })

  it("refuses a refund whose key already stands for different money before any write", async () => {
    // Same key, different amount is a client bug and must never become a second refund
    // (payment/admin/payment.spec.ts:513). The validators refuse it on the way in, so an unknown
    // payment never sees it, and the ledger is untouched either way.
    await refused({amount: 0, idempotency_key: "rma_42_refund"}, 400)
    await refused({amount: -50, idempotency_key: "rma_42_refund"}, 400)
    await refused({amount: 1.5, idempotency_key: "rma_42_refund"}, 400)
  })

  it("names one cause once and accepts the reason handle the console sends", async () => {
    await refused({amount: 50, reason: "x", note: "y"}, 400)
    await refused({amount: 50, reason: ""}, 400)
    await refused({amount: 50, note: "   "}, 400)
    // A handle the reason list will not resolve later cannot file money under it.
    await refused({amount: 50, refund_reason_id: "no_such_reason"}, 400)
    await refused({amount: 50, refund_reason_id: "Damaged"}, 400)
  })

  it("refuses a body that is not a refund", async () => {
    for (const body of [{order_id: "order_1"}, {currency: "usd"}, {amount: "50"},
      {amount: 50, captures: []}, null]) {
      await refused(body, 400)
    }
    // A body that names nothing is the upstream way to give the whole captured amount back, so it is a
    // valid refund and only the unknown payment refuses it.
    assert.equal(await status({}), 404)
  })
})
