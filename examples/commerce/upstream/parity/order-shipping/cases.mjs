import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,order,so1,so2}) {
      it("should return the shipping options applicable for the order", async () => {
        const { data } = await api.get(
          `/admin/orders/${order.id}/shipping-options`,
          adminHeaders
        )

        const originalShippingOptionId =
          order.shipping_methods[0].shipping_option_id

        expect(order.shipping_address.country_code).toEqual("us")

        expect(data.shipping_options.length).toEqual(3)
        expect(data.shipping_options).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: so1.id,
              insufficient_inventory: true,
            }),
            expect.objectContaining({
              id: so2.id,
              insufficient_inventory: true, // new SO without location levels for the order item, should have insufficient inventory
            }),
            expect.objectContaining({
              id: originalShippingOptionId,
              insufficient_inventory: false, // order is created with this SO, location has to have enough inventory
            }),
          ])
        )
      })
}
