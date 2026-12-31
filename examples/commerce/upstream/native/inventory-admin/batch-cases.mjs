// Batch location-level bodies pinned verbatim from the commit in ../../sources.json:
// integration-tests/http/__tests__/inventory/admin/inventory.spec.ts lines 172-284 and 336-409.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,inventoryItem1,stockLocation1,stockLocation2,stockLocation3,locationLevel1,locationLevel2}) {
        it("should batch update the inventory levels", async () => {
          const result = await api.post(
            `/admin/inventory-items/location-levels/batch`,
            {
              update: [
                {
                  location_id: stockLocation1.id,
                  inventory_item_id: inventoryItem1.id,
                  stocked_quantity: 10,
                },
                {
                  location_id: stockLocation2.id,
                  inventory_item_id: inventoryItem1.id,
                  stocked_quantity: 20,
                },
              ],
            },
            adminHeaders
          )

          expect(result.status).toEqual(200)
          expect(result.data).toEqual(
            expect.objectContaining({
              updated: expect.arrayContaining([
                expect.objectContaining({
                  location_id: stockLocation1.id,
                  inventory_item_id: inventoryItem1.id,
                  stocked_quantity: 10,
                }),
                expect.objectContaining({
                  location_id: stockLocation2.id,
                  inventory_item_id: inventoryItem1.id,
                  stocked_quantity: 20,
                }),
              ]),
            })
          )
        })
        it("should batch create the inventory levels", async () => {
          const result = await api.post(
            `/admin/inventory-items/location-levels/batch`,
            {
              create: [
                {
                  location_id: stockLocation3.id,
                  inventory_item_id: inventoryItem1.id,
                  stocked_quantity: 10,
                },
              ],
            },
            adminHeaders
          )

          expect(result.status).toEqual(200)
          expect(result.data).toEqual(
            expect.objectContaining({
              created: expect.arrayContaining([
                expect.objectContaining({
                  location_id: stockLocation3.id,
                  inventory_item_id: inventoryItem1.id,
                  stocked_quantity: 10,
                }),
              ]),
            })
          )
        })
        it("should batch delete the inventory levels when stocked quantity is 0 and force is false", async () => {
          const result = await api.post(
            `/admin/inventory-items/location-levels/batch`,
            { delete: [locationLevel1.id] },
            adminHeaders
          )

          expect(result.status).toEqual(200)
          expect(result.data).toEqual(
            expect.objectContaining({
              deleted: [locationLevel1.id],
            })
          )
        })
        it("should not delete the inventory levels when stocked quantity is greater than 0 and force is false", async () => {
          const error = await api
            .post(
              `/admin/inventory-items/location-levels/batch`,
              { delete: [locationLevel2.id] },
              adminHeaders
            )
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data).toEqual({
            type: "not_allowed",
            message: `Cannot remove Inventory Levels for ${stockLocation2.id} because there are stocked items at the locations. Use force flag to delete anyway.`,
          })
        })
        it("should delete the inventory levels when stocked quantity is greater than 0 and force is true", async () => {
          const result = await api.post(
            `/admin/inventory-items/location-levels/batch`,
            { delete: [locationLevel2.id], force: true },
            adminHeaders
          )

          expect(result.status).toEqual(200)
          expect(result.data).toEqual(
            expect.objectContaining({
              deleted: [locationLevel2.id],
            })
          )
        })
        it("should delete an inventory location level and create a new one", async () => {
          const result = await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels/batch`,
            {
              create: [{ location_id: "location_2" }],
              delete: [locationLevel1.id],
              force: true,
            },
            adminHeaders
          )

          expect(result.status).toEqual(200)

          const levelsListResult = await api.get(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            adminHeaders
          )
          expect(levelsListResult.status).toEqual(200)
          expect(levelsListResult.data.inventory_levels).toHaveLength(1)
        })
        it("should not delete an inventory location level when there is stocked items without force", async () => {
          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels/${stockLocation1.id}`,
            { stocked_quantity: 10 },
            adminHeaders
          )

          const { response } = await api
            .post(
              `/admin/inventory-items/${inventoryItem1.id}/location-levels/batch`,
              { delete: [locationLevel1.id] },
              adminHeaders
            )
            .catch((e) => e)

          expect(response.status).toEqual(400)
          expect(response.data).toEqual({
            type: "not_allowed",
            message: `Cannot remove Inventory Levels for ${stockLocation1.id} because there are stocked items at the locations. Use force flag to delete anyway.`,
          })
        })
        it("should successfully add an inventory location", async () => {
          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels/${stockLocation1.id}`,
            { stocked_quantity: 10 },
            adminHeaders
          )

          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels/batch`,
            { create: [{ location_id: stockLocation2.id }] },
            adminHeaders
          )

          const {
            data: { inventory_levels: inventoryLevels },
          } = await api.get(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            adminHeaders
          )

          expect(inventoryLevels).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                location_id: stockLocation1.id,
              }),
              expect.objectContaining({
                location_id: stockLocation2.id,
              }),
            ])
          )
        })
}
