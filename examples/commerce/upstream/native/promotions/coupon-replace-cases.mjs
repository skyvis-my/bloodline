// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 5665-5743
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 1586-1741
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
  generateStoreHeaders,
  product,
  cart,
  shippingProfile,
  generatePublishableKey,
  appContainer,
  medusaTshirtProduct}) {
        it("should update a cart with promo codes with a replace action", async () => {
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
                  currency_code: "usd",
                  value: 1000,
                  apply_to_quantity: 1,
                  target_rules: [
                    {
                      attribute: "items.product_id",
                      operator: PromotionRuleOperator.IN,
                      values: [product.id],
                    },
                  ],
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

          // Should remove earlier adjustments from other promocodes
          let updated = await api.post(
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
                  adjustments: [
                    expect.objectContaining({
                      code: newPromotion.code,
                    }),
                  ],
                }),
              ],
            })
          )

          // Should remove all adjustments from other promo codes
          updated = await api.post(
            `/store/carts/${cart.id}`,
            { promo_codes: [] },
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
          it("should add promotion and remove it from cart using update", async () => {
            const publishableKey = await generatePublishableKey(appContainer)
            const storeHeaders = generateStoreHeaders({ publishableKey })

            const salesChannel = (
              await api.post(
                "/admin/sales-channels",
                { name: "Webshop", description: "channel" },
                adminHeaders
              )
            ).data.sales_channel

            const region = (
              await api.post(
                "/admin/regions",
                {
                  payment_providers: ["pp_system_default"],
                  name: "US",
                  currency_code: "usd",
                  countries: ["us"],
                },
                adminHeaders
              )
            ).data.region

            const product = (
              await api.post(
                "/admin/products",
                {
                  ...medusaTshirtProduct,
                  shipping_profile_id: shippingProfile.id,
                },
                adminHeaders
              )
            ).data.product

            const cart = (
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

            const response = await api.post(
              `/admin/promotions`,
              {
                code: "TEST",
                type: PromotionType.STANDARD,
                status: PromotionStatus.ACTIVE,
                is_automatic: false,
                application_method: {
                  target_type: "items",
                  type: "fixed",
                  allocation: "each",
                  currency_code: "usd",
                  value: 100,
                  max_quantity: 100,
                },
                rules: [
                  {
                    attribute: "subtotal",
                    operator: "gte",
                    values: "1",
                  },
                ],
              },
              adminHeaders
            )

            await api.post(
              `/store/carts/${cart.id}`,
              {
                promo_codes: [response.data.promotion.code],
              },
              storeHeaders
            )

            const cartAfterPromotion = (
              await api.get(`/store/carts/${cart.id}`, storeHeaders)
            ).data.cart

            expect(cartAfterPromotion).toEqual(
              expect.objectContaining({
                items: [
                  expect.objectContaining({
                    adjustments: [
                      expect.objectContaining({
                        code: response.data.promotion.code,
                      }),
                    ],
                  }),
                ],
                promotions: [
                  expect.objectContaining({
                    code: response.data.promotion.code,
                  }),
                ],
              })
            )

            const cartWithPromotion2 = (
              await api.post(
                `/store/carts/${cart.id}/line-items`,
                { variant_id: product.variants[0].id, quantity: 40 },
                storeHeaders
              )
            ).data.cart

            expect(cartWithPromotion2).toEqual(
              expect.objectContaining({
                items: [
                  expect.objectContaining({
                    adjustments: [
                      expect.objectContaining({
                        code: response.data.promotion.code,
                      }),
                    ],
                  }),
                ],
                promotions: [
                  expect.objectContaining({
                    code: response.data.promotion.code,
                  }),
                ],
              })
            )

            await api.post(
              `/store/carts/${cart.id}`,
              {
                promo_codes: [],
              },
              storeHeaders
            )

            const cartWithoutPromotion = (
              await api.get(`/store/carts/${cart.id}`, storeHeaders)
            ).data.cart

            expect(cartWithoutPromotion).toEqual(
              expect.objectContaining({
                items: [
                  expect.objectContaining({
                    adjustments: [],
                  }),
                ],
                promotions: [],
              })
            )
          })
}
