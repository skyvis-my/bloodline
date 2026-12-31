// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/price-list/admin/price-list.spec.ts lines 411-520
//   integration-tests/http/__tests__/price-list/admin/price-list.spec.ts lines 522-587
//   integration-tests/http/__tests__/price-list/admin/price-list.spec.ts lines 589-679
//   integration-tests/http/__tests__/price-list/admin/price-list.spec.ts lines 726-757
// Verbatim: node examples/commerce/upstream/native/pricing/source-check.mjs price-list-batch-rules
// proves this file equals git show 099ee0fc:<path> for every pinned range. Assertions are never
// edited here; only the state handed to cases({...}) comes from the native host.
//
// OVERLAP: all four ranges are already pinned by ../../parity/price-list/ranges.json, which holds
// the whole 17-block spec and replays it against both hosts, and rbac.spec.ts is pinned nowhere in
// this checkout. What this pair adds is the batch-write area as one native file -- the three
// POST /admin/price-lists/:id/prices/batch bodies plus the batch delete lane, on one host, with the
// prior state rebuilt and torn down around every body (see the runner header for what that costs).
//
// The last block sits in the sibling describe named "DELETE /admin/price-lists/:id/prices/batch"
// (spec 724). Its body never issues a DELETE: spec 728-731 posts {delete:[id]} to the POST batch
// route, which is the only verb Medusa exports there -- packages/medusa/src/api/admin/price-lists/
// [id]/prices/batch/route.ts declares POST alone at that commit, and native registers the same
// single verb (examples/commerce/admin/operations.blood:263). The block is therefore pinnable here.
//
// The destructured names are everything the four bodies reference: api and adminHeaders from the
// runner, plus the four holders pricelist1, product1, region1 and pricelist1Prices that upstream
// fills in its beforeAll (spec 28-113). Nothing else is free: the payloads are literals, so no
// fixture helper is handed in, unlike ../../parity/price-list/run.test.mjs.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, region1, product1, pricelist1, pricelist1Prices}) {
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
