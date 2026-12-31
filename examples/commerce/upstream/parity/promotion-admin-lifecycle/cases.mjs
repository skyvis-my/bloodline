// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   promotions.spec.ts lines 3316-3332
//   promotions.spec.ts lines 3336-3349
//   promotions.spec.ts lines 3351-3373
//   promotions.spec.ts lines 3375-3399
//   promotions.spec.ts lines 3401-3445
// Verbatim: examples/commerce/upstream/native/promotion-admin/source-check.mjs and
// examples/commerce/upstream/check.mjs prove this file equals git show 099ee0fc:<spec>
// for every pinned range. Assertions are never edited here; only the values handed to
// cases({...}) come from the host.
import {it} from "node:test"
import {expect} from "expect"
const PromotionType = {STANDARD:"standard", BUYGET:"buyget"}
const PromotionStatus = {DRAFT:"draft", ACTIVE:"active", INACTIVE:"inactive"}

export function cases({api, adminHeaders, promotion, promotionRule}) {
        it("should delete promotion successfully", async () => {
          const deleteRes = await api.delete(
            `/admin/promotions/${promotion.id}`,
            adminHeaders
          )

          expect(deleteRes.status).toEqual(200)

          const { response } = await api
            .get(`/admin/promotions/${promotion.id}`, adminHeaders)
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            `Promotion with id or code: ${promotion.id} was not found`
          )
        })
        it("should throw an error if id does not exist", async () => {
          const { response } = await api
            .post(
              `/admin/promotions/does-not-exist`,
              { type: PromotionType.STANDARD },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(404)
          expect(response.data.message).toEqual(
            `Promotion id not found: does-not-exist`
          )
        })
        it("should update a promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions/${promotion.id}`,
            {
              code: "TEST_TWO",
              application_method: { value: 200 },
              is_tax_inclusive: true,
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              code: "TEST_TWO",
              application_method: expect.objectContaining({
                value: 200,
              }),
              is_tax_inclusive: true,
            })
          )
        })
        it("should update a buyget promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions/${promotion.id}`,
            {
              code: "TEST_TWO",
              application_method: {
                value: 200,
                buy_rules_min_quantity: 6,
              },
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: promotion.id,
              code: "TEST_TWO",
              application_method: expect.objectContaining({
                value: 200,
                buy_rules_min_quantity: 6,
              }),
            })
          )
        })
        it("should update a buyget promotion when type is passed in the payload", async () => {
          const buygetPromotion = (
            await api.post(
              `/admin/promotions`,
              {
                code: "BUYGET_UPDATE",
                type: PromotionType.BUYGET,
                status: PromotionStatus.ACTIVE,
                application_method: {
                  target_type: "items",
                  type: "fixed",
                  allocation: "each",
                  value: 100,
                  max_quantity: 100,
                  apply_to_quantity: 1,
                  buy_rules_min_quantity: 1,
                  currency_code: "usd",
                  target_rules: [promotionRule],
                  buy_rules: [promotionRule],
                },
              },
              adminHeaders
            )
          ).data.promotion

          // Buy rules already exist on the persisted promotion, so a partial
          // update that echoes back the type should not require them again.
          const response = await api.post(
            `/admin/promotions/${buygetPromotion.id}`,
            {
              type: PromotionType.BUYGET,
              status: PromotionStatus.INACTIVE,
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              id: buygetPromotion.id,
              type: "buyget",
              status: "inactive",
            })
          )
        })
}
