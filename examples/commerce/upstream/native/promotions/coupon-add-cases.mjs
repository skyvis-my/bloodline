// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 8401-8464
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 6934-6950
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 5745-5793
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 8604-8629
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
  adminHeaders,
  storeHeaders,
  shippingAddressData,
  region,
  product,
  cart,
  promotion,
  salesChannel,
  appContainer,
  updateCartPromotionsWorkflow}) {
        it("should add promotions and refresh payment collection", async () => {
          cart = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: shippingAddressData,
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
              },
              storeHeaders
            )
          ).data.cart

          const paymentCollection = (
            await api.post(
              `/store/payment-collections`,
              { cart_id: cart.id },
              storeHeaders
            )
          ).data.payment_collection

          await api.post(
            `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
            { provider_id: "pp_system_default" },
            storeHeaders
          )

          cart = (await api.get(`/store/carts/${cart.id}`, storeHeaders)).data
            .cart
          expect(cart.total).toEqual(1500)
          expect(cart.payment_collection.amount).toEqual(1500)

          const cartAfterPromotion = (
            await api.post(
              `/store/carts/${cart.id}/promotions`,
              { promo_codes: [promotion.code] },
              storeHeaders
            )
          ).data.cart

          expect(cartAfterPromotion).toEqual(
            expect.objectContaining({
              id: cart.id,
              total: 1395,
              discount_total: 105,
              payment_collection: expect.objectContaining({
                amount: 1395,
              }),
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: expect.arrayContaining([
                    expect.objectContaining({
                      code: "PROMOTION_APPLIED",
                      promotion_id: promotion.id,
                      amount: 100,
                    }),
                  ]),
                }),
              ]),
            })
          )
        })
          it("should throw an error when adding a promotion that does not exist", async () => {
            const invalidPromoCode = "SOME_INVALID_PROMO_CODE"

            const { response } = await api
              .post(
                `/store/carts/${cart.id}/promotions`,
                { promo_codes: [invalidPromoCode] },
                storeHeaders
              )
              .catch((e) => e)

            expect(response.status).toEqual(400)
            expect(response.data.type).toEqual("invalid_data")
            expect(response.data.message).toEqual(
              `The promotion code ${invalidPromoCode} is invalid`
            )
          })
        it("should not add a promotion that belongs to a different currency than the cart", async () => {
          const newPromotion = (
            await api.post(
              `/admin/promotions`,
              {
                code: "PROMOTION_TEST",
                type: PromotionType.STANDARD,
                status: PromotionStatus.ACTIVE,
                application_method: {
                  type: "fixed",
                  target_type: "items",
                  allocation: "across",
                  // Set for EUR currency, different from USD Currency of the cart
                  currency_code: "eur",
                  value: 1000,
                  apply_to_quantity: 1,
                },
              },
              adminHeaders
            )
          ).data.promotion

          await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
            },
            storeHeaders
          )

          const updated = await api.post(
            `/store/carts/${cart.id}`,
            { promo_codes: [newPromotion.code] },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              items: [
                expect.objectContaining({
                  adjustments: [],
                }),
              ],
            })
          )
        })
        it("should return an empty skipped_promo_codes array when all promotions are applied successfully", async () => {
          cart = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
              },
              storeHeaders
            )
          ).data.cart

          const { result } = await updateCartPromotionsWorkflow(
            appContainer
          ).run({
            input: {
              cart_id: cart.id,
              promo_codes: [promotion.code],
              action: PromotionActions.ADD,
            },
          })

          expect(result.skipped_promo_codes).toEqual([])
        })
}
