import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,region1,product1,customerGroup1,pricelist1,pricelist1Prices,pricelist2,getPricelistFixture}) {
        it("creates a price list", async () => {
          const payload = getPricelistFixture({
            title: "VIP Summer sale",
            description:
              "Summer sale for VIP customers. 25% off selected items.",
            rules: {
              "customer.groups.id": [customerGroup1.id],
            },
            prices: [
              {
                amount: 85,
                currency_code: "usd",
                variant_id: product1.variants[0].id,
              },
              {
                amount: 105,
                currency_code: region1.currency_code,
                rules: {
                  region_id: region1.id,
                },
                variant_id: product1.variants[0].id,
              },
            ],
          })

          const response = await api.post(
            "/admin/price-lists?fields=prices.*,prices.price_set.*,prices.price_set.variant.*",
            payload,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_list).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              title: "VIP Summer sale",
              description:
                "Summer sale for VIP customers. 25% off selected items.",
              type: "sale",
              status: "active",
              starts_at: "2022-07-01T00:00:00.000Z",
              ends_at: "2022-07-31T00:00:00.000Z",
              rules: {
                "customer.groups.id": [expect.stringContaining("cusgroup_")],
              },
              prices: [
                expect.objectContaining({
                  id: expect.any(String),
                  amount: 85,
                  currency_code: "usd",
                  variant_id: product1.variants[0].id,
                }),
                expect.objectContaining({
                  id: expect.any(String),
                  amount: 105,
                  currency_code: region1.currency_code,
                  variant_id: product1.variants[0].id,
                }),
              ],
            })
          )
        })
        it("returns a price list by :id", async () => {
          const response = await api.get(
            `/admin/price-lists/${pricelist1.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_list).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              title: pricelist1.title,
              description: pricelist1.description,
              type: pricelist1.type,
              status: pricelist1.status,
              starts_at: pricelist1.starts_at,
              ends_at: pricelist1.ends_at,
              created_at: expect.any(String),
              updated_at: expect.any(String),
            })
          )
          // BREAKING: Prices are not returned as part of the price list if not specified in fields
          expect(response.data.price_list).not.toHaveProperty("prices")
        })
        it("returns a list of price lists", async () => {
          const response = await api.get("/admin/price-lists", adminHeaders)

          expect(response.status).toEqual(200)
          expect(response.data.price_lists).toHaveLength(2)
          expect(response.data.price_lists).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: pricelist1.id,
              }),
              expect.objectContaining({
                id: pricelist2.id,
              }),
            ])
          )
        })
        it("given a search query, returns matching results by name", async () => {
          const response = await api.get(
            "/admin/price-lists?q=new",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_lists).toEqual([
            expect.objectContaining({
              title: pricelist1.title,
            }),
          ])
          expect(response.data.count).toEqual(1)
        })
        it("given a search query, returns matching results by description", async () => {
          const response = await api.get(
            "/admin/price-lists?q=50%",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_lists).toEqual([
            expect.objectContaining({
              id: pricelist2.id,
            }),
          ])
          expect(response.data.count).toEqual(1)
        })
        it("given a search query, returns empty list when does not exist", async () => {
          const response = await api.get(
            "/admin/price-lists?q=blablabla",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_lists).toEqual([])
          expect(response.data.count).toEqual(0)
        })
        it("given a search query and a status filter not matching any price list, returns an empty set", async () => {
          const response = await api.get(
            "/admin/price-lists?q=new&status[]=draft",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_lists).toEqual([])
          expect(response.data.count).toEqual(0)
        })
        it("given a search query and a status filter matching a price list, returns a price list", async () => {
          const response = await api.get(
            "/admin/price-lists?q=new&status[]=active",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_lists).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                title: "New sale",
                status: "active",
              }),
            ])
          )
          expect(response.data.count).toEqual(1)
        })
        it("removes configuration with update", async () => {
          const updateResult = await api.post(
            `/admin/price-lists/${pricelist1.id}`,
            { ends_at: null, starts_at: null, rules: {} },
            adminHeaders
          )
          expect(updateResult.status).toEqual(200)
          expect(updateResult.data.price_list.starts_at).toBeFalsy()
          expect(updateResult.data.price_list.ends_at).toBeFalsy()
          expect(updateResult.data.price_list.rules).toEqual({})
        })
        it("updates a price list", async () => {
          const payload = {
            title: "Loyalty Reward - Winter Sale",
            description: "Winter sale for our most loyal customers",
            type: "sale",
            status: "draft",
            starts_at: "2022-09-01T00:00:00.000Z",
            ends_at: "2022-12-31T00:00:00.000Z",
            rules: {
              "customer.groups.id": [customerGroup1.id],
            },
          }

          const response = await api.post(
            `/admin/price-lists/${pricelist1.id}`,
            payload,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.price_list).toEqual(
            expect.objectContaining({
              id: pricelist1.id,
              title: "Loyalty Reward - Winter Sale",
              description: "Winter sale for our most loyal customers",
              type: "sale",
              status: "draft",
              starts_at: "2022-09-01T00:00:00.000Z",
              ends_at: "2022-12-31T00:00:00.000Z",
              rules: {
                "customer.groups.id": [customerGroup1.id],
              },
              created_at: expect.any(String),
              updated_at: expect.any(String),
            })
          )
        })
        it("updates the amount and currency of a price in the price list", async () => {
          const priceToUpdate = pricelist1Prices.find((p) => p.amount === 80)
          const payload = {
            // BREAKING: Updates of prices happen through the batch endpoint, and doing it through the price list update endpoint is no longer supported
            update: [
              {
                id: priceToUpdate.id,
                amount: 250,
                currency_code: "eur",
                variant_id: product1.variants[0].id,
              },
            ],
          }

          await api.post(
            `/admin/price-lists/${pricelist1.id}/prices/batch`,
            payload,
            adminHeaders
          )
          const response = await api.get(
            `/admin/price-lists/${pricelist1.id}/prices`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.prices).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                amount: 100,
                currency_code: "usd",
                id: expect.any(String),
                max_quantity: 100,
                min_quantity: 1,
              }),
              expect.objectContaining({
                amount: 250,
                currency_code: "eur",
                id: expect.any(String),
                max_quantity: 500,
                min_quantity: 101,
              }),
            ])
          )
        })
        it("Adds a batch of new prices to a price list without overriding existing prices", async () => {
          // BREAKING: The payload of the batch request changed
          const payload = {
            create: [
              {
                amount: 45,
                currency_code: "usd",
                variant_id: product1.variants[0].id,
                min_quantity: 1001,
                max_quantity: 2000,
              },
              {
                amount: 35,
                currency_code: "usd",
                variant_id: product1.variants[0].id,
                min_quantity: 2001,
                max_quantity: 3000,
              },
              {
                amount: 25,
                currency_code: "usd",
                variant_id: product1.variants[0].id,
                min_quantity: 3001,
                max_quantity: 4000,
              },
            ],
          }

          await api.post(
            `/admin/price-lists/${pricelist1.id}/prices/batch`,
            payload,
            adminHeaders
          )
          const response = await api.get(
            `/admin/price-lists/${pricelist1.id}/prices`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.prices.length).toEqual(5)
          expect(response.data.prices).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                amount: 100,
                currency_code: "usd",
                min_quantity: 1,
                max_quantity: 100,
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
              }),
              expect.objectContaining({
                id: expect.any(String),
                amount: 80,
                currency_code: "usd",
                min_quantity: 101,
                max_quantity: 500,
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
              }),
              expect.objectContaining({
                id: expect.any(String),
                amount: 45,
                currency_code: "usd",
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
                min_quantity: 1001,
                max_quantity: 2000,
              }),
              expect.objectContaining({
                id: expect.any(String),
                amount: 35,
                currency_code: "usd",
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
                min_quantity: 2001,
                max_quantity: 3000,
              }),
              expect.objectContaining({
                id: expect.any(String),
                amount: 25,
                currency_code: "usd",
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
                min_quantity: 3001,
                max_quantity: 4000,
              }),
            ])
          )
        })
        it("Adds a batch of new prices to a price list overriding existing prices", async () => {
          // BREAKING: The payload of the batch request changed
          // BREAKING: The create dataset does an upsert (before an explicit `override` flag was passed)
          const payload = {
            create: [
              {
                amount: 45,
                currency_code: "usd",
                variant_id: product1.variants[0].id,
                min_quantity: 1,
                max_quantity: 100,
              },
              {
                amount: 35,
                currency_code: "usd",
                variant_id: product1.variants[0].id,
                min_quantity: 101,
                max_quantity: 500,
              },
            ],
          }

          await api.post(
            `/admin/price-lists/${pricelist1.id}/prices/batch`,
            payload,
            adminHeaders
          )

          const response = await api.get(
            `/admin/price-lists/${pricelist1.id}/prices`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.prices.length).toEqual(2)
          expect(response.data.prices).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                amount: 45,
                currency_code: "usd",
                min_quantity: 1,
                max_quantity: 100,
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
              }),
              expect.objectContaining({
                id: expect.any(String),
                amount: 35,
                currency_code: "usd",
                min_quantity: 101,
                max_quantity: 500,
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
              }),
            ])
          )
        })
        it("Adds a batch of new prices where a MA record have a `region_id` instead of `currency_code`", async () => {
          // BREAKING: As mentioned, currency code is required now
          const payload = {
            create: [
              {
                amount: 100,
                variant_id: product1.variants[0].id,
                currency_code: "eur",
                rules: {
                  region_id: region1.id,
                },
              },
              {
                amount: 200,
                variant_id: product1.variants[0].id,
                currency_code: "eur",
              },
            ],
          }

          await api.post(
            `/admin/price-lists/${pricelist1.id}/prices/batch`,
            payload,
            adminHeaders
          )
          const response = await api.get(
            `/admin/price-lists/${pricelist1.id}/prices`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.prices.length).toEqual(4)
          expect(response.data.prices).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                id: expect.any(String),
                amount: 100,
                currency_code: "usd",
                min_quantity: 1,
                max_quantity: 100,
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
              }),
              expect.objectContaining({
                id: expect.any(String),
                amount: 80,
                currency_code: "usd",
                min_quantity: 101,
                max_quantity: 500,
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
              }),
              expect.objectContaining({
                id: expect.any(String),
                amount: 100,
                currency_code: "eur",
                price_rules: expect.arrayContaining([
                  expect.objectContaining({
                    attribute: "region_id",
                    value: region1.id,
                  }),
                ]),
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
              }),
              expect.objectContaining({
                id: expect.any(String),
                amount: 200,
                currency_code: "eur",
                price_set: expect.objectContaining({
                  id: expect.any(String),
                  variant: {
                    id: product1.variants[0].id,
                  },
                }),
              }),
            ])
          )
        })
        it("Deletes a price list", async () => {
          const response = await api.delete(
            `/admin/price-lists/${pricelist1.id}`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data).toEqual({
            id: pricelist1.id,
            object: "price_list",
            deleted: true,
          })

          const err = await api
            .get(`/admin/price-lists/${pricelist1.id}`, adminHeaders)
            .catch((e) => e)

          expect(err.response.status).toBe(404)
          expect(err.response.data.message).toEqual(
            `Price list with id: ${pricelist1.id} was not found`
          )
        })
        it("Deletes a variant and ensures that prices associated with the variant are deleted from PriceList", async () => {
          await api.delete(
            `/admin/products/${product1.id}/variants/${product1.variants[0].id}`,
            adminHeaders
          )

          const response = await api.get(
            `/admin/price-lists/${pricelist1.id}/prices`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.prices.length).toEqual(0)
        })
        it("Deletes several prices associated with a price list", async () => {
          const priceToDelete = pricelist1Prices.find((p) => p.amount === 100)
          await api.post(
            `/admin/price-lists/${pricelist1.id}/prices/batch`,
            {
              delete: [priceToDelete.id],
            },
            adminHeaders
          )

          const response = await api.get(
            `/admin/price-lists/${pricelist1.id}/prices`,
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.prices).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                amount: 80,
                currency_code: "usd",
                min_quantity: 101,
                max_quantity: 500,
                price_set: expect.objectContaining({
                  variant: expect.objectContaining({
                    id: product1.variants[0].id,
                  }),
                }),
              }),
            ])
          )
        })
}
