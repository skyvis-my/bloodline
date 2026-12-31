import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,inventoryItem1,stockLocation1,stockLocation2,locationLevel1,locationLevel2,reservation}) {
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
        it("should delete an inventory location level without reservations", async () => {
          const result = await api.delete(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels/${stockLocation1.id}`,
            adminHeaders
          )

          expect(result.status).toEqual(200)
          expect(result.data).toEqual({
            id: expect.any(String),
            object: "inventory-level",
            deleted: true,
            parent: expect.any(Object),
          })
        })
        it("should fail delete an inventory location level with reservations", async () => {
          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels/${stockLocation1.id}`,
            { stocked_quantity: 10 },
            adminHeaders
          )

          await api.post(
            `/admin/reservations`,
            {
              inventory_item_id: inventoryItem1.id,
              location_id: stockLocation1.id,
              quantity: 5,
            },
            adminHeaders
          )

          let error
          await api
            .delete(
              `/admin/inventory-items/${inventoryItem1.id}/location-levels/${stockLocation1.id}`,
              adminHeaders
            )
            .catch((e) => (error = e))
          expect(error.response.status).toEqual(400)
          expect(error.response.data).toEqual({
            type: "not_allowed",
            message: `Cannot remove Inventory Level ${inventoryItem1.id} at Location ${stockLocation1.id} because there are reservations at location`,
          })
        })
        it("should update the stocked and incoming quantity for an inventory level", async () => {
          const result = await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels/${stockLocation1.id}`,
            {
              stocked_quantity: 15,
              incoming_quantity: 5,
            },
            adminHeaders
          )

          expect(result.status).toEqual(200)
          expect(result.data.inventory_item).toEqual(
            expect.objectContaining({
              id: inventoryItem1.id,
              location_levels: expect.arrayContaining([
                expect.objectContaining({
                  id: expect.any(String),
                  inventory_item_id: inventoryItem1.id,
                  location_id: stockLocation1.id,
                  stocked_quantity: 15,
                  reserved_quantity: 0,
                  incoming_quantity: 5,
                  metadata: null,
                }),
              ]),
            })
          )
        })
        it("should fail to update a non-existing location level", async () => {
          const error = await api
            .post(
              `/admin/inventory-items/${inventoryItem1.id}/location-levels/does-not-exist`,
              {
                stocked_quantity: 15,
                incoming_quantity: 5,
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(error.response.status).toEqual(404)
          expect(error.response.data).toEqual({
            type: "not_found",
            message: `Item ${inventoryItem1.id} is not stocked at location does-not-exist`,
          })
        })
        it("should fail to update a non-existing inventory_item_id level", async () => {
          const error = await api
            .post(
              `/admin/inventory-items/does-not-exist/location-levels/${stockLocation1.id}`,
              {
                stocked_quantity: 15,
                incoming_quantity: 5,
              },
              adminHeaders
            )
            .catch((e) => e)

          expect(error.response.status).toEqual(404)
          expect(error.response.data).toEqual({
            type: "not_found",
            message: `Item does-not-exist is not stocked at location ${stockLocation1.id}`,
          })
        })
        it("should fail to update the location level to negative quantity", async () => {
          const res = await api
            .post(
              `/admin/inventory-items/${inventoryItem1.id}/location-levels/${stockLocation1.id}`,
              {
                incoming_quantity: -1,
                stocked_quantity: -1,
              },
              adminHeaders
            )
            .catch((error) => error)

          expect(res.response.status).toEqual(400)
          expect(res.response.data).toEqual({
            type: "invalid_data",
            message:
              "Invalid request: Value for field 'stocked_quantity' too small, expected at least: '0'; Value for field 'incoming_quantity' too small, expected at least: '0'",
          })
        })
        it("should create location levels for an inventory item", async () => {
          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            {
              location_id: stockLocation1.id,
              stocked_quantity: 10,
            },
            adminHeaders
          )

          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            {
              location_id: stockLocation2.id,
              stocked_quantity: 5,
            },
            adminHeaders
          )

          const levels = (
            await api.get(
              `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
              adminHeaders
            )
          ).data.inventory_levels

          expect(levels).toHaveLength(2)
          expect(levels).toEqual([
            expect.objectContaining({
              location_id: stockLocation1.id,
              stocked_quantity: 10,
            }),
            expect.objectContaining({
              location_id: stockLocation2.id,
              stocked_quantity: 5,
            }),
          ])
        })
        it("should fail to create a location level for an inventory item", async () => {
          const error = await api
            .post(
              `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
              {
                location_id: "does-not-exist",
                stocked_quantity: 10,
              },
              adminHeaders
            )
            .catch((error) => error)

          expect(error.response.status).toEqual(404)
          expect(error.response.data).toEqual({
            type: "not_found",
            message: `Stock locations with ids: does-not-exist was not found`,
          })
        })
}
