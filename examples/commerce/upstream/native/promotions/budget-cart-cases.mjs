// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 256-313
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 373-471
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 473-545
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 827-899
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 901-979
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 1050-1314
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
  region,
  product,
  promotion,
  campaignPromotion,
  salesChannel,
  shippingOption,
  generatePublishableKey,
  appContainer,
  medusaTshirtProduct}) {
        it("should increment used count when order is completed", async () => {
          const cart = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: {
                  address_1: "test address 1",
                  address_2: "test address 2",
                  city: "SF",
                  country_code: "US",
                  province: "CA",
                  postal_code: "94016",
                },
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                promo_codes: [promotion.code],
              },
              storeHeaders
            )
          ).data.cart

          expect(cart.promotions).toHaveLength(1)
          expect(cart.promotions[0].code).toBe(promotion.code)

          await api.post(
            `/store/carts/${cart.id}/shipping-methods`,
            { option_id: shippingOption.id },
            storeHeaders
          )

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

          const order = (
            await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
          ).data.order

          expect(order).toBeDefined()

          const updatedPromotion = (
            await api.get(`/admin/promotions/${promotion.id}`, adminHeaders)
          ).data.promotion

          expect(updatedPromotion.used).toBe(1)
        })
        it("should allow completing 2 orders successfully", async () => {
          // Complete first cart
          const cart1 = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: {
                  address_1: "test address 1",
                  address_2: "test address 2",
                  city: "SF",
                  country_code: "US",
                  province: "CA",
                  postal_code: "94016",
                },
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                promo_codes: [promotion.code],
              },
              storeHeaders
            )
          ).data.cart

          // Setup first cart
          await api.post(
            `/store/carts/${cart1.id}/shipping-methods`,
            { option_id: shippingOption.id },
            storeHeaders
          )

          const paymentCollection1 = (
            await api.post(
              `/store/payment-collections`,
              { cart_id: cart1.id },
              storeHeaders
            )
          ).data.payment_collection

          await api.post(
            `/store/payment-collections/${paymentCollection1.id}/payment-sessions`,
            { provider_id: "pp_system_default" },
            storeHeaders
          )

          await api.post(`/store/carts/${cart1.id}/complete`, {}, storeHeaders)

          // Complete second cart
          const cart2 = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: {
                  address_1: "test address 1",
                  address_2: "test address 2",
                  city: "SF",
                  country_code: "US",
                  province: "CA",
                  postal_code: "94016",
                },
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                promo_codes: [promotion.code],
              },
              storeHeaders
            )
          ).data.cart

          // Setup second cart
          await api.post(
            `/store/carts/${cart2.id}/shipping-methods`,
            { option_id: shippingOption.id },
            storeHeaders
          )

          const paymentCollection2 = (
            await api.post(
              `/store/payment-collections`,
              { cart_id: cart2.id },
              storeHeaders
            )
          ).data.payment_collection

          await api.post(
            `/store/payment-collections/${paymentCollection2.id}/payment-sessions`,
            { provider_id: "pp_system_default" },
            storeHeaders
          )

          await api.post(`/store/carts/${cart2.id}/complete`, {}, storeHeaders)

          const updatedPromotion = (
            await api.get(`/admin/promotions/${promotion.id}`, adminHeaders)
          ).data.promotion

          expect(updatedPromotion.used).toBe(2)
        })
        it("should not add promotion to the third cart when limit is exceeded", async () => {
          // Complete first two orders
          for (let i = 0; i < 2; i++) {
            const cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  shipping_address: {
                    address_1: "test address 1",
                    address_2: "test address 2",
                    city: "SF",
                    country_code: "US",
                    province: "CA",
                    postal_code: "94016",
                  },
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                  promo_codes: [promotion.code],
                },
                storeHeaders
              )
            ).data.cart

            await api.post(
              `/store/carts/${cart.id}/shipping-methods`,
              { option_id: shippingOption.id },
              storeHeaders
            )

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

            await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
          }

          // Third cart should fail
          const cart3 = (
            await api.post(
              `/store/carts?fields=*promotions.*`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: {
                  address_1: "test address 1",
                  address_2: "test address 2",
                  city: "SF",
                  country_code: "US",
                  province: "CA",
                  postal_code: "94016",
                },
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                promo_codes: [promotion.code],
              },
              storeHeaders
            )
          ).data.cart

          expect(cart3.promotions).toHaveLength(0) // promotion cannot be appleied since action "PROMOTION EXCEEDED LIMIT" is returned
        })
        it("should hit promotion limit first ", async () => {
          // Complete 2 orders - should hit promotion limit
          for (let i = 0; i < 2; i++) {
            const cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  shipping_address: {
                    address_1: "test address 1",
                    address_2: "test address 2",
                    city: "SF",
                    country_code: "US",
                    province: "CA",
                    postal_code: "94016",
                  },
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                  promo_codes: [campaignPromotion.code],
                },
                storeHeaders
              )
            ).data.cart

            await api.post(
              `/store/carts/${cart.id}/shipping-methods`,
              { option_id: shippingOption.id },
              storeHeaders
            )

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

            await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
          }

          // Third order should fail with promotion limit exceeded
          const cart3 = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: {
                  address_1: "test address 1",
                  address_2: "test address 2",
                  city: "SF",
                  country_code: "US",
                  province: "CA",
                  postal_code: "94016",
                },
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                promo_codes: [campaignPromotion.code],
              },
              storeHeaders
            )
          ).data.cart

          expect(cart3.promotions).toHaveLength(0)
        })
        it("should hit campaign limit first", async () => {
          await api.post(
            `/admin/promotions/${campaignPromotion.id}`,
            {
              limit: 5,
            },
            adminHeaders
          )
          // Complete 3 orders - should hit campaign limit
          for (let i = 0; i < 3; i++) {
            const cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  shipping_address: {
                    address_1: "test address 1",
                    address_2: "test address 2",
                    city: "SF",
                    country_code: "US",
                    province: "CA",
                    postal_code: "94016",
                  },
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                  promo_codes: [campaignPromotion.code],
                },
                storeHeaders
              )
            ).data.cart

            await api.post(
              `/store/carts/${cart.id}/shipping-methods`,
              { option_id: shippingOption.id },
              storeHeaders
            )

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

            await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)
          }

          const cart4 = (
            await api.post(
              `/store/carts`,
              {
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: {
                  address_1: "test address 1",
                  address_2: "test address 2",
                  city: "SF",
                  country_code: "US",
                  province: "CA",
                  postal_code: "94016",
                },
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                promo_codes: [campaignPromotion.code],
              },
              storeHeaders
            )
          ).data.cart

          expect(cart4.promotions).toHaveLength(0)
        })
          it("should limit usage of promotion per email attribute as defined in campaign budget", async () => {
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
                },
                adminHeaders
              )
            ).data.product

            const campaign = (
              await api.post(
                `/admin/campaigns`,
                {
                  name: "TEST",
                  budget: {
                    type: "use_by_attribute",
                    limit: 2,
                    attribute: "customer_email",
                  },
                  campaign_identifier: "PROMO_CAMPAIGN",
                },
                adminHeaders
              )
            ).data.campaign

            const response = await api.post(
              `/admin/promotions`,
              {
                code: "TEST_PROMO",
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
                campaign_id: campaign.id,
              },
              adminHeaders
            )

            let cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                  email: "canusethistwice@test.com",
                  promo_codes: [response.data.promotion.code],
                },
                storeHeaders
              )
            ).data.cart

            expect(cart).toEqual(
              expect.objectContaining({
                promotions: [
                  expect.objectContaining({
                    code: response.data.promotion.code,
                  }),
                ],
              })
            )

            let promotionCampaign = (
              await api.get(
                `/admin/campaigns/${campaign.id}?fields=budget.*,budget.usages.*`,
                adminHeaders
              )
            ).data.campaign

            expect(promotionCampaign).toEqual(
              expect.objectContaining({
                budget: expect.objectContaining({
                  used: 0,
                  limit: 2,
                  attribute: "customer_email",
                  type: "use_by_attribute",
                  usages: [],
                }),
              })
            )

            let paymentCollection = (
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

            await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)

            cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                  email: "canusethistwice@test.com",
                  promo_codes: [response.data.promotion.code],
                },
                storeHeaders
              )
            ).data.cart

            expect(cart).toEqual(
              expect.objectContaining({
                promotions: [
                  expect.objectContaining({
                    code: response.data.promotion.code,
                  }),
                ],
              })
            )

            promotionCampaign = (
              await api.get(
                `/admin/campaigns/${campaign.id}?fields=budget.*,budget.usages.*`,
                adminHeaders
              )
            ).data.campaign

            expect(promotionCampaign).toEqual(
              expect.objectContaining({
                budget: expect.objectContaining({
                  used: 1,
                  limit: 2,
                  attribute: "customer_email",
                  type: "use_by_attribute",
                  usages: [
                    // usage recorder after first complete
                    expect.objectContaining({
                      attribute_value: "canusethistwice@test.com",
                      used: 1,
                    }),
                  ],
                }),
              })
            )

            paymentCollection = (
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

            // complete for the second time
            await api.post(`/store/carts/${cart.id}/complete`, {}, storeHeaders)

            promotionCampaign = (
              await api.get(
                `/admin/campaigns/${campaign.id}?fields=budget.*,budget.usages.*`,
                adminHeaders
              )
            ).data.campaign

            expect(promotionCampaign).toEqual(
              expect.objectContaining({
                budget: expect.objectContaining({
                  used: 2,
                  limit: 2,
                  attribute: "customer_email",
                  type: "use_by_attribute",
                  usages: [
                    expect.objectContaining({
                      attribute_value: "canusethistwice@test.com",
                      used: 2,
                    }),
                  ],
                }),
              })
            )

            cart = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                  email: "canusethistwice@test.com",
                },
                storeHeaders
              )
            ).data.cart

            cart = (
              await api.post(
                `/store/carts/${cart.id}`,
                {
                  promo_codes: [response.data.promotion.code],
                },
                storeHeaders
              )
            ).data.cart

            expect(cart.promotions.length).toEqual(0) // prmotion is not applied

            cart = (
              await api.post(
                `/store/carts/${cart.id}`,
                {
                  email: "canuseit@test.com",
                  promo_codes: [response.data.promotion.code],
                },
                storeHeaders
              )
            ).data.cart

            // promotion is successfully applied with different email
            expect(cart.promotions.length).toEqual(1)
            expect(cart.promotions[0].code).toEqual(
              response.data.promotion.code
            )
          })
}
