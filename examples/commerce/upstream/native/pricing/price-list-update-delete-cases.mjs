// Pinned bodies for the price-list update/delete slice: Medusa v2.25.6
// integration-tests/http/__tests__/price-list/admin/price-list.spec.ts, commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9, lines 364-407, copied verbatim below and checked
// against the git objects by ./source-check.mjs. Edit the ranges file, never this text.
//
// OVERLAP: ../../parity/price-list/ranges.json pins this block too, along with the other 16 blocks
// of the spec, for the side-by-side parity run. This slice is the market-only contract replay.
//
// Excluded rows of the requested group, with the native limitation that blocks each one:
//   314-324 and 326-362 -- POST /admin/price-lists/:id takes name, description, status and metadata
//     only and rejects every other member, including title, type, rules, starts_at and ends_at
//     (native/admin/pricing/lists.sql:611-616). Clears and rewrites of the rules/window have no
//     native route.
//   683-704 -- the delete answers {pricelist:{id,deleted:true}} (lists.sql:656) and its follow-up
//     404 reads "Resource not found", because admin/server.blood:533-559 names a domain message for
//     listed routes only and the price-list read route is not one of them.
//   708-721 -- deleting a variant leaves its price-list rows in place on purpose
//     (native/admin/catalog/variants.sql:505-545), so the list does not empty.
// See ./price-list-update-delete.test.mjs for the divergences this row does carry.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, product1, pricelist1, pricelist1Prices}) {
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
}
