import {it} from "node:test"
import {expect} from "expect"

export function cases({api,inventoryItem,stockLocation,adminHeaders,salesChannel,region,shippingAddressData,storeHeadersWithCustomer,storeHeaders,quarterPound}) {
            it("should respect fractional availability when adding line items", async () => {
              // Drop the pool down to a single pound
              await api.post(
                `/admin/inventory-items/${inventoryItem.id}/location-levels/${stockLocation.id}`,
                { stocked_quantity: 1 },
                adminHeaders
              )

              const emptyCart = (
                await api.post(
                  `/store/carts`,
                  {
                    currency_code: "usd",
                    sales_channel_id: salesChannel.id,
                    region_id: region.id,
                    shipping_address: shippingAddressData,
                  },
                  storeHeadersWithCustomer
                )
              ).data.cart

              // 4 x 0.25 lb consumes exactly the 1 lb available
              const response = await api.post(
                `/store/carts/${emptyCart.id}/line-items`,
                { variant_id: quarterPound.id, quantity: 4 },
                storeHeaders
              )

              expect(response.status).toEqual(200)

              // a fifth quarter pound would need 1.25 lb
              const { response: errorResponse } = await api
                .post(
                  `/store/carts/${emptyCart.id}/line-items`,
                  { variant_id: quarterPound.id, quantity: 1 },
                  storeHeaders
                )
                .catch((e) => e)

              expect(errorResponse.status).toEqual(400)
              expect(errorResponse.data.message).toEqual(
                "Some variant does not have the required inventory"
              )
            })
}
