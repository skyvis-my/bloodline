// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 1478-1535
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 6952-6996
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 8789-8866
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 904-1048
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
  shippingAddressData,
  region,
  product,
  cart,
  promotion,
  salesChannel,
  shippingProfile,
  generatePublishableKey,
  appContainer,
  medusaTshirtProduct}) {
        it("should remove promotions when promotion is no longer in active state", async () => {
          const responseBeforePromotionUpdate = await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
            },
            storeHeaders
          )

          expect(responseBeforePromotionUpdate.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: expect.arrayContaining([
                    expect.objectContaining({
                      id: expect.any(String),
                      code: "PROMOTION_APPLIED",
                      promotion_id: promotion.id,
                      amount: 100,
                    }),
                  ]),
                }),
              ]),
            })
          )

          await api.post(
            `/admin/promotions/${promotion.id}`,
            { status: PromotionStatus.INACTIVE },
            adminHeaders
          )

          const responseAfterPromotionUpdate = await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
            },
            storeHeaders
          )

          expect(responseAfterPromotionUpdate.status).toEqual(200)
          expect(responseAfterPromotionUpdate.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: [],
                }),
                expect.objectContaining({
                  adjustments: [],
                }),
              ]),
            })
          )
        })
          it("should remove promotion adjustments when promotion is deleted", async () => {
            const cartBeforeRemovingPromotion = (
              await api.get(`/store/carts/${cart.id}`, storeHeaders)
            ).data.cart

            expect(cartBeforeRemovingPromotion).toEqual(
              expect.objectContaining({
                id: cart.id,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    adjustments: expect.arrayContaining([
                      expect.objectContaining({
                        id: expect.any(String),
                        code: "PROMOTION_APPLIED",
                        promotion_id: promotion.id,
                        amount: 100,
                      }),
                    ]),
                  }),
                ]),
              })
            )

            await api.delete(`/admin/promotions/${promotion.id}`, adminHeaders)

            const response = await api.post(
              `/store/carts/${cart.id}`,
              {
                email: "test@test.com",
              },
              storeHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart).toEqual(
              expect.objectContaining({
                id: cart.id,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    adjustments: [],
                  }),
                ]),
              })
            )
          })
        it("should remove promotions and recalculate payment_collection amount", async () => {
          cart = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: shippingAddressData,
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                promo_codes: [promotion.code],
              },
              storeHeaders
            )
          ).data.cart

          const paymentCollection = await api
            .post(
              `/store/payment-collections`,
              { cart_id: cart.id },
              storeHeaders
            )
            .then((response) => response.data.payment_collection)

          await api.post(
            `/store/payment-collections/${paymentCollection.id}/payment-sessions`,
            { provider_id: "pp_system_default" },
            storeHeaders
          )

          cart = (await api.get(`/store/carts/${cart.id}`, storeHeaders)).data
            .cart

          expect(cart).toEqual(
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

          const cartAfterDeletion = await api
            .delete(`/store/carts/${cart.id}/promotions`, {
              data: { promo_codes: [promotion.code] },
              ...storeHeaders,
            })
            .then((response) => response.data.cart)

          expect(cartAfterDeletion).toEqual(
            expect.objectContaining({
              id: cart.id,
              total: 1500,
              discount_total: 0,
              payment_collection: expect.objectContaining({
                amount: 1500,
              }),
              items: expect.arrayContaining([
                expect.objectContaining({
                  adjustments: [],
                }),
              ]),
            })
          )
        })
          it("should add promotion and remove it from cart using delete", async () => {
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

            await Promise.all([
              api
                .post(
                  `/store/carts/${cart.id}`,
                  {
                    promo_codes: [response.data.promotion.code],
                  },
                  storeHeaders
                )
                .catch(() => {}),
              api
                .post(
                  `/store/carts/${cart.id}`,
                  {
                    promo_codes: [response.data.promotion.code],
                  },
                  storeHeaders
                )
                .catch(() => {}),
            ])

            const cartAfterPromotion = (
              await api.get(`/store/carts/${cart.id}`, storeHeaders)
            ).data.cart

            expect(cartAfterPromotion).toEqual(
              expect.objectContaining({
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
                promotions: [
                  expect.objectContaining({
                    code: response.data.promotion.code,
                  }),
                ],
              })
            )

            await api.delete(`/store/carts/${cart.id}/promotions`, {
              data: {
                promo_codes: [response.data.promotion.code],
              },
              ...storeHeaders,
            })

            const cartWithoutPromotion = (
              await api.get(`/store/carts/${cart.id}`, storeHeaders)
            ).data.cart

            expect(cartWithoutPromotion).toEqual(
              expect.objectContaining({
                promotions: [],
              })
            )
          })
}
