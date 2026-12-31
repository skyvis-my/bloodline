import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,order,customer,seeder}) {
      it("should successfully fetch non draft order", async () => {
        const response = await api.get(
          `/store/orders/${order.id}`,
          storeHeadersWithCustomer
        )

        expect(response.data.order).toEqual(
          expect.objectContaining({
            id: order.id,
          })
        )
      })
      it("should not allow pivoting into the customer's other orders", async () => {
        const pivotFields = [
          "customer.orders.id",
          "+customer.orders.*",
          "customer.*,customer.orders.items.*",
        ]

        for (const fields of pivotFields) {
          const response = await api.get(
            `/store/orders/${order.id}?fields=${fields}`,
            storeHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.order.customer?.orders).toBeUndefined()
        }
      })
      it("should still resolve the order's own customer and cart", async () => {
        const response = await api.get(
          `/store/orders/${order.id}?fields=+customer.email,+cart.id`,
          storeHeaders
        )

        expect(response.data.order.cart).toEqual(
          expect.objectContaining({ id: expect.any(String) })
        )

        expect(response.data.order.customer).toEqual(
          expect.objectContaining({
            id: customer.id,
            email: customer.email,
          })
        )
        expect(response.data.order.items).toBeTruthy()
        expect(response.data.order.shipping_address).toBeTruthy()
      })
      it("should not return fulfillment provider data", async () => {
        await api.post(
          `/admin/orders/${order.id}/fulfillments`,
          {
            shipping_option_id: seeder.shippingOption.id,
            location_id: seeder.stockLocation.id,
            items: [{ id: order.items[0].id, quantity: 1 }],
          },
          adminHeaders
        )

        const response = await api.get(
          `/store/orders/${order.id}`,
          storeHeaders
        )

        expect(response.data.order.fulfillment_status).toEqual("fulfilled")
        expect(response.data.order.fulfillments).toHaveLength(1)
        expect(response.data.order.fulfillments[0].data).toBeUndefined()
        expect(response.data.order.fulfillments[0].metadata).toBeUndefined()
        expect(response.data.order.fulfillments[0].provider_id).toBeUndefined()
      })
}
