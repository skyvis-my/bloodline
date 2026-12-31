// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   promotions.spec.ts lines 379-399
//   promotions.spec.ts lines 3796-3817
//   promotions.spec.ts lines 3837-3860
//   promotions.spec.ts lines 3880-3927
//   promotions.spec.ts lines 3981-4018
// Verbatim: examples/commerce/upstream/native/promotion-admin/source-check.mjs and
// examples/commerce/upstream/check.mjs prove this file equals git show 099ee0fc:<spec>
// for every pinned range. Assertions are never edited here; only the values handed to
// cases({...}) come from the host.
import {it} from "node:test"
import {expect} from "expect"
const PromotionType = {STANDARD:"standard", BUYGET:"buyget"}
const PromotionRuleOperator = {GTE:"gte", LTE:"lte", GT:"gt", LT:"lt", EQ:"eq", NE:"ne", IN:"in"}

export function cases({api, adminHeaders, standardPromotionPayload, standardPromotion, promotionRule}) {
        it.each([0, 1.5])(
          "should throw an error if line_item_min_quantity is %s",
          async (minQuantity) => {
            const { response } = await api
              .post(
                `/admin/promotions`,
                {
                  ...standardPromotionPayload,
                  application_method: {
                    ...standardPromotionPayload.application_method,
                    line_item_min_quantity: minQuantity,
                  },
                },
                adminHeaders
              )
              .catch((e) => e)

            expect(response.status).toEqual(400)
            expect(response.data.message).toContain("line_item_min_quantity")
          }
        )
        it("should remove rules from a promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions/${standardPromotion.id}/rules/batch`,
            { delete: [standardPromotion.rules[0].id] },
            adminHeaders
          )
          expect(response.status).toEqual(200)
          expect(response.data.deleted).toEqual({
            ids: [standardPromotion.rules[0].id],
            object: "promotion-rule",
            deleted: true,
          })

          const promotion = (
            await api.get(
              `/admin/promotions/${standardPromotion.id}?fields=*rules`,
              adminHeaders
            )
          ).data.promotion

          expect(promotion.rules!.length).toEqual(0)
        })
        it("should remove target rules from a promotion successfully", async () => {
          const ruleId = standardPromotion.application_method.target_rules[0].id
          const response = await api.post(
            `/admin/promotions/${standardPromotion.id}/target-rules/batch`,
            { delete: [ruleId] },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.deleted).toEqual({
            ids: [ruleId],
            object: "promotion-rule",
            deleted: true,
          })

          const promotion = (
            await api.get(
              `/admin/promotions/${standardPromotion.id}?fields=*application_method.target_rules`,
              adminHeaders
            )
          ).data.promotion

          expect(promotion.application_method!.target_rules!.length).toEqual(0)
        })
        it("should remove buy rules from a promotion successfully", async () => {
          const buyGetPromotion = (
            await api.post(
              `/admin/promotions`,
              {
                code: "TEST_BUYGET",
                type: PromotionType.BUYGET,
                application_method: {
                  type: "fixed",
                  currency_code: "usd",
                  target_type: "items",
                  allocation: "each",
                  max_quantity: 1,
                  value: 100,
                  apply_to_quantity: 1,
                  buy_rules_min_quantity: 1,
                  buy_rules: [promotionRule],
                  target_rules: [promotionRule],
                },
                rules: [promotionRule],
              },
              adminHeaders
            )
          ).data.promotion

          const ruleId = buyGetPromotion!.application_method!.buy_rules![0].id
          const response = await api.post(
            `/admin/promotions/${buyGetPromotion.id}/buy-rules/batch`,
            { delete: [ruleId] },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.deleted).toEqual({
            ids: [ruleId],
            object: "promotion-rule",
            deleted: true,
          })

          const promotion = (
            await api.get(
              `/admin/promotions/${buyGetPromotion.id}?fields=*application_method.buy_rules`,
              adminHeaders
            )
          ).data.promotion

          expect(promotion.application_method!.buy_rules!.length).toEqual(0)
        })
        it("should add rules to a promotion successfully", async () => {
          const response = await api.post(
            `/admin/promotions/${standardPromotion.id}/rules/batch`,
            {
              update: [
                {
                  id: standardPromotion.rules[0].id,
                  operator: "eq",
                  attribute: "new_attr",
                  values: ["new value"],
                },
              ],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)

          const promotion = (
            await api.get(
              `/admin/promotions/${standardPromotion.id}?fields=*rules`,
              adminHeaders
            )
          ).data.promotion

          expect(promotion).toEqual(
            expect.objectContaining({
              id: standardPromotion.id,
              rules: expect.arrayContaining([
                expect.objectContaining({
                  operator: "eq",
                  attribute: "new_attr",
                  values: [expect.objectContaining({ value: "new value" })],
                }),
              ]),
            })
          )
        })
}
