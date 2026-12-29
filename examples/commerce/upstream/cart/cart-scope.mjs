import {it} from "node:test"
import {expect} from "expect"

export function cases({api,cart,otherSalesChannel,salesChannel,scopedStoreHeaders}) {
          it("should fail to update the sales channel to one that isn't associated with the publishable key", async () => {
            const response = await api
              .post(
                `/store/carts/${cart.id}`,
                { sales_channel_id: otherSalesChannel.id },
                scopedStoreHeaders
              )
              .catch((e) => e.response)

            expect(response.status).toEqual(400)
            expect(response.data.errors).toEqual([
              `Sales channel ID in payload ${otherSalesChannel.id} is not associated with the Publishable API Key in the header.`,
            ])

            const unchanged = (
              await api.get(
                `/store/carts/${cart.id}?fields=+sales_channel_id`,
                scopedStoreHeaders
              )
            ).data.cart

            expect(unchanged.sales_channel_id).toEqual(salesChannel.id)
          })
          it("should update the cart when the sales channel is associated with the publishable key or isn't passed", async () => {
            const withChannel = await api.post(
              `/store/carts/${cart.id}`,
              { sales_channel_id: salesChannel.id },
              scopedStoreHeaders
            )

            expect(withChannel.status).toEqual(200)

            const withoutChannel = await api.post(
              `/store/carts/${cart.id}`,
              { email: "tony@stark-industries.com" },
              scopedStoreHeaders
            )

            expect(withoutChannel.status).toEqual(200)
            expect(withoutChannel.data.cart.email).toEqual(
              "tony@stark-industries.com"
            )
          })
}
