// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/cart/store/concurrent-promotions.spec.ts lines 43-104
// Verbatim: node examples/commerce/upstream/native/promotions/source-check.mjs proves this file
// equals git show 099ee0fc:<path> for every pinned range. Assertions are never edited here;
// only the values handed to cases({...}) come from the native host.
import {it} from "node:test"
import {expect} from "expect"
const PromotionType = {STANDARD:"standard", BUYGET:"buyget"}
const PromotionStatus = {DRAFT:"draft", ACTIVE:"active", INACTIVE:"inactive"}
const PromotionActions = {ADD:"add", REMOVE:"remove", REPLACE:"replace"}
const PromotionRuleOperator = {GTE:"gte", LTE:"lte", GT:"gt", LT:"lt", EQ:"eq", NE:"ne", IN:"in"}
const ProductStatus = {DRAFT:"draft", PUBLISHED:"published"}
const CampaignBudgetType = {SPEND:"spend", USAGE:"usage", USE_BY_ATTRIBUTE:"use_by_attribute", SPEND_BY_ATTRIBUTE:"spend_by_attribute"}

export function cases({api,
  storeHeaders,
  promotionModuleService,
  cartModuleService}) {
        it("should not create duplicate adjustments when the same promo code is sent concurrently", async () => {
          const promotion = await promotionModuleService.createPromotions({
            code: "CONCURRENT_TEST",
            type: PromotionType.STANDARD,
            status: PromotionStatus.ACTIVE,
            application_method: {
              type: "fixed",
              target_type: "items",
              allocation: "each",
              value: 500,
              apply_to_quantity: 1,
              currency_code: "usd",
              max_quantity: 1,
            },
          })

          const cart = await cartModuleService.createCarts({
            currency_code: "usd",
            items: [
              {
                id: "item-concurrent",
                unit_price: 2000,
                quantity: 1,
                title: "Test item",
                product_id: "prod_test",
              } as any,
            ],
          })

          const results = await Promise.all(
            Array.from({ length: 3 }, () =>
              api
                .post(
                  `/store/carts/${cart.id}/promotions`,
                  { promo_codes: [promotion.code] },
                  storeHeaders
                )
                .catch((e) => e)
            )
          )

          const successes = results.filter((r) => r.status === 200)
          expect(successes.length).toBeGreaterThanOrEqual(1)

          const finalCart = (
            await api.get(
              `/store/carts/${cart.id}?fields=*items,*items.adjustments`,
              storeHeaders
            )
          ).data.cart

          const item = finalCart.items.find(
            (i: any) => i.id === "item-concurrent"
          )

          const promoAdjustments = item.adjustments.filter(
            (a: any) => a.code === promotion.code
          )

          expect(promoAdjustments).toHaveLength(1)
          expect(promoAdjustments[0].amount).toBe(500)
        })
}
