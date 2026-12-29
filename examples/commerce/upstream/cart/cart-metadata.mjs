import {it} from "node:test"
import {expect} from "expect"

export function cases({api,cart,storeHeaders,product}) {
        it("should update the correct line item when multiple items exist for the same variant with different metadata", async () => {
          // Add same variant with different metadata to create two separate line items
          await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 1,
              metadata: { engraving: "Hello" },
            },
            storeHeaders
          )

          let response = await api.get(`/store/carts/${cart.id}`, storeHeaders)

          // Cart should have 2 items: original (qty 1, no metadata) and new (qty 1, with metadata)
          expect(response.data.cart.items).toHaveLength(2)

          // Now add the same variant again with the engraving metadata — should update that specific item
          response = await api.post(
            `/store/carts/${cart.id}/line-items`,
            {
              variant_id: product.variants[0].id,
              quantity: 2,
              metadata: { engraving: "Hello" },
            },
            storeHeaders
          )

          expect(response.status).toEqual(200)
          // Should still be 2 items, not 3
          expect(response.data.cart.items).toHaveLength(2)
          expect(response.data.cart.items).toEqual(
            expect.arrayContaining([
              // Original item without metadata should remain qty 1
              expect.objectContaining({
                variant_id: product.variants[0].id,
                quantity: 1,
              }),
              // Metadata item should be updated to qty 3 (1 + 2)
              expect.objectContaining({
                variant_id: product.variants[0].id,
                quantity: 3,
                metadata: { engraving: "Hello" },
              }),
            ])
          )
        })
}
