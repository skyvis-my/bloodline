import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,inventoryItem1,stockLocation1,stockLocation2}) {
        it("should list the inventory levels", async () => {
          const response = await api.get(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            adminHeaders
          )

          expect(response.data).toEqual(
            expect.objectContaining({
              count: 2,
              offset: 0,
              limit: 50,
            })
          )

          expect(response.data.inventory_levels).toHaveLength(2)
          expect(response.data.inventory_levels).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                location_id: stockLocation1.id,
                stocked_quantity: 10,
              }),
              expect.objectContaining({
                location_id: stockLocation2.id,
                stocked_quantity: 15,
              }),
            ])
          )
        })
        it("should list the location levels based on id param constraint", async () => {
          const inventoryItemId = inventoryItem1.id

          const result = await api.get(
            `/admin/inventory-items/${inventoryItemId}/location-levels?location_id[]=${stockLocation1.id}`,
            adminHeaders
          )

          expect(result.status).toEqual(200)
          expect(result.data.inventory_levels).toHaveLength(1)
          expect(result.data.inventory_levels).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                stocked_quantity: 10,
              }),
            ])
          )
        })
}
