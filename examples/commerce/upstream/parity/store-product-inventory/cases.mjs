import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,getContainer,product,product2,variant,inventoryItem1,inventoryItem2,
  location1,location2,salesChannel1,salesChannel2,publishableKey1}) {
        it("should handle inventory items and location levels correctly", async () => {
          const container = getContainer()
          const channelService = container.resolve("sales_channel")
          const locationService = container.resolve("stock_location")
          const inventoryService = container.resolve("inventory")
          const productService = container.resolve("product")
          const pubKeyService = container.resolve("api_key")
          const linkService = container.resolve("remoteLink")

          const [channelOne, channelTwo] =
            await channelService.createSalesChannels([
              { name: "Sales Channel 1" },
              { name: "Sales Channel 2" },
            ])

          const product = await productService.createProducts({
            status: "published",
            title: "my prod",
            options: [{ title: "color", values: ["green", "blue"] }],
            variants: [
              { title: "variant one", options: { color: "green" } },
              { title: "variant two", options: { color: "blue" } },
            ],
          })

          const [variantOne, variantTwo] = product.variants

          const [itemOne, itemTwo, itemThree] =
            await inventoryService.createInventoryItems([
              { sku: "sku-one" },
              { sku: "sku-two" },
              { sku: "sku-three" },
            ])

          const [locationOne, locationTwo] =
            await locationService.createStockLocations([
              { name: "Location One" },
              { name: "Location Two" },
            ])

          await inventoryService.createInventoryLevels([
            {
              location_id: locationOne.id,
              inventory_item_id: itemOne.id,
              stocked_quantity: 23,
            },
            {
              location_id: locationOne.id,
              inventory_item_id: itemTwo.id,
              stocked_quantity: 10,
            },
            {
              location_id: locationTwo.id,
              inventory_item_id: itemThree.id,
              stocked_quantity: 5,
            },
          ])

          const [pubKeyOne, pubKeyTwo] = await pubKeyService.createApiKeys([
            { title: "pub key one", type: "publishable", created_by: "me" },
            { title: "pub key two", type: "publishable", created_by: "me" },
          ])

          await linkService.create([
            {
              product: { product_id: product.id },
              sales_channel: { sales_channel_id: channelOne.id },
            },
            {
              product: { product_id: product.id },
              sales_channel: { sales_channel_id: channelTwo.id },
            },
            {
              product: { variant_id: variantOne.id },
              inventory: { inventory_item_id: itemOne.id },
            },
            {
              product: { variant_id: variantTwo.id },
              inventory: { inventory_item_id: itemTwo.id },
            },
            {
              product: { variant_id: variantTwo.id },
              inventory: { inventory_item_id: itemThree.id },
              data: { required_quantity: 2 },
            },
            {
              sales_channel: { sales_channel_id: channelOne.id },
              stock_location: { stock_location_id: locationOne.id },
            },
            {
              sales_channel: { sales_channel_id: channelTwo.id },
              stock_location: { stock_location_id: locationOne.id },
            },
            {
              sales_channel: { sales_channel_id: channelTwo.id },
              stock_location: { stock_location_id: locationTwo.id },
            },
            {
              api_key: { publishable_key_id: pubKeyOne.id },
              sales_channel: { sales_channel_id: channelOne.id },
            },
            {
              api_key: { publishable_key_id: pubKeyTwo.id },
              sales_channel: { sales_channel_id: channelTwo.id },
            },
          ])

          let response = await api.get(
            `/store/products?fields=+variants.inventory_quantity`,
            { headers: { "x-publishable-api-key": pubKeyOne.token } }
          )

          expect(response.status).toEqual(200)
          for (const variant of response.data.products
            .map((p) => p.variants)
            .flat()) {
            if (variant.id === variantOne.id) {
              expect(variant.inventory_quantity).toEqual(23)
            } else if (variant.id === variantTwo.id) {
              expect(variant.inventory_quantity).toEqual(0)
            } else {
              throw new Error("Unexpected variant")
            }
          }

          response = await api.get(
            `/store/products?fields=+variants.inventory_quantity`,
            { headers: { "x-publishable-api-key": pubKeyTwo.token } }
          )

          expect(response.status).toEqual(200)
          for (const variant of response.data.products
            .map((p) => p.variants)
            .flat()) {
            if (variant.id === variantOne.id) {
              expect(variant.inventory_quantity).toEqual(23)
            } else if (variant.id === variantTwo.id) {
              expect(variant.inventory_quantity).toEqual(2)
            } else {
              throw new Error("Unexpected variant")
            }
          }
        })
        it("should list all inventory items for a variant", async () => {
          let response = await api.get(
            `/store/products?sales_channel_id[]=${salesChannel1.id}&fields=variants.inventory_items.inventory.location_levels.*`,
            { headers: { "x-publishable-api-key": publishableKey1.token } }
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(2)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: product.id,
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    inventory_items: expect.arrayContaining([
                      expect.objectContaining({
                        inventory_item_id: inventoryItem1.id,
                      }),
                      expect.objectContaining({
                        inventory_item_id: inventoryItem2.id,
                      }),
                    ]),
                  }),
                ]),
              }),
            ])
          )
        })
        it("should only return location levels of stock locations linked to the requested sales channels", async () => {
          const location3 = (
            await api.post(
              `/admin/stock-locations`,
              { name: "test location 3" },
              adminHeaders
            )
          ).data.stock_location

          await api.post(
            `/admin/stock-locations/${location3.id}/sales-channels`,
            { add: [salesChannel2.id] },
            adminHeaders
          )

          await api.post(
            `/admin/inventory-items/${inventoryItem1.id}/location-levels`,
            { location_id: location3.id, stocked_quantity: 40 },
            adminHeaders
          )

          const fields =
            "id,variants.id,variants.inventory_items.inventory_item_id,variants.inventory_items.inventory.location_levels.*"
          const headers = {
            "x-publishable-api-key": publishableKey1.token,
          }

          const listResponse = await api.get(
            `/store/products?fields=${fields}`,
            { headers }
          )
          const retrieveResponse = await api.get(
            `/store/products/${product.id}?fields=${fields}`,
            { headers }
          )

          const listedProduct = listResponse.data.products.find(
            (p) => p.id === product.id
          )

          for (const returnedProduct of [
            listedProduct,
            retrieveResponse.data.product,
          ]) {
            const levelsByItem = Object.fromEntries(
              returnedProduct.variants
                .flatMap((v) => v.inventory_items)
                .map((item) => [
                  item.inventory_item_id,
                  item.inventory.location_levels,
                ])
            )

            expect(levelsByItem[inventoryItem1.id]).toEqual([
              expect.objectContaining({
                location_id: location1.id,
                stocked_quantity: 20,
              }),
            ])
            expect(levelsByItem[inventoryItem2.id]).toEqual([
              expect.objectContaining({
                location_id: location2.id,
                stocked_quantity: 30,
              }),
            ])
          }
        })
        it("should list all inventory items for a variant in a given sales channel passed as a query param AND when there are multiple sales channels associated with the publishable key", async () => {
          await api.post(
            `/admin/api-keys/${publishableKey1.id}/sales-channels`,
            { add: [salesChannel2.id] },
            adminHeaders
          )

          let response = await api.get(
            `/store/products?sales_channel_id[]=${salesChannel1.id}&fields=variants.inventory_items.inventory.location_levels.*`,
            { headers: { "x-publishable-api-key": publishableKey1.token } }
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(2)
          expect(response.data.products).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: product.id,
                variants: expect.arrayContaining([
                  expect.objectContaining({
                    inventory_items: expect.arrayContaining([
                      expect.objectContaining({
                        inventory_item_id: inventoryItem1.id,
                      }),
                      expect.objectContaining({
                        inventory_item_id: inventoryItem2.id,
                      }),
                    ]),
                  }),
                ]),
              }),
            ])
          )
        })
        it("should throw when multiple sales channels are passed as a query param AND there are multiple sales channels associated with the publishable key", async () => {
          await api.post(
            `/admin/api-keys/${publishableKey1.id}/sales-channels`,
            { add: [salesChannel2.id] },
            adminHeaders
          )

          let error = await api
            .get(
              `/store/products?sales_channel_id[]=${salesChannel1.id}&sales_channel_id[]=${salesChannel2.id}&fields=variants.inventory_quantity`,
              { headers: { "x-publishable-api-key": publishableKey1.token } }
            )
            .catch((e) => e)

          expect(error.response.status).toEqual(400)
          expect(error.response.data).toEqual({
            message:
              "Inventory availability cannot be calculated in the given context. Either provide a single sales channel id or configure a single sales channel in the publishable key",
            type: "invalid_data",
          })
        })
        it("should return inventory quantity when variant's manage_inventory is true", async () => {
          await api.post(
            `/admin/products/${product.id}/variants/${variant.id}/inventory-items`,
            { required_quantity: 20, inventory_item_id: inventoryItem1.id },
            adminHeaders
          )

          await api.post(
            `/admin/products/${product.id}/variants/${variant.id}/inventory-items`,
            { required_quantity: 20, inventory_item_id: inventoryItem2.id },
            adminHeaders
          )

          let response = await api.get(
            `/store/products?sales_channel_id[]=${salesChannel1.id}&fields=%2bvariants.inventory_quantity`,
            { headers: { "x-publishable-api-key": publishableKey1.token } }
          )

          const product1Res = response.data.products.find(
            (p) => p.id === product.id
          )

          const product2Res = response.data.products.find(
            (p) => p.id === product2.id
          )

          expect(response.status).toEqual(200)
          expect(response.data.count).toEqual(2)
          expect(product1Res).toEqual(
            expect.objectContaining({
              id: product.id,
              variants: expect.arrayContaining([
                expect.objectContaining({
                  inventory_quantity: 1,
                  manage_inventory: true,
                }),
              ]),
            })
          )
          expect(product2Res).toEqual(
            expect.objectContaining({
              id: product2.id,
              variants: expect.arrayContaining([
                expect.objectContaining({
                  manage_inventory: false,
                }),
              ]),
            })
          )
          expect(product2Res.variants[0].inventory_quantity).toEqual(undefined)
        })
}
