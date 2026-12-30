import {it} from "node:test"
import {expect} from "expect"

export function flatCases({api,storeHeaders,region,regionTwo,salesChannel,product,shippingOption}) {
  let cart
        it("should get shipping options for a cart successfully", async () => {
          cart = (
            await api.post(
              `/store/carts`,
              {
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                currency_code: "usd",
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
          ).data.cart

          const resp = await api.get(
            `/store/shipping-options?cart_id=${cart.id}`,
            storeHeaders
          )

          const shippingOptions = resp.data.shipping_options

          expect(shippingOptions).toHaveLength(1)
          expect(shippingOptions[0]).toEqual(
            expect.objectContaining({
              id: shippingOption.id,
              name: "Test shipping option",
              price_type: "flat",
              amount: 1100,
              calculated_price: expect.objectContaining({
                calculated_amount: 1100,
              }),
            })
          )

          cart = (
            await api.post(
              `/store/carts/${cart.id}`,
              {
                region_id: regionTwo.id,
              },
              storeHeaders
            )
          ).data.cart

          const secondResp = await api.get(
            `/store/shipping-options?cart_id=${cart.id}`,
            storeHeaders
          )

          expect(secondResp.data.shipping_options).toHaveLength(1)
          expect(secondResp.data.shipping_options[0]).toEqual(
            expect.objectContaining({
              id: shippingOption.id,
              name: "Test shipping option",
              amount: 500,
              is_tax_inclusive: true,
              calculated_price: expect.objectContaining({
                calculated_amount: 500,
                is_calculated_price_tax_inclusive: true,
              }),
              price_type: "flat",
            })
          )
        })
        it("should return prices based on cart total", async () => {
          cart = (
            await api.post(
              `/store/carts`,
              {
                region_id: region.id,
                sales_channel_id: salesChannel.id,
                currency_code: "usd",
                email: "test@admin.com",
                items: [
                  {
                    variant_id: product.variants[0].id,
                    // Adding a quantity of 100 to emulate total being greater than 2000
                    quantity: 100,
                  },
                ],
              },
              storeHeaders
            )
          ).data.cart

          const resp = await api.get(
            `/store/shipping-options?cart_id=${cart.id}`,
            storeHeaders
          )

          const shippingOptions = resp.data.shipping_options

          expect(shippingOptions).toHaveLength(1)
          expect(shippingOptions[0]).toEqual(
            expect.objectContaining({
              id: shippingOption.id,
              name: "Test shipping option",
              // Free shipping due to cart total being greater than 2000
              amount: 0,
              calculated_price: expect.objectContaining({
                calculated_amount: 0,
              }),
              price_type: "flat",
            })
          )
        })
        it("should throw error when cart_id is not passed as a parameter", async () => {
          const { response } = await api
            .get(`/store/shipping-options`, storeHeaders)
            .catch((e) => e)

          expect(response.data).toEqual({
            type: "invalid_data",
            message: "Invalid request: Field 'cart_id' is required",
          })
        })
}
