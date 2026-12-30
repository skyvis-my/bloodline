import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,storeHeaders,storeHeadersWithCustomer,region,otherRegion,
  noAutomaticRegion,shippingAddressData,salesChannel,shippingProfile,product,customer,cart}) {
  const ProductStatus = {PUBLISHED:"published"}
        it("should throw when the shipping address country is not within the region", async () => {
          const response = await api
            .post(
              `/store/carts`,
              {
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                shipping_address: {
                  ...shippingAddressData,
                  country_code: "dk",
                },
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
              },
              storeHeaders
            )
            .catch((e) => e.response)

          expect(response.status).toEqual(400)
          expect(response.data.message).toEqual(
            `Country with code dk is not within region ${region.name}`
          )
        })
        it("should reject a currency_code that does not match the region's currency", async () => {
          const multiCurrencyProduct = (
            await api.post(
              `/admin/products`,
              {
                title: "Multi-currency product",
                status: ProductStatus.PUBLISHED,
                shipping_profile_id: shippingProfile.id,
                options: [{ title: "Size", values: ["S"] }],
                variants: [
                  {
                    title: "S",
                    sku: "MULTI-CURRENCY-S",
                    options: { Size: "S" },
                    manage_inventory: false,
                    prices: [
                      { amount: 1500, currency_code: "usd" },
                      { amount: 1000, currency_code: "eur" },
                    ],
                  },
                ],
              },
              adminHeaders
            )
          ).data.product

          const response = await api
            .post(
              `/store/carts`,
              {
                currency_code: "eur",
                sales_channel_id: salesChannel.id,
                region_id: region.id, // US region -> usd
                items: [
                  {
                    variant_id: multiCurrencyProduct.variants[0].id,
                    quantity: 1,
                  },
                ],
              },
              storeHeaders
            )
            .catch((e) => e)

          expect(response.response.status).toEqual(400)
          expect(response.response.data.message).toContain(
            "does not match the region's currency code"
          )
        })
          it("should apply customer group prices when an authenticated customer creates a cart", async () => {
            const response = await api.post(
              `/store/carts`,
              {
                email: customer.email,
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
              },
              storeHeadersWithCustomer
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart).toEqual(
              expect.objectContaining({
                customer_id: customer.id,
                items: [expect.objectContaining({ unit_price: 200 })],
              })
            )
          })
          it("should not resolve a registered customer from the email when creating a cart without authentication", async () => {
            const response = await api.post(
              `/store/carts`,
              {
                email: customer.email,
                currency_code: "usd",
                sales_channel_id: salesChannel.id,
                region_id: region.id,
                items: [{ variant_id: product.variants[0].id, quantity: 1 }],
              },
              storeHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart.customer_id).not.toEqual(customer.id)
            expect(response.data.cart).toEqual(
              expect.objectContaining({
                email: customer.email,
                customer: expect.objectContaining({
                  email: customer.email,
                  groups: [],
                }),
                items: [expect.objectContaining({ unit_price: 1500 })],
              })
            )
          })
          it("should not resolve a registered customer from the email when updating a cart without authentication", async () => {
            const created = (
              await api.post(
                `/store/carts`,
                {
                  currency_code: "usd",
                  sales_channel_id: salesChannel.id,
                  region_id: region.id,
                  items: [{ variant_id: product.variants[0].id, quantity: 1 }],
                },
                storeHeaders
              )
            ).data.cart

            const response = await api.post(
              `/store/carts/${created.id}`,
              { email: customer.email },
              storeHeaders
            )

            expect(response.status).toEqual(200)
            expect(response.data.cart.customer_id).not.toEqual(customer.id)
            expect(response.data.cart).toEqual(
              expect.objectContaining({
                email: customer.email,
                customer: expect.objectContaining({
                  email: customer.email,
                  groups: [],
                }),
                items: [expect.objectContaining({ unit_price: 1500 })],
              })
            )
          })
        it("should update prices when region is changed", async () => {
          let updated = await api.post(
            `/store/carts/${cart.id}/line-items`,
            { variant_id: product.variants[0].id, quantity: 1 },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              currency_code: "usd",
              items: [
                expect.objectContaining({
                  unit_price: 1500,
                  quantity: 2,
                }),
              ],
            })
          )

          updated = await api.post(
            `/store/carts/${cart.id}`,
            { region_id: otherRegion.id },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              currency_code: "dkk",
              items: [
                expect.objectContaining({
                  unit_price: 1300,
                  quantity: 2,
                }),
              ],
            })
          )

          updated = await api.post(
            `/store/carts/${cart.id}/line-items`,
            { variant_id: product.variants[0].id, quantity: 1 },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              currency_code: "dkk",
              items: [
                expect.objectContaining({
                  unit_price: 1300,
                  quantity: 3,
                }),
              ],
            })
          )
        })
        it("should update region + set shipping address country code to dk when region has only one country", async () => {
          const updated = await api.post(
            `/store/carts/${cart.id}`,
            {
              region_id: otherRegion.id,
            },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              currency_code: "dkk",
              region: expect.objectContaining({
                id: otherRegion.id,
                currency_code: "dkk",
                countries: [expect.objectContaining({ iso_2: "dk" })],
              }),
              shipping_address: expect.objectContaining({
                country_code: "dk",
              }),
            })
          )
        })
        it("should update region + set shipping address to null when region has more than one country", async () => {
          const regionWithMultipleCountries = (
            await api.post(
              "/admin/regions",
              {
                payment_providers: ["pp_system_default"],
                name: "dks",
                currency_code: "dkk",
                countries: ["ae", "no"],
              },
              adminHeaders
            )
          ).data.region

          const updated = await api.post(
            `/store/carts/${cart.id}`,
            { region_id: regionWithMultipleCountries.id },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              currency_code: "dkk",
              region: expect.objectContaining({
                currency_code: "dkk",
                countries: expect.arrayContaining([
                  expect.objectContaining({ iso_2: "ae" }),
                  expect.objectContaining({ iso_2: "no" }),
                ]),
              }),
              shipping_address: null,
            })
          )
        })
        it("should update region and shipping address when country code is within region", async () => {
          const updated = await api.post(
            `/store/carts/${cart.id}`,
            {
              region_id: region.id,
              shipping_address: {
                country_code: "us",
              },
            },
            storeHeaders
          )

          expect(updated.status).toEqual(200)
          expect(updated.data.cart).toEqual(
            expect.objectContaining({
              id: cart.id,
              region: expect.objectContaining({
                id: region.id,
                countries: [expect.objectContaining({ iso_2: "us" })],
              }),
              shipping_address: expect.objectContaining({
                country_code: "us",
              }),
            })
          )
        })
        it("should accept an upper-case shipping address country code within the region", async () => {
          const updated = (
            await api.post(
              `/store/carts/${cart.id}`,
              { shipping_address: { country_code: "US" } },
              storeHeaders
            )
          ).data.cart

          expect(updated.shipping_address.country_code).toEqual("us")
        })
        it("should accept any shipping address country code when the region has no countries", async () => {
          const updated = (
            await api.post(
              `/store/carts/${cart.id}`,
              {
                region_id: noAutomaticRegion.id,
                shipping_address: { country_code: "dk" },
              },
              storeHeaders
            )
          ).data.cart

          expect(updated.region_id).toEqual(noAutomaticRegion.id)
          expect(updated.shipping_address.country_code).toEqual("dk")
        })
        it("should throw when updating shipping address country code when country is not within region", async () => {
          const errResponse = await api
            .post(
              `/store/carts/${cart.id}`,
              {
                shipping_address: {
                  country_code: "dk",
                },
              },
              storeHeaders
            )
            .catch((e) => e)

          expect(errResponse.response.status).toEqual(400)
          expect(errResponse.response.data.message).toEqual(
            `Country with code dk is not within region ${region.name}`
          )
        })
        it("should throw when updating region and shipping address, but shipping address country code is not within region", async () => {
          const errResponse = await api
            .post(
              `/store/carts/${cart.id}`,
              {
                region_id: region.id,
                shipping_address: {
                  country_code: "dk",
                },
              },
              storeHeaders
            )
            .catch((e) => e)

          expect(errResponse.response.status).toEqual(400)
          expect(errResponse.response.data.message).toEqual(
            `Country with code dk is not within region ${region.name}`
          )
        })
}
