// Lane p05_product (admin), pinned verbatim from
// integration-tests/http/__tests__/product/admin/variant.spec.ts at
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9. The variant list/search bodies and the inventory-item
// link add/update/delete bodies are kept; the linked-item and base-product beforeEach bodies are
// not test bodies, so the runner recreates them over Admin HTTP from the pinned fixture.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,baseProduct,inventoryItem,shippingProfile,getProductFixture}) {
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
}
