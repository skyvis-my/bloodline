import {it} from "node:test"
import {expect} from "expect"

export function cases({api,tieredCart,tieredVariantId,storeHeaders}) {
          it("should re-calculate the price of a merged line item based on the resulting quantity", async () => {
            let response

            for (let i = 0; i < 3; i++) {
              response = await api.post(
                `/store/carts/${tieredCart.id}/line-items`,
                {
                  variant_id: tieredVariantId,
                  quantity: 1,
                },
                storeHeaders
              )

              expect(response.status).toEqual(200)
            }

            expect(response.data.cart.items).toHaveLength(1)
            expect(response.data.cart.items[0]).toEqual(
              expect.objectContaining({
                variant_id: tieredVariantId,
                quantity: 3,
                unit_price: 3799,
                compare_at_unit_price: 4000,
              })
            )
          })
          it("should set compare_at_unit_price when a line item's quantity is updated", async () => {
            const itemId = (
              await api.post(
                `/store/carts/${tieredCart.id}/line-items`,
                {
                  variant_id: tieredVariantId,
                  quantity: 1,
                },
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
                unit_price: 3799,
                compare_at_unit_price: 4000,
              })
            )

            // Dropping back below the first tier resets the compare-at price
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
                compare_at_unit_price: null,
              })
            )
          })
}
