import {it} from "node:test"
import {expect} from "expect"

export function cases({api,storeHeaders,region,salesChannel,product,shippingOption}) {
        it("should return translated shipping options when cart has locale", async () => {
          const cartResponse = await api.post(
            `/store/carts`,
            {
              region_id: region.id,
              sales_channel_id: salesChannel.id,
              currency_code: "usd",
              locale: "fr-FR",
              email: "test@admin.com",
              items: [
                {
                  variant_id: product.variants[0].id,
                  quantity: 1,
                },
              ],
            },
            storeHeaders
          )

          const cart = cartResponse.data.cart

          const shippingOptionsResponse = await api.get(
            `/store/shipping-options?cart_id=${cart.id}`,
            storeHeaders
          )

          expect(shippingOptionsResponse.status).toEqual(200)
          expect(shippingOptionsResponse.data.shipping_options).toHaveLength(1)
          expect(shippingOptionsResponse.data.shipping_options[0]).toEqual(
            expect.objectContaining({
              id: shippingOption.id,
              name: "Option d'expédition test",
            })
          )
        })
        it("should return translated shipping options when locale is changed", async () => {
          const cartResponse = await api.post(
            `/store/carts`,
            {
              region_id: region.id,
              sales_channel_id: salesChannel.id,
              currency_code: "usd",
              locale: "fr-FR",
              email: "test@admin.com",
              items: [
                {
                  variant_id: product.variants[0].id,
                  quantity: 1,
                },
              ],
            },
            storeHeaders
          )

          const cart = cartResponse.data.cart

          // Verify French translation
          let shippingOptionsResponse = await api.get(
            `/store/shipping-options?cart_id=${cart.id}`,
            storeHeaders
          )

          expect(shippingOptionsResponse.data.shipping_options[0].name).toEqual(
            "Option d'expédition test"
          )

          // Update cart locale to German
          await api.post(
            `/store/carts/${cart.id}`,
            {
              locale: "de-DE",
            },
            storeHeaders
          )

          // Verify German translation
          shippingOptionsResponse = await api.get(
            `/store/shipping-options?cart_id=${cart.id}`,
            storeHeaders
          )

          expect(shippingOptionsResponse.data.shipping_options[0].name).toEqual(
            "Test-Versandoption"
          )
        })
        it("should return original shipping option name when no translation exists", async () => {
          const cartResponse = await api.post(
            `/store/carts`,
            {
              region_id: region.id,
              sales_channel_id: salesChannel.id,
              currency_code: "usd",
              locale: "ja-JP",
              email: "test@admin.com",
              items: [
                {
                  variant_id: product.variants[0].id,
                  quantity: 1,
                },
              ],
            },
            storeHeaders
          )

          const cart = cartResponse.data.cart

          const shippingOptionsResponse = await api.get(
            `/store/shipping-options?cart_id=${cart.id}`,
            storeHeaders
          )

          expect(shippingOptionsResponse.status).toEqual(200)
          expect(shippingOptionsResponse.data.shipping_options[0]).toEqual(
            expect.objectContaining({
              id: shippingOption.id,
              name: "Test shipping option",
            })
          )
        })
}
