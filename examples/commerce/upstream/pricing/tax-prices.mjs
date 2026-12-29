import {it} from "node:test"
import {expect} from "expect"

export function cases({api,tieredCart,tieredVariantId,storeHeaders}) {
          it("should update is_tax_inclusive of a merged line item with its new price", async () => {
            let response = await api.post(
              `/store/carts/${tieredCart.id}/line-items`,
              { variant_id: tieredVariantId, quantity: 1 },
              storeHeaders
            )

            expect(response.data.cart.items[0]).toEqual(
              expect.objectContaining({
                quantity: 1,
                unit_price: 4000,
                is_tax_inclusive: true,
              })
            )

            response = await api.post(
              `/store/carts/${tieredCart.id}/line-items`,
              { variant_id: tieredVariantId, quantity: 2 },
              storeHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart.items).toHaveLength(1)
            expect(response.data.cart.items[0]).toEqual(
              expect.objectContaining({
                quantity: 3,
                unit_price: 3000,
                is_tax_inclusive: false,
              })
            )
          })
          it("should update is_tax_inclusive of a line item with its new price when its quantity is updated", async () => {
            const itemId = (
              await api.post(
                `/store/carts/${tieredCart.id}/line-items`,
                { variant_id: tieredVariantId, quantity: 1 },
                storeHeaders
              )
            ).data.cart.items[0].id

            let response = await api.post(
              `/store/carts/${tieredCart.id}/line-items/${itemId}`,
              { quantity: 3 },
              storeHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart.items[0]).toEqual(
              expect.objectContaining({
                quantity: 3,
                unit_price: 3000,
                is_tax_inclusive: false,
              })
            )

            response = await api.post(
              `/store/carts/${tieredCart.id}/line-items/${itemId}`,
              { quantity: 1 },
              storeHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart.items[0]).toEqual(
              expect.objectContaining({
                quantity: 1,
                unit_price: 4000,
                is_tax_inclusive: true,
              })
            )
          })
}
