import {it as test} from "node:test"
import {expect} from "expect"

const PromotionType = {STANDARD: "standard"}
const PromotionStatus = {ACTIVE: "active"}

export function cases({api,adminHeaders,storeHeaders,promotion,product,region,salesChannel,shippingOption,campaign,campaignPromotion,prepare}) {
  // The original file spreads these blocks over five describes, each with its
  // own beforeEach. One prepare call replays that group's fixture, so the
  // blocks below stay byte-identical to the upstream source.
  let index = 0
  function it(title, body) {
    const ordinal = index++
    test(title, async () => {
      await prepare(ordinal)
      await body()
    })
  }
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
}
