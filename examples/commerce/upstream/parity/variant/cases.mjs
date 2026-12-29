import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,baseProduct,shippingProfile,inventoryItem,inventoryProduct,inventoryVariant1,inventoryVariant2,inventoryVariant3,inventoryItemToCreate,inventoryItemToUpdate,inventoryItemToDelete,getProductFixture}) {
      it("should return the variants related to the requested product", async () => {
        const res = await api
          .get(`/admin/products/${baseProduct.id}/variants`, adminHeaders)
          .catch((err) => {
            console.log(err)
          })

        expect(res.status).toEqual(200)
        expect(res.data.variants.length).toBe(1)
        expect(res.data.variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: baseProduct.variants[0].id,
              product_id: baseProduct.id,
            }),
          ])
        )
      })
      it("should allow searching of variants", async () => {
        const newProduct = (
          await api.post(
            "/admin/products",
            getProductFixture({
              variants: [
                { title: "First variant", prices: [] },
                { title: "Second variant", prices: [] },
              ],
              shipping_profile_id: shippingProfile.id,
            }),
            adminHeaders
          )
        ).data.product

        const res = await api
          .get(
            `/admin/products/${newProduct.id}/variants?q=first`,
            adminHeaders
          )
          .catch((err) => {
            console.log(err)
          })

        expect(res.status).toEqual(200)
        expect(res.data.variants).toHaveLength(1)
        expect(res.data.variants).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              title: "First variant",
              product_id: newProduct.id,
            }),
          ])
        )
      })
      it("successfully updates a variant's default prices by changing an existing price (currency_code)", async () => {
        const data = {
          prices: [
            {
              currency_code: "usd",
              amount: 1500,
              rules: {
                region_id: "na",
              },
            },
          ],
        }

        const response = await api.post(
          `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}`,
          data,
          adminHeaders
        )

        expect(
          baseProduct.variants[0].prices.find((p) => p.currency_code === "usd")
            .amount
        ).toEqual(100)

        expect(response.status).toEqual(200)
        expect(response.data).toEqual({
          product: expect.objectContaining({
            id: baseProduct.id,
            variants: expect.arrayContaining([
              expect.objectContaining({
                id: baseProduct.variants[0].id,
                prices: expect.arrayContaining([
                  expect.objectContaining({
                    amount: 1500,
                    currency_code: "usd",
                    rules: { region_id: "na" },
                  }),
                ]),
              }),
            ]),
          }),
        })
      })
      it("successfully updates a variant's prices by adding a new price", async () => {
        const usdPrice = baseProduct.variants[0].prices.find(
          (p) => p.currency_code === "usd"
        )
        const data = {
          title: "Test variant prices",
          prices: [
            {
              id: usdPrice.id,
              currency_code: "usd",
              amount: 100,
            },
            {
              currency_code: "eur",
              amount: 4500,
            },
          ],
        }

        const response = await api.post(
          `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}`,
          data,
          adminHeaders
        )

        expect(response.status).toEqual(200)

        expect(response.data).toEqual(
          expect.objectContaining({
            product: expect.objectContaining({
              id: baseProduct.id,
              variants: expect.arrayContaining([
                expect.objectContaining({
                  id: baseProduct.variants[0].id,
                  prices: expect.arrayContaining([
                    expect.objectContaining({
                      amount: 100,
                      currency_code: "usd",
                      id: usdPrice.id,
                    }),
                    expect.objectContaining({
                      amount: 4500,
                      currency_code: "eur",
                    }),
                  ]),
                }),
              ]),
            }),
          })
        )
      })
      it("successfully updates a variant's prices by deleting a price and adding another price", async () => {
        const data = {
          prices: [
            {
              currency_code: "dkk",
              amount: 8000,
            },
            {
              currency_code: "eur",
              amount: 900,
            },
          ],
        }

        const response = await api
          .post(
            `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}`,
            data,
            adminHeaders
          )
          .catch((err) => {
            console.log(err)
          })

        expect(response.status).toEqual(200)

        const variant = response.data.product.variants[0]
        expect(variant.prices.length).toEqual(2)

        expect(variant.prices).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              amount: 8000,
              currency_code: "dkk",
            }),
            expect.objectContaining({
              amount: 900,
              currency_code: "eur",
            }),
          ])
        )
      })
      it("create a product variant with prices (regional and currency)", async () => {
        const payload = {
          title: "Created variant",
          sku: "new-sku",
          ean: "new-ean",
          upc: "new-upc",
          barcode: "new-barcode",
          prices: [
            {
              currency_code: "usd",
              amount: 100,
            },
            {
              currency_code: "eur",
              amount: 200,
            },
          ],
        }

        const res = await api
          .post(
            `/admin/products/${baseProduct.id}/variants`,
            payload,
            adminHeaders
          )
          .catch((err) => console.log(err))

        const insertedVariant = res.data.product.variants.find(
          (v) => v.sku === "new-sku"
        )

        expect(res.status).toEqual(200)

        expect(insertedVariant.prices).toHaveLength(2)
        expect(insertedVariant.prices).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              currency_code: "usd",
              amount: 100,
              variant_id: insertedVariant.id,
            }),
            expect.objectContaining({
              currency_code: "eur",
              amount: 200,
              variant_id: insertedVariant.id,
            }),
          ])
        )
      })
      it("should update variant to manage_inventory false and unlink inventory items", async () => {
        const inventoryItem1 = (
          await api.post(
            `/admin/inventory-items`,
            { sku: "inventory-item-variant-1" },
            adminHeaders
          )
        ).data.inventory_item

        const inventoryItem2 = (
          await api.post(
            `/admin/inventory-items`,
            { sku: "inventory-item-variant-2" },
            adminHeaders
          )
        ).data.inventory_item

        const createPayload = {
          title: "Test product for variant update",
          handle: "test-product-variant-update",
          options: [{ title: "size", values: ["large"] }],
          shipping_profile_id: shippingProfile.id,
          variants: [
            {
              title: "Variant with inventory",
              prices: [{ currency_code: "usd", amount: 100 }],
              manage_inventory: true,
              options: { size: "large" },
              inventory_items: [
                {
                  inventory_item_id: inventoryItem1.id,
                  required_quantity: 5,
                },
                {
                  inventory_item_id: inventoryItem2.id,
                  required_quantity: 10,
                },
              ],
            },
          ],
        }

        const createdProduct = (
          await api.post("/admin/products", createPayload, {
            ...adminHeaders,
            params: {
              fields:
                "+variants.inventory_items.*,+variants.inventory_items.inventory.*",
            },
          })
        ).data.product

        const variantWithInventory = createdProduct.variants[0]

        expect(variantWithInventory.manage_inventory).toBe(true)
        expect(variantWithInventory.inventory_items).toHaveLength(2)
        expect(variantWithInventory.inventory_items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              inventory_item_id: inventoryItem1.id,
              required_quantity: 5,
            }),
            expect.objectContaining({
              inventory_item_id: inventoryItem2.id,
              required_quantity: 10,
            }),
          ])
        )

        const updatePayload = {
          manage_inventory: false,
        }

        const updatedProduct = (
          await api.post(
            `/admin/products/${createdProduct.id}/variants/${variantWithInventory.id}`,
            updatePayload,
            {
              ...adminHeaders,
              params: {
                fields:
                  "+variants.inventory_items.*,+variants.inventory_items.inventory.*",
              },
            }
          )
        ).data.product

        const updatedVariant = updatedProduct.variants.find(
          (v) => v.id === variantWithInventory.id
        )

        expect(updatedVariant.manage_inventory).toBe(false)

        expect(updatedVariant.inventory_items).toHaveLength(0)
        expect(updatedVariant.inventory_items).toEqual([])

        const inventoryItem1Response = await api.get(
          `/admin/inventory-items/${inventoryItem1.id}`,
          adminHeaders
        )
        const inventoryItem2Response = await api.get(
          `/admin/inventory-items/${inventoryItem2.id}`,
          adminHeaders
        )

        expect(inventoryItem1Response.status).toEqual(200)
        expect(inventoryItem2Response.status).toEqual(200)
        expect(inventoryItem1Response.data.inventory_item.id).toBe(
          inventoryItem1.id
        )
        expect(inventoryItem2Response.data.inventory_item.id).toBe(
          inventoryItem2.id
        )
      })
      it("should create an inventory item and link it when manage_inventory is enabled on an existing variant", async () => {
        const createdProduct = (
          await api.post(
            "/admin/products",
            {
              title: "Test product for enabling manage inventory",
              handle: "test-product-enable-manage-inventory",
              options: [{ title: "size", values: ["large"] }],
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Variant without inventory",
                  sku: "variant-enable-manage-inventory",
                  prices: [{ currency_code: "usd", amount: 100 }],
                  manage_inventory: false,
                  options: { size: "large" },
                },
              ],
            },
            {
              ...adminHeaders,
              params: {
                fields:
                  "+variants.inventory_items.*,+variants.inventory_items.inventory.*",
              },
            }
          )
        ).data.product

        const variant = createdProduct.variants[0]

        expect(variant.manage_inventory).toBe(false)
        expect(variant.inventory_items).toHaveLength(0)

        const updatedProduct = (
          await api.post(
            `/admin/products/${createdProduct.id}/variants/${variant.id}`,
            { manage_inventory: true },
            {
              ...adminHeaders,
              params: {
                fields:
                  "+variants.inventory_items.*,+variants.inventory_items.inventory.*",
              },
            }
          )
        ).data.product

        const updatedVariant = updatedProduct.variants.find(
          (v) => v.id === variant.id
        )

        expect(updatedVariant.manage_inventory).toBe(true)
        expect(updatedVariant.inventory_items).toHaveLength(1)
        expect(updatedVariant.inventory_items[0]).toEqual(
          expect.objectContaining({
            required_quantity: 1,
            inventory: expect.objectContaining({
              sku: "variant-enable-manage-inventory",
              title: "Variant without inventory",
              requires_shipping: true,
            }),
          })
        )
      })
      it("should not create a second inventory item when manage_inventory is enabled again", async () => {
        const createdProduct = (
          await api.post(
            "/admin/products",
            {
              title: "Test product for idempotent manage inventory",
              handle: "test-product-idempotent-manage-inventory",
              options: [{ title: "size", values: ["large"] }],
              shipping_profile_id: shippingProfile.id,
              variants: [
                {
                  title: "Variant toggled twice",
                  sku: "variant-idempotent-manage-inventory",
                  prices: [{ currency_code: "usd", amount: 100 }],
                  manage_inventory: false,
                  options: { size: "large" },
                },
              ],
            },
            adminHeaders
          )
        ).data.product

        const variant = createdProduct.variants[0]

        await api.post(
          `/admin/products/${createdProduct.id}/variants/${variant.id}`,
          { manage_inventory: true },
          adminHeaders
        )

        const updatedProduct = (
          await api.post(
            `/admin/products/${createdProduct.id}/variants/${variant.id}`,
            { manage_inventory: true },
            {
              ...adminHeaders,
              params: {
                fields:
                  "+variants.inventory_items.*,+variants.inventory_items.inventory.*",
              },
            }
          )
        ).data.product

        const updatedVariant = updatedProduct.variants.find(
          (v) => v.id === variant.id
        )

        expect(updatedVariant.manage_inventory).toBe(true)
        expect(updatedVariant.inventory_items).toHaveLength(1)
      })
      it("should throw an error when required attributes are not passed", async () => {
        const { response } = await api
          .post(
            `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}/inventory-items`,
            {},
            adminHeaders
          )
          .catch((e) => e)

        expect(response.status).toEqual(400)
        expect(response.data).toEqual({
          type: "invalid_data",
          message:
            "Invalid request: Field 'required_quantity' is required; Field 'inventory_item_id' is required",
        })
      })
      it("successfully adds inventory item to a variant", async () => {
        const inventoryItem = (
          await api.post(
            `/admin/inventory-items`,
            { sku: "12345" },
            adminHeaders
          )
        ).data.inventory_item

        const res = await api.post(
          `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}/inventory-items?fields=inventory_items.inventory.*,inventory_items.*`,
          {
            inventory_item_id: inventoryItem.id,
            required_quantity: 5,
          },
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.variant.inventory_items).toHaveLength(2)
        expect(res.data.variant.inventory_items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              required_quantity: 5,
              inventory_item_id: inventoryItem.id,
            }),
          ])
        )
      })
      it("successfully adds inventory item to a variant with a fractional required quantity", async () => {
        const inventoryItem = (
          await api.post(
            `/admin/inventory-items`,
            { sku: "fractional-sku" },
            adminHeaders
          )
        ).data.inventory_item

        const res = await api.post(
          `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}/inventory-items?fields=inventory_items.inventory.*,inventory_items.*`,
          {
            inventory_item_id: inventoryItem.id,
            required_quantity: 0.25,
          },
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.variant.inventory_items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              required_quantity: 0.25,
              inventory_item_id: inventoryItem.id,
            }),
          ])
        )
      })
      it("should throw an error when required attributes are not passed", async () => {
        const { response } = await api
          .post(
            `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}/inventory-items/${inventoryItem.id}`,
            {},
            adminHeaders
          )
          .catch((e) => e)

        expect(response.status).toEqual(400)
        expect(response.data).toEqual({
          type: "invalid_data",
          message: "Invalid request: Field 'required_quantity' is required",
        })
      })
      it("successfully updates an inventory item link to a variant", async () => {
        const res = await api.post(
          `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}/inventory-items/${inventoryItem.id}?fields=inventory_items.inventory.*,inventory_items.*`,
          { required_quantity: 10 },
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.variant.inventory_items).toHaveLength(2)
        expect(res.data.variant.inventory_items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              required_quantity: 10,
              inventory_item_id: inventoryItem.id,
            }),
          ])
        )
      })
      it("successfully deletes an inventory item link from a variant", async () => {
        await api.post(
          `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}/inventory-items`,
          { inventory_item_id: inventoryItem.id, required_quantity: 5 },
          adminHeaders
        )

        const res = await api.delete(
          `/admin/products/${baseProduct.id}/variants/${baseProduct.variants[0].id}/inventory-items/${inventoryItem.id}?fields=inventory_items.inventory.*,inventory_items.*`,
          adminHeaders
        )

        expect(res.status).toEqual(200)
        expect(res.data.parent.inventory_items).toHaveLength(1)
        expect(res.data.parent.inventory_items[0].id).not.toBe(inventoryItem.id)
      })
      it("successfully creates, updates and deletes an inventory item link from a variant", async () => {
        const res = await api.post(
          `/admin/products/${inventoryProduct.id}/variants/inventory-items/batch`,
          {
            create: [
              {
                required_quantity: 15,
                inventory_item_id: inventoryItemToCreate.id,
                variant_id: inventoryVariant3.id,
              },
            ],
            update: [
              {
                required_quantity: 25,
                inventory_item_id: inventoryItemToUpdate.id,
                variant_id: inventoryVariant1.id,
              },
            ],
            delete: [
              {
                inventory_item_id: inventoryItemToDelete.id,
                variant_id: inventoryVariant2.id,
              },
            ],
          },
          adminHeaders
        )

        expect(res.status).toEqual(200)

        const createdLinkVariant = (
          await api.get(
            `/admin/products/${inventoryProduct.id}/variants/${inventoryVariant3.id}?fields=inventory_items.inventory.*,inventory_items.*`,
            adminHeaders
          )
        ).data.variant

        expect(createdLinkVariant.inventory_items).toHaveLength(2)
        expect(createdLinkVariant.inventory_items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              required_quantity: 15,
              inventory_item_id: inventoryItemToCreate.id,
            }),
          ])
        )

        const updatedLinkVariant = (
          await api.get(
            `/admin/products/${inventoryProduct.id}/variants/${inventoryVariant1.id}?fields=inventory_items.inventory.*,inventory_items.*`,
            adminHeaders
          )
        ).data.variant

        expect(updatedLinkVariant.inventory_items).toHaveLength(2)
        expect(updatedLinkVariant.inventory_items).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              required_quantity: 25,
              inventory_item_id: inventoryItemToUpdate.id,
            }),
          ])
        )

        const deletedLinkVariant = (
          await api.get(
            `/admin/products/${inventoryProduct.id}/variants/${inventoryVariant2.id}?fields=inventory_items.inventory.*,inventory_items.*`,
            adminHeaders
          )
        ).data.variant

        expect(deletedLinkVariant.inventory_items).toHaveLength(1)
        expect(deletedLinkVariant.inventory_items[0].id).not.toEqual(
          inventoryItemToDelete.id
        )
      })
}
