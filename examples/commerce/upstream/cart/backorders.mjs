import {it} from "node:test"
import {expect} from "expect"

export function cases({api,product,cart,inventoryItem,stockLocation,storeHeaders,adminHeaders}) {
            it("should add item to cart even if no inventory locations", async () => {
              const response = await api.post(
                `/store/carts/${cart.id}/line-items`,
                {
                  variant_id: product.variants[0].id,
                  quantity: 1,
                },
                storeHeaders
              )

              expect(response.status).toEqual(200)
            })
            it("should add item to cart even if inventory is empty", async () => {
              await api.post(
                `/admin/inventory-items/${inventoryItem.id}/location-levels/batch`,
                { create: [{ location_id: stockLocation.id }] },
                adminHeaders
              )

              const response = await api.post(
                `/store/carts/${cart.id}/line-items`,
                {
                  variant_id: product.variants[0].id,
                  quantity: 1,
                },
                storeHeaders
              )

              expect(response.status).toEqual(200)
            })
}
