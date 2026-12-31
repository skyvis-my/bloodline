import {it} from "node:test"
import {expect} from "expect"

// Slice item: the Admin inventory-item lane of inventory/admin/inventory.spec.ts, pinned
// verbatim from Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9) at the rows in
// item.ranges.json. Bodies are byte-exact; every market adjustment lives in item.test.mjs.
// The bodies close over one inventory item, two stock locations and a shipping profile, and they
// mutate those shared rows, so the runner reseeds them between cases the way parity/inventory does.
export function cases({api,adminHeaders,inventoryItem1,stockLocation1,stockLocation2,shippingProfile}) {
        it("should list the inventory items", async () => {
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

          const response = await api.get(
            `/admin/inventory-items?location_levels[location_id]=${stockLocation1.id}`,
            adminHeaders
          )

          expect(response.data.inventory_items).toHaveLength(1)
          expect(response.data.inventory_items[0]).toEqual(
            expect.objectContaining({
              id: inventoryItem1.id,
              sku: "12345",
              origin_country: "UK",
              hs_code: "hs001",
              mid_code: "mids",
              material: "material",
              weight: 300,
              length: 100,
              height: 200,
              width: 150,
              requires_shipping: true,
              metadata: null,
              location_levels: expect.arrayContaining([
                expect.objectContaining({
                  id: expect.any(String),
                  inventory_item_id: inventoryItem1.id,
                  location_id: stockLocation1.id,
                  stocked_quantity: 10,
                  reserved_quantity: 0,
                  incoming_quantity: 0,
                  metadata: null,
                  available_quantity: 10,
                }),
                expect.objectContaining({
                  id: expect.any(String),
                  inventory_item_id: inventoryItem1.id,
                  location_id: stockLocation2.id,
                  stocked_quantity: 5,
                  reserved_quantity: 0,
                  incoming_quantity: 0,
                  metadata: null,
                  available_quantity: 5,
                }),
              ]),
              reserved_quantity: 0,
              stocked_quantity: 15,
            })
          )
        })
        it("should list the inventory items searching by title, description and sku", async () => {
          await api.post(
            `/admin/inventory-items`,
            {
              title: "Test Item",
            },
            adminHeaders
          )
          await api.post(
            `/admin/inventory-items`,
            {
              description: "Test Desc",
            },
            adminHeaders
          )
          await api.post(
            `/admin/inventory-items`,
            {
              sku: "Test Sku",
            },
            adminHeaders
          )

          const response = await api.get(
            `/admin/inventory-items?q=test`,
            adminHeaders
          )

          expect(response.data.inventory_items).not.toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                sku: "MY_SKU",
              }),
            ])
          )
          expect(response.data.inventory_items).toHaveLength(3)
          expect(response.data.inventory_items).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                sku: "Test Sku",
              }),
              expect.objectContaining({
                description: "Test Desc",
              }),
              expect.objectContaining({
                title: "Test Item",
              }),
            ])
          )
        })
        it("should retrieve the inventory item", async () => {
          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            {
              location_id: stockLocation1.id,
              stocked_quantity: 15,
              incoming_quantity: 5,
            },
            adminHeaders
          )

          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            {
              location_id: stockLocation2.id,
              stocked_quantity: 7,
              incoming_quantity: 0,
            },
            adminHeaders
          )

          await api.post(
            `/admin/reservations`,
            {
              line_item_id: "line-item-id-1",
              inventory_item_id: inventoryItem1.id,
              location_id: stockLocation2.id,
              description: "test description",
              quantity: 1,
            },
            adminHeaders
          )

          const response = await api.get(
            `/admin/inventory-items/${inventoryItem1.id}`,
            adminHeaders
          )

          expect(response.data.inventory_item).toEqual(
            expect.objectContaining({
              id: inventoryItem1.id,
              sku: "12345",
              origin_country: "UK",
              hs_code: "hs001",
              material: "material",
              mid_code: "mids",
              requires_shipping: true,
              weight: 300,
              length: 100,
              height: 200,
              width: 150,
              stocked_quantity: 22,
              reserved_quantity: 1,
              location_levels: [
                expect.objectContaining({
                  id: expect.any(String),
                  inventory_item_id: inventoryItem1.id,
                  location_id: stockLocation1.id,
                  stocked_quantity: 15,
                  reserved_quantity: 0,
                  incoming_quantity: 5,
                  available_quantity: 15,
                  metadata: null,
                }),
                expect.objectContaining({
                  id: expect.any(String),
                  inventory_item_id: inventoryItem1.id,
                  location_id: stockLocation2.id,
                  stocked_quantity: 7,
                  reserved_quantity: 1,
                  incoming_quantity: 0,
                  available_quantity: 6,
                  metadata: null,
                }),
              ],
            })
          )
        })
        it("should retrieve the inventory item with correct stocked quantity given location levels have been deleted", async () => {
          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            {
              location_id: stockLocation1.id,
              stocked_quantity: 10,
              incoming_quantity: 0,
            },
            adminHeaders
          )

          const item = (
            await api.post(
              `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
              {
                location_id: stockLocation2.id,
                stocked_quantity: 10,
                incoming_quantity: 0,
              },
              adminHeaders
            )
          ).data.inventory_item

          await api.post(
            `/admin/reservations`,
            {
              line_item_id: "line-item-id-1",
              inventory_item_id: inventoryItem1.id,
              location_id: stockLocation2.id,
              description: "test description",
              quantity: 1,
            },
            adminHeaders
          )

          const reservation = (
            await api.post(
              `/admin/reservations`,
              {
                line_item_id: "line-item-id-2",
                inventory_item_id: inventoryItem1.id,
                location_id: stockLocation2.id,
                description: "test description 2",
                quantity: 1,
              },
              adminHeaders
            )
          ).data.reservation

          await api.delete(
            `/admin/reservations/${reservation.id}`,
            adminHeaders
          )

          const response = await api.get(
            `/admin/inventory-items/${inventoryItem1.id}`,
            adminHeaders
          )

          expect(response.data.inventory_item).toEqual(
            expect.objectContaining({
              id: inventoryItem1.id,
              stocked_quantity: 20,
              reserved_quantity: 1,
            })
          )
        })
        it("should throw if inventory item doesn't exist", async () => {
          const error = await api
            .get(`/admin/inventory-items/does-not-exist`, adminHeaders)
            .catch((e) => e)

          expect(error.response.status).toEqual(404)
          expect(error.response.data).toEqual({
            type: "not_found",
            message: "Inventory item with id: does-not-exist was not found",
          })
        })
        it("should create inventory items", async () => {
          const response = await api.post(
            `/admin/inventory-items`,
            {
              sku: "test-sku",
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.inventory_item).toEqual(
            expect.objectContaining({
              sku: "test-sku",
            })
          )
        })
        it("should create inventory items with a unit of measure", async () => {
          const response = await api.post(
            `/admin/inventory-items`,
            {
              sku: "test-sku-lb",
              unit_of_measure: "lb",
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.inventory_item).toEqual(
            expect.objectContaining({
              sku: "test-sku-lb",
              unit_of_measure: "lb",
            })
          )

          const updateResponse = await api.post(
            `/admin/inventory-items/${response.data.inventory_item.id}`,
            {
              unit_of_measure: "kg",
            },
            adminHeaders
          )

          expect(updateResponse.data.inventory_item).toEqual(
            expect.objectContaining({
              sku: "test-sku-lb",
              unit_of_measure: "kg",
            })
          )
        })
        it("should create inventory items along with location levels", async () => {
          const response = await api.post(
            `/admin/inventory-items?fields=*location_levels`,
            {
              sku: "test-sku",
              location_levels: [
                {
                  location_id: stockLocation1.id,
                  stocked_quantity: 20,
                  incoming_quantity: 40,
                },
              ],
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.inventory_item).toEqual(
            expect.objectContaining({
              sku: "test-sku",
              location_levels: [
                expect.objectContaining({
                  id: expect.any(String),
                  inventory_item_id: expect.any(String),
                  stocked_quantity: 20,
                  incoming_quantity: 40,
                }),
              ],
            })
          )
        })
        it("should update the inventory item", async () => {
          const response = await api.post(
            `/admin/inventory-items/${inventoryItem1.id}`,
            {
              mid_code: "updated mid_code",
              weight: 120,
            },
            adminHeaders
          )

          expect(response.data.inventory_item).toEqual(
            expect.objectContaining({
              sku: "12345",
              mid_code: "updated mid_code",
              weight: 120,
            })
          )
        })
        it("should throw if inventory item with reservations is being removed", async () => {
          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            {
              location_id: stockLocation1.id,
              stocked_quantity: 10,
            },
            adminHeaders
          )

          await api.post(
            `/admin/reservations`,
            {
              line_item_id: "line-item-id-1",
              inventory_item_id: inventoryItem1.id,
              location_id: stockLocation1.id,
              description: "test description",
              quantity: 5,
            },
            adminHeaders
          )

          const reservationsResponse = (
            await api.get(
              `/admin/reservations?location_id[]=${stockLocation1.id}`,
              adminHeaders
            )
          ).data

          expect(reservationsResponse.count).toEqual(1)

          const levelsResponse = (
            await api.get(
              `/admin/inventory-items/${inventoryItem1.id}/location-levels?location_id[]=${stockLocation1.id}`,
              adminHeaders
            )
          ).data
          expect(levelsResponse.count).toEqual(1)

          const res = await api
            .delete(`/admin/inventory-items/${inventoryItem1.id}`, adminHeaders)
            .catch((err) => {
              return err.response
            })

          expect(res.status).toEqual(400)
          expect(res.data.message).toEqual(
            `Cannot remove following inventory item(s) since they have reservations: [${inventoryItem1.id}].`
          )
        })
        it("should remove the product variant associations when deleting an inventory item", async () => {
          const product = (
            await api.post(
              "/admin/products",
              {
                title: "product 1",
                options: [{ title: "size", values: ["large"] }],
                shipping_profile_id: shippingProfile.id,
                variants: [
                  {
                    title: "variant 1",
                    options: { size: "large" },
                    prices: [{ currency_code: "usd", amount: 100 }],
                    inventory_items: [
                      {
                        inventory_item_id: inventoryItem1.id,
                        required_quantity: 10,
                      },
                    ],
                  },
                  {
                    title: "variant 2",
                    prices: [{ currency_code: "usd", amount: 100 }],
                    inventory_items: [
                      {
                        inventory_item_id: inventoryItem1.id,
                        required_quantity: 5,
                      },
                    ],
                  },
                ],
              },
              adminHeaders
            )
          ).data.product

          const variant1 = product.variants[0]
          const variant2 = product.variants[1]

          await api.delete(
            `/admin/inventory-items/${inventoryItem1.id}`,
            adminHeaders
          )

          const updatedVariant1 = (
            await api.get(
              `/admin/products/${product.id}/variants/${variant1.id}?fields=inventory_items.inventory.*,inventory_items.*`,
              adminHeaders
            )
          ).data.variant

          expect(updatedVariant1.inventory_items).toHaveLength(0)

          const updatedVariant2 = (
            await api.get(
              `/admin/products/${product.id}/variants/${variant2.id}?fields=inventory_items.inventory.*,inventory_items.*`,
              adminHeaders
            )
          ).data.variant

          expect(updatedVariant2.inventory_items).toHaveLength(0)
        })
}
