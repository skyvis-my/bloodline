import {it} from "node:test"
import {expect} from "expect"

export function cases({api,storeHeaders,region,product,salesChannel}) {
      it("should persist provider data on cart line item tax lines", async () => {
        const cart = (
          await api.post(
            "/store/carts",
            {
              currency_code: "gbp",
              region_id: region.id,
              sales_channel_id: salesChannel.id,
              shipping_address: {
                address_1: "1 Oxford Street",
                city: "London",
                country_code: "GB",
                postal_code: "W1D 1AN",
              },
              items: [
                { variant_id: product.variants[0].id, quantity: 1 },
              ],
            },
            storeHeaders
          )
        ).data.cart

        const response = await api.post(
          `/store/carts/${cart.id}/taxes`,
          {},
          storeHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.cart.items[0].tax_lines).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              code: "GB_STD",
              rate: 20,
              provider_id: "tax-data-provider",
              data: {
                state_rate: 4.0,
                county_rate: 3.0,
                city_rate: 1.9,
              },
            }),
          ])
        )
      })
}
