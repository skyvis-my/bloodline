// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 754-902
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 1743-1873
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
  generateStoreHeaders,
  promotion,
  shippingProfile,
  generatePublishableKey,
  appContainer,
  medusaTshirtProduct}) {
          it("should add promotion to cart only when gte rule matches", async () => {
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
                  promo_codes: [promotion.code],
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
                is_automatic: true,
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
                    values: "2000",
                  },
                ],
              },
              adminHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.promotion).toEqual(
              expect.objectContaining({
                id: expect.any(String),
                code: "TEST",
                type: "standard",
                is_automatic: true,
                application_method: expect.objectContaining({
                  value: 100,
                  max_quantity: 100,
                  type: "fixed",
                  target_type: "items",
                  allocation: "each",
                  target_rules: [],
                }),
                rules: [
                  expect.objectContaining({
                    operator: "gte",
                    attribute: "subtotal",
                    values: expect.arrayContaining([
                      expect.objectContaining({ value: "2000" }),
                    ]),
                  }),
                ],
              })
            )

            const cartWithPromotion1 = (
              await api.post(
                `/store/carts/${cart.id}`,
                { promo_codes: [promotion.code] },
                storeHeaders
              )
            ).data.cart

            expect(cartWithPromotion1).toEqual(
              expect.objectContaining({
                items: [
                  expect.objectContaining({
                    adjustments: [],
                  }),
                ],
                promotions: [],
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
          })
          it("should add an automatic promotion and after cart update, should delete the adjustment and create a new one for the automatic promotion", async () => {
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

            const customer = (
              await api.post(
                "/admin/customers",
                { email: "test@test.com" },
                adminHeaders
              )
            ).data.customer

            const response = await api.post(
              `/admin/promotions`,
              {
                code: "AUTO_TEST",
                type: PromotionType.STANDARD,
                status: PromotionStatus.ACTIVE,
                is_automatic: true,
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
                    attribute: "customer_id",
                    operator: "eq",
                    values: customer.id,
                  },
                ],
              },
              adminHeaders
            )

            // Should apply automatic promotion
            const cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  email: customer.email,
                  region_id: region.id,
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                },
                storeHeaders
              )
            ).data.cart

            const shippingAddressData = {
              address_1: "test address 1",
              address_2: "test address 2",
              city: "SF",
              country_code: "us",
              province: "CA",
              postal_code: "94016",
            }

            // Should not duplicate an already applied automatic promotion
            await api.post(
              `/store/carts/${cart.id}`,
              {
                shipping_address: shippingAddressData,
              },
              storeHeaders
            )

            const cartAfterPromotion = (
              await api.get(`/store/carts/${cart.id}`, storeHeaders)
            ).data.cart

            const itemWithPromotion = cartAfterPromotion.items[0]
            const adjustments = itemWithPromotion.adjustments

            expect(adjustments.length).toEqual(1)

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
          })
}
