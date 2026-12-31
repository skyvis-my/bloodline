import {it} from "node:test"
import {expect} from "expect"
import {randomUUID} from "node:crypto"
import {directories} from "../../currency/currency-fixture.mjs"
import {checkoutOrder} from "./orders-seed.mjs"

// Market-only port of the claim read surface of the upstream claims suite, pinned to
// Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9).
//
// Ported from integration-tests/http/__tests__/claims/claims.spec.ts, the three bodies under
// describe("GET /admin/claims/:id"):
//   1817-1829  should get an existing claim for given id (id round-trip and the missing-id read)
//   1831-1852  should get an existing claim for given id (the claim document key set)
//   1854-1898  should get claim with claim items (claim items plus the order line-item history)
//
// Those three are the only bodies in the spec that reach Admin without re-deriving state that
// claims.spec.ts builds in JavaScript-free module calls, so each is a read-only script once the
// fixture below has staged the claim.
//
// Skipped, with the blocker for each; every range is that body's own lines at the pinned commit.
// - claims.spec.ts 435-476    should verify order summary at each level -- the short form of the
//   body parity/rma-flows already pins from order/admin/rma-flows.spec.ts 178-662, and its summary
//   of paid_total 61 and transaction_total 61 reads the transactions: [{amount: 61}] that
//   orderModule.createOrders writes in beforeAll (195-200). No Admin route attaches a carried
//   transaction to a cart order, so those figures are unreachable.
// - claims.spec.ts 742-770    should complete flow with fulfilled items successfully -- expects one
//   payment collection of amount 113.21, which is the 61-unit module order plus the New York tax
//   lines setupTaxStructure files through Modules.TAX (beforeAll 147-201 and 426). A cart-checked
//   order reports the total Market quoted, and no HTTP surface writes a custom line item at an
//   arbitrary unit_price, so no seed reaches 113.21.
// - claims.spec.ts 772-819    should go through cancel flow successfully -- opens with
//   ?fields=return_id, and ClaimsGet is registered .Empty (operations.blood:1119-1120), so the
//   projection selects nothing, claim.return_id is absent and the following
//   GET /admin/returns/undefined cannot resolve. GET /admin/reservations does exist
//   (operations.blood:469), but the reservation rows it counts come from the remoteLink and
//   inventory seeding at 293-349.
// - claims.spec.ts 821-885    should create a payment collection successfully & mark as paid -- the
//   route half is there (POST /admin/payment-collections/{id}/mark-as-paid at operations.blood:279),
//   yet the body compares both payment documents against amount 113.21 on the module-minted order's
//   single collection and expects the delete to answer the bare {id, object, deleted} envelope.
// - claims.spec.ts 987-1092   should complete flow with fulfilled items successfully (outbound
//   only) -- reads claim.additional_items, claim.claim_items and claim.canceled_at off the claim
//   document, none of which claims_summary emits (deviation 2), and stage those items through the
//   create body Market rejects (deviation 1).
// - claims.spec.ts 1094-1136  should remove outbound shipping method when outbound items are
//   completely removed -- takes its action id out of GET /admin/orders/:id/preview of the claim the
//   891 beforeEach files with the rejected create body, then asks for an empty outbound set.
// - claims.spec.ts 1192-1235  test inbound only -- GET /admin/claims?fields=*claim_items,
//   *additional_items on a route registered .Empty (operations.blood:1117-1118), reads the three
//   keys claims_summary does not emit, and closes on an order summary of -9.7 / 76.3 / 61.
// - claims.spec.ts 1237-1278  should remove inbound shipping method when inbound items are
//   completely removed -- the same preview-and-action-id shape as 1094, on the claim the
//   1142 beforeEach files with the rejected create body.
// - claims.spec.ts 1430-1593 and 1595-1730  the two carry_over_promotions bodies -- their
//   beforeEach (1290-1428) resolves Modules.PROMOTION, Modules.ORDER and
//   ContainerRegistrationKeys.LINK, creates the promotion and the order with module calls and links
//   them with remoteLink.create, and the bodies themselves carry appliedPromotion.code! and
//   @ts-ignore casts. Neither the module seeding nor the TypeScript survives a byte-exact JS copy.
//
// The 1734-1815 beforeEach that the three ported bodies sit under is HTTP all the way down, so
// seedClaimFixture below replays it: file the claim, stage an inbound item and an inbound shipping
// method, stage the claim item, then request.
//
// Nothing from the secondary target claims/claims-translations.spec.ts is ported. Its beforeAll
// (40-489) resolves Modules.TRANSLATION, Modules.TAX, Modules.STORE and the REMOTE_LINK
// registration, upserts the French and German shipping, tax and product translations the bodies
// compare against and seeds the order through createOrderSeeder, and each of its eleven bodies
// then opens with its own POST /admin/claims carrying the upstream type/description pair that
// deviation 1 records. Even past the create, guides/parity/p11_aftersales/02-native-audit.md:236
// states Market does no locale-based translation of shipping method names or tax line descriptions
// in the claim context, so "Expédition de retour" and "Taux par défaut CA" are gaps, not routes.
//
// Deviations Market needs for the fixture and what the ported bodies then measure:
// 1. POST /admin/claims does not take upstream's body. api_claims_create
//    (native/admin/orders/20_claims.sql:68-110) accepts exactly {order_id, kind, amount, note},
//    rejects any other key with 400, wants kind in (refund, fulfillment) rather than the upstream
//    type refund/replace, and refuses an order id that is not a cart_ row. The fixture therefore
//    files the replace claim as {kind: "fulfillment", amount: 0, note: "Base claim"}; a ported
//    body that posted the upstream shape itself would not get past its first request, which is
//    why every such body is above in the skip list.
// 2. The claim read document is the Market serializer, not the ORM model. claims_summary
//    (20_claims.sql:1-18) answers id, order_id, kind, amount, currency, note, created_at, version
//    and status, and api_claims_get adds actions. So the 1831 body's updated_at, canceled_at,
//    type, return_id, display_id, order_version, refund_amount, additional_items and claim_items
//    are the gap this slice records, and 1817's 404 body is the generic refusal ("Resource not
//    found", admin/server.blood:268-277 and 486-513) rather than the upstream wording, because
//    CLAIMS_GET has no entry in the named-missing table.
// 3. Neither claim read takes a query. ClaimsGet and ClaimsList are registered .Empty, so the
//    ?fields=id,*claim_items projection in the 1854 body selects nothing and that body's
//    additional_items-undefined expectation is decided by the default document instead. Its
//    second half asks /admin/orders/:id/line-items (operations.blood:893) for version 3,
//    "Custom Item 2" and unit_price 25 with a from-1-to-3 history, which is the module-minted
//    order's fingerprint; the delivered HTTP order reaches a different version and price.
// 4. Claim mutations are guarded. Every POST under /admin/claims/:id needs an Idempotency-Key and
//    an If-Match carrying the claim version, which is compared at 20_claims.sql:161 for the three
//    moves and at 21_claim_actions.sql:88 for the staging legs, and each accepted action raises it
//    (21_claim_actions.sql:272), so the fixture replays the read document's version into the next
//    call. A request or cancel body other than exactly {} is refused with 400 (20_claims.sql:148).
// 5. A claim action's item id is a product key on Market. claim_action_items
//    (21_claim_actions.sql:1-14) resolves the entry through product.metadata->>'external_id',
//    where upstream passes the order line-item id, so the fixture names the seeded product.
// 6. The inbound leg needs a priced option. Market's shipping options carry only a flat amount
//    per country and currency (see parity/rma-flows/run.test.mjs), so the fixture files
//    {id, name, country, currency, amount} instead of the upstream provider, service zone,
//    option type and is_return rule set, and its return reason value is
//    return_reason_test because 10_reasons.sql:33-36 restricts value to [a-z0-9_]{1,64}, where
//    upstream's return-reason-test carries hyphens.
// 7. Seed failure is contained: a rejected fixture leaves the three holders empty so the bodies
//    report their own misses, and a top-level rejection here would otherwise break the import of
//    orders.test.mjs for every slice.
const [{api, adminHeaders, storeHeaders}] = directories()

// ClaimReason.PRODUCTION_FAILURE as @medusajs/utils names it at the pinned commit.
const ClaimReason = {PRODUCTION_FAILURE: "production_failure"}

const order = {}
const item = {}
const baseClaim = {}

async function seedClaimFixture() {
  const seeded = await checkoutOrder({api, adminHeaders, storeHeaders})
  Object.assign(order, seeded.order)
  Object.assign(item, seeded.order.items[0])

  const {return_reason: returnReason} = (await api.post("/admin/return-reasons",
    {value: "return_reason_test", label: "Test return reason", description: ""},
    adminHeaders)).data
  const {shipping_option: returnShippingOption} = (await api.post("/admin/shipping-options",
    {id: "claims-return", name: "Return shipping", country: "us", currency: "usd", amount: 15},
    adminHeaders)).data

  Object.assign(baseClaim, (await api.post("/admin/claims",
    {order_id: order.id, kind: "fulfillment", amount: 0, note: "Base claim"},
    adminHeaders)).data.claim)

  let version = baseClaim.version
  // Each staged action raises the claim version the next one has to quote.
  const stage = async (suffix, body) => {
    const head = {...adminHeaders.headers, "Idempotency-Key": randomUUID(),
      "If-Match": '"' + version + '"'}
    const {claim} = (await api.post(`/admin/claims/${baseClaim.id}/${suffix}`, body, head)).data
    version = claim.version
    return claim
  }
  await stage("inbound/items", {items: [{id: seeded.product.id, reason_id: returnReason.id,
    quantity: 1}]}).catch(() => {})
  await stage("inbound/shipping-method",
    {shipping_option_id: returnShippingOption.id}).catch(() => {})
  await stage("claim-items", {items: [{id: seeded.product.id,
    reason: ClaimReason.PRODUCTION_FAILURE, quantity: 1}]}).catch(() => {})
  await stage("request", {}).catch(() => {})
}

await seedClaimFixture().catch(() => {})

export function cases({api, name, adminHeaders, storeHeaders, ctx}) {
      it("should get an existing claim for given id", async () => {
        let res = await api.get(`/admin/claims/${baseClaim.id}`, adminHeaders)
        expect(res.status).toEqual(200)
        expect(res.data.claim.id).toEqual(baseClaim.id)

        let errorRes = await api
          .get(`/admin/claims/invalid-claim-id`, adminHeaders)
          .catch((e) => e)
        expect(errorRes.response.status).toEqual(404)
        expect(errorRes.response.data.message).toEqual(
          "Claim with id: invalid-claim-id was not found"
        )
      })
      it("should get an existing claim for given id", async () => {
        let res = await api.get(`/admin/claims/${baseClaim.id}`, adminHeaders)
        const keysInResponse = Object.keys(res.data.claim)

        expect(res.status).toEqual(200)
        expect(keysInResponse).toEqual(
          expect.arrayContaining([
            "id",
            "created_at",
            "updated_at",
            "canceled_at",
            "type",
            "order_id",
            "return_id",
            "display_id",
            "order_version",
            "refund_amount",
            "additional_items",
            "claim_items",
          ])
        )
      })
      it("should get claim with claim items", async () => {
        let res = await api.get(
          `/admin/claims/${baseClaim.id}?fields=id,*claim_items`,
          adminHeaders
        )
        expect(res.status).toEqual(200)
        expect(res.data.claim.id).toEqual(baseClaim.id)
        expect(res.data.claim.claim_items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              item_id: item.id,
              reason: ClaimReason.PRODUCTION_FAILURE,
            }),
          ])
        )
        // additional items is one of the props that should be undefined
        expect(res.data.claim.additional_items).toBeUndefined()

        const resLineItems = await api.get(
          `/admin/orders/${order.id}/line-items`,
          adminHeaders
        )

        expect(resLineItems.data).toEqual(
          expect.objectContaining({
            order_items: [
              expect.objectContaining({
                order_id: order.id,
                item_id: item.id,
                version: 3,
                item: expect.objectContaining({
                  title: "Custom Item 2",
                  unit_price: 25,
                }),
                history: {
                  version: {
                    from: 1,
                    to: 3,
                  },
                },
              }),
            ],
          })
        )
      })
}
