import {it} from "node:test"
import {expect} from "expect"

export function cases({api,cart,storeHeaders,adminHeaders,inventoryItem,stockLocation}) {
            it("should complete a cart consuming fractional quantities of a shared inventory item", async () => {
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
                      subtitle: "quarter-pound",
                      quantity: 1,
                    }),
                    expect.objectContaining({
                      subtitle: "half-pound",
                      quantity: 1,
                    }),
                    expect.objectContaining({
                      subtitle: "pound",
                      quantity: 1,
                    }),
                  ]),
                })
              )

              const reservations = (
                await api.get(`/admin/reservations`, adminHeaders)
              ).data.reservations

              // 0.25 + 0.5 + 1 = 1.75 lb reserved against a 100 lb pool
              const reservedRollup = expect.objectContaining({
                id: inventoryItem.id,
                sku: "strain",
                unit_of_measure: "lb",
                reserved_quantity: 1.75,
                stocked_quantity: 100,
              })

              expect(reservations).toEqual(
                expect.arrayContaining([
                  expect.objectContaining({
                    location_id: stockLocation.id,
                    inventory_item_id: inventoryItem.id,
                    quantity: 0.25, // quarter-pound
                    inventory_item: reservedRollup,
                  }),
                  expect.objectContaining({
                    location_id: stockLocation.id,
                    inventory_item_id: inventoryItem.id,
                    quantity: 0.5, // half-pound
                    inventory_item: reservedRollup,
                  }),
                  expect.objectContaining({
                    location_id: stockLocation.id,
                    inventory_item_id: inventoryItem.id,
                    quantity: 1, // pound
                    inventory_item: reservedRollup,
                  }),
                ])
              )

              const levels = (
                await api.get(
                  `/admin/inventory-items/${inventoryItem.id}/location-levels`,
                  adminHeaders
                )
              ).data.inventory_levels

              expect(levels).toEqual([
                expect.objectContaining({
                  location_id: stockLocation.id,
                  stocked_quantity: 100,
                  reserved_quantity: 1.75,
                  available_quantity: 98.25,
                }),
              ])
            })
}
