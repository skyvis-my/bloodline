import {it} from "node:test"
import {expect} from "expect"

export function cases({api,cart,product,storeHeadersWithCustomer}) {
          it("should add price from price list associated to a customer group when customer rules match", async () => {
            const transferredCart = (
              await api.post(
                `/store/carts/${cart.id}/customer`,
                {},
                storeHeadersWithCustomer
              )
            ).data.cart

            expect(transferredCart).toEqual(
              expect.objectContaining({
                id: cart.id,
                items: expect.arrayContaining([
                  expect.objectContaining({
                    unit_price: 200,
                    compare_at_unit_price: 1500,
                    is_tax_inclusive: true,
                    quantity: 1,
                  }),
                ]),
              })
            )

            const response = await api.post(
              `/store/carts/${cart.id}/line-items`,
              {
                variant_id: product.variants[0].id,
                quantity: 1,
              },
              storeHeadersWithCustomer
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart).toEqual(
              expect.objectContaining({
                id: cart.id,
                currency_code: "usd",
                items: expect.arrayContaining([
                  expect.objectContaining({
                    unit_price: 200,
                    compare_at_unit_price: 1500,
                    is_tax_inclusive: true,
                    quantity: 2,
                  }),
                ]),
              })
            )
          })
}
