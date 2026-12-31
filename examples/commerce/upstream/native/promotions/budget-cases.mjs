// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 147-173
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 175-200
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 202-230
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 315-347
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 644-654
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 656-721
//   integration-tests/http/__tests__/promotions/admin/promotion-limit.spec.ts lines 723-780
//   integration-tests/http/__tests__/promotions/admin/promotions.spec.ts lines 1485-1584
//   integration-tests/http/__tests__/cart/store/cart.spec.ts lines 8466-8509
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
const Modules = {PROMOTION:'promotion', CART:'cart'}

export function cases({api,
  adminHeaders,
  storeHeaders,
  generateStoreHeaders,
  region,
  product,
  cart,
  promotion,
  salesChannel,
  shippingOption,
  generatePublishableKey,
  appContainer,
  Modules,
  medusaTshirtProduct,
  updateCartPromotionsWorkflow}) {
        it("should create a promotion with a usage limit", async () => {
          const response = await api.post(
            `/admin/promotions`,
            {
              code: "LIMITED_PROMO",
              type: PromotionType.STANDARD,
              status: PromotionStatus.ACTIVE,
              limit: 5,
              application_method: {
                type: "fixed",
                target_type: "items",
                allocation: "across",
                value: 100,
                currency_code: "usd",
              },
            },
            adminHeaders
          )

          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              code: "LIMITED_PROMO",
              limit: 5,
              used: 0,
            })
          )
        })
        it("should create a promotion without a limit (unlimited)", async () => {
          const response = await api.post(
            `/admin/promotions`,
            {
              code: "UNLIMITED_PROMO",
              type: PromotionType.STANDARD,
              status: PromotionStatus.ACTIVE,
              application_method: {
                type: "fixed",
                target_type: "items",
                allocation: "across",
                value: 100,
                currency_code: "usd",
              },
            },
            adminHeaders
          )

          expect(response.data.promotion).toEqual(
            expect.objectContaining({
              code: "UNLIMITED_PROMO",
              limit: null,
              used: 0,
            })
          )
        })
        it("should prevent creating automatic promotion with limit", async () => {
          const response = await api
            .post(
              `/admin/promotions`,
              {
                code: "AUTO_PROMO",
                type: PromotionType.STANDARD,
                status: PromotionStatus.ACTIVE,
                is_automatic: true,
                limit: 5,
                application_method: {
                  type: "fixed",
                  target_type: "items",
                  allocation: "across",
                  value: 100,
                  currency_code: "usd",
                },
              },
              adminHeaders
            )
            .catch((err) => {
              return err.response
            })

          expect(response.status).toBe(400)
          expect(response.data.message).toContain(
            "Automatic promotions cannot have a usage limit"
          )
        })
        it("should not increment used count when promotion is only added to cart", async () => {
          // Create cart with promotion but don't complete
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

          // Check promotion usage was NOT incremented
          const updatedPromotion = (
            await api.get(`/admin/promotions/${promotion.id}`, adminHeaders)
          ).data.promotion

          expect(updatedPromotion.used).toBe(0)
        })
        it("should allow updating limit to higher value", async () => {
          const response = await api.post(
            `/admin/promotions/${promotion.id}`,
            {
              limit: 20,
            },
            adminHeaders
          )

          expect(response.data.promotion.limit).toBe(20)
        })
        it("should prevent updating limit to less than current usage", async () => {
          // Complete two order to set used = 2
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

          // Try to update limit to 0 (less than used = 2)
          const response = await api
            .post(
              `/admin/promotions/${promotion.id}`,
              {
                limit: 1,
              },
              adminHeaders
            )
            .catch((err) => {
              return err.response
            })

          expect(response.status).toBe(400)
          expect(response.data.message).toContain(
            "cannot be less than current usage"
          )
        })
        it("should allow updating limit to 2 when used is 1", async () => {
          // Complete one order to set used = 1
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

          // Update limit to 2
          const response = await api.post(
            `/admin/promotions/${promotion.id}`,
            {
              limit: 2,
            },
            adminHeaders
          )

          expect(response.data.promotion.limit).toBe(2)
          expect(response.data.promotion.used).toBe(1)
        })
          it("should throw if email is not provided when campaign budget type is use_by_attribute", async () => {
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
                    limit: 1,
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
                },
                storeHeaders
              )
            ).data.cart

            const err = await api
              .post(
                `/store/carts/${cart.id}`,
                {
                  promo_codes: [response.data.promotion.code],
                },
                storeHeaders
              )
              .catch((e) => e)

            expect(err.response.status).toEqual(400)
            expect(err.response.data).toEqual({
              type: "invalid_data",
              message: `Attribute value for "customer_email" is required by promotion campaing budget`,
            })
          })
        it("should return promotion_limit_exceeded when promotion has reached its usage limit", async () => {
          const promotionModuleService = appContainer.resolve(Modules.PROMOTION)
          const maxedPromotion = await promotionModuleService.createPromotions({
            code: "MAXED_OUT",
            type: PromotionType.STANDARD,
            status: PromotionStatus.ACTIVE,
            limit: 0,
            application_method: {
              type: "fixed",
              target_type: "items",
              allocation: "across",
              value: 500,
              apply_to_quantity: 1,
              currency_code: "usd",
            },
          })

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
              promo_codes: [maxedPromotion.code],
              action: PromotionActions.ADD,
            },
          })

          expect(result.skipped_promo_codes).toEqual([
            { code: "MAXED_OUT", reason: "promotion_limit_exceeded" },
          ])
        })
}
