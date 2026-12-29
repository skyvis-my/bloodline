import {it} from "node:test"
import {expect} from "expect"

export function cases({api,cart,storeHeaders,adminHeaders,inventoryItem,stockLocation}) {
            it("should complete a cart with inventory item shared between variants", async () => {
              const response = await api.post(
                `/store/carts/${cart.id}/complete`,
                {},
                storeHeaders
              )

              expect(response.status).toEqual(200)
              expect(response.data.order).toEqual(
                expect.objectContaining({
                  items: expect.arrayContaining([
                    expect.objectContaining({
                      subtitle: "2-pack",
                      quantity: 1,
                    }),
                    expect.objectContaining({
                      subtitle: "3-pack",
                      quantity: 1,
                    }),
                  ]),
                })
              )

              const reservations = (
                await api.get(`/admin/reservations`, adminHeaders)
              ).data.reservations

              expect(reservations).toEqual(
                expect.arrayContaining([
                  expect.objectContaining({
                    location_id: stockLocation.id,
                    inventory_item_id: inventoryItem.id,
                    quantity: 2, // 2-pack
                    inventory_item: expect.objectContaining({
                      id: inventoryItem.id,
                      sku: "bottle",
                      reserved_quantity: 5,
                      stocked_quantity: 10,
                    }),
                  }),
                  expect.objectContaining({
                    location_id: stockLocation.id,
                    inventory_item_id: inventoryItem.id,
                    quantity: 3, // 3-pack
                    inventory_item: expect.objectContaining({
                      id: inventoryItem.id,
                      sku: "bottle",
                      reserved_quantity: 5,
                      stocked_quantity: 10,
                    }),
                  }),
                ])
              )
            })
}
