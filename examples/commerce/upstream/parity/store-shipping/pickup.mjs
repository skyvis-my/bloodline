import {it} from "node:test"
import {expect} from "expect"

export function pickupCases({api,storeHeaders,region,salesChannel,product,shippingOption1,shippingOption2,shippingOption3}) {
      it("should get shipping options for a cart with insufficient inventory flag set correctly", async () => {
        const cart = (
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
                  quantity: 8,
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

        expect(shippingOptions.length).toBe(3)
        expect(shippingOptions).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: shippingOption1.id,
              name: "Pickup option 1",
              amount: 0,
              insufficient_inventory: false, // sufficient inventory at location
            }),
            expect.objectContaining({
              id: shippingOption2.id,
              name: "Pickup option 2",
              amount: 0,
              insufficient_inventory: true, // inventory item is at location 2 but not enough quantity
            }),
            expect.objectContaining({
              id: shippingOption3.id,
              name: "Pickup option 3",
              amount: 0,
              insufficient_inventory: true, // inventory item is not at location 3
            }),
          ])
        )
      })
}
