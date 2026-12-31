import {it} from "node:test"
import {expect} from "expect"
import {directories} from "../../currency/currency-fixture.mjs"

// Market-only port of the refund side of the upstream Admin orders suites, pinned to
// Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9).
//
// Ported from integration-tests/http/__tests__/refund-reason/refund-reason.spec.ts:
//   141-153  should fetch a refund reason
//
// Skipped in refund-reason.spec.ts, with the Market behaviour that blocks each one. The spec
// holds seven bodies, so the six below plus the one ported above are the whole file:
//   41-74    list refund reasons and query count -- Market's GET /admin/refund-reasons
//            (operations.blood:531, .Empty so no query is read) answers with a bare
//            `refund_reasons` array and no `count` (10_reasons.sql:93-99 builds one key), seeds
//            no default reasons anywhere in examples/commerce, and names the upstream `code`
//            field `id` (10_reasons.sql:84-91), so `count` reads undefined against 5 and the
//            three code-bearing default expectations cannot hold.
//   76-91    list refund-reasons with specific query -- the same route takes no `q` and returns
//            no `count`, so filtering to one row cannot be shown over HTTP.
//   95-114   create a refund reason -- Market requires `{id, label, description}` and rejects
//            any body carrying a `code` key with 400 (validate_reason_wording, 10_reasons.sql:1-14
//            against the allowed extra `id` at :119; regex on the code at :120-124), where
//            upstream sends `{label, code, description}` and reads `code` back.
//   118-137  update refund reason -- POST /admin/refund-reasons/{id} validates with no extra
//            keys at all (10_reasons.sql:144), so the same `code`-carrying body is a 400, and
//            the response carries `id` rather than `code`, so both assertions miss.
//   157-177  remove refund reasons -- Market answers the delete with
//            `{refund_reason: {id, deleted: true}}` (10_reasons.sql:154-163, envelope at :161),
//            not the `{id, object: "refund_reason", deleted: true}` top-level envelope upstream
//            compares with toEqual. The follow-up read is also unpinnable: no REFUND id appears
//            in examples/commerce/admin/server.blood, so its 404 carries no upstream wording, and
//            the message interpolates `refundReason1.id.id` (:174), which is undefined.
//   181-196  updateRefundReasonsWorkflow -- resolves Modules.PAYMENT from the container and
//            spies on listRefundReasons with jest, which no route reproduces.
//
// Skipped in integration-tests/http/__tests__/order/admin/order.spec.ts:
//   1468-1573  credit lines for partially failed refunds -- container.resolve(Modules.PAYMENT) at
//              :1469 to mint and capture the second payment, and fails the refund with
//              jest.spyOn(paymentModule, "refundPayment").mockImplementation over a callback
//              typed `(data: any, sharedContext?: any)` at :1518; the annotations cannot survive
//              a byte-exact JS copy and jest has no node:test equivalent.
//   1575-1680  soft-deleted failed refund -- same container resolve (:1576), plus
//              `(paymentModule as any).paymentProviderService_` (:1606) as a jest spy target and
//              `async (...args: any[])` (:1612), and reads listRefunds with `withDeleted` and
//              retrievePaymentCollection off the module.
//   1682-1732  retry failed refund with the same idempotency key -- container resolve (:1683),
//              the `as any` provider cast (:1692), jest mockRejectedValueOnce and assertions on
//              providerRefundSpy.mock.calls (:1726-1729), and listRefunds `withDeleted`.
//   4378-4593  POST /orders/:id/credit-lines -- Market has the route (operations.blood:313), the
//              transfer (:363), the accept (:1037) and /auth/customer/emailpass/register, but the
//              body reads the transfer token through container.resolve(Modules.ORDER)
//              .listOrderChangeActions (:4552-4557), which no route exposes, and types the read
//              `transferAction.details!.token` (:4561), a non-null assertion that is TypeScript
//              only.
//
// The wave brief quoted these windows two lines long at the tail (76-93, 95-116, 118-139,
// 157-179, 1682-1733, 4378-4594); those extra lines close the enclosing describe, so the checker
// rejects them as block ends and the recorded ranges above stop at the body's own `})`.
//
// Whether Market has an equivalent for the provider fault upstream mocks: it does not. The
// stand-in in ../../payments/payment-module.mjs answers refundPayment, capturePayment and
// authorizePaymentSession for Market, but capturePayment drops the requested amount (it
// destructures `{payment_id:id}` only), there is no listRefunds with `withDeleted` or
// retrievePaymentCollection, and nothing makes the pp_system_default provider reject one chosen
// refund while accepting another. POST /admin/payments/{id}/refund (operations.blood:951) replays
// on idempotency key, so the retry body's observable half could be rebuilt, but its assertions
// sit on jest spy call counts, so the window stays unpinned. /admin/refunds list, get and create
// (operations.blood:1135-1139) exist too, yet none of the assigned bodies reads them, so they buy
// nothing here.
//
// Deviations Market needs for the ported body:
//   - Upstream seeds refundReason1 in beforeAll; there is no runner hook between the pinned
//     bodies, so the same two POST /admin/refund-reasons calls run at import time here, over
//     directories()[0], and a replayed fixture that answers 409 keeps the seeded id.
//   - The seed body carries the reason code as `id` because Market has no `code` field; the
//     ported assertion reads `refundReason1.id`, which is the code on both servers.
//   - No order seeding is needed, so ctx.createOrderSeeder stays unused and no Idempotency-Key,
//     If-Match or quote step is injected.
const [{api: seedApi, adminHeaders: seedAdminHeaders}] = directories()

async function seedRefundReason(reason) {
  // Market answers 409 when the code is already filed, which is the same row the fixture wants.
  const saved = await seedApi
    .post("/admin/refund-reasons", reason, seedAdminHeaders)
    .then((response) => response.data.refund_reason)
    .catch(() => reason)
  return {id: saved.id ?? reason.id, label: saved.label ?? reason.label}
}

const refundReason1 = await seedRefundReason({
  id: "too_big",
  label: "reason 1 - too big",
  description: "",
})
const refundReason2 = await seedRefundReason({
  id: "too_small",
  label: "reason 2 - too small",
  description: "",
})

export function cases({api, name, adminHeaders, storeHeaders, ctx}) {
      it("should fetch a refund reason", async () => {
        const response = await api.get(
          `/admin/refund-reasons/${refundReason1.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.refund_reason).toEqual(
          expect.objectContaining({
            id: refundReason1.id,
          })
        )
      })
}
