// Native Admin price-list creation and read slice, replayed verbatim from Medusa's
// integration-tests/http/__tests__/price-list/admin/price-list.spec.ts at commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9: lines 183-205 (GET by :id), 207-222 (list),
// 224-237 (search by name), 239-252 (search by description), 254-263 (search miss),
// 265-274 (search plus status filter miss) and 276-292 (search plus status filter hit).
// ./price-list-create-read.ranges.json pins the rows and ./source-check.mjs compares what
// follows against the git objects, so every line from the first it(" to the end is pinned text.
//
// OVERLAP: ../../parity/price-list/ranges.json already pins all 17 blocks of this spec file,
// including every seven rows here, and ../../parity/price-list/run.test.mjs replays them against
// both directories() entries at once. This slice stays self-contained by the lead instruction; the
// native-only additions over that parity runner are recorded in ./price-list-create-read.test.mjs.
//
// Excluded from this slice, with the reason rather than a rewrite:
//   - 118-179 "creates a price list" is pinned by ./price-list-rules-cases.mjs instead, because it is
//     the one body in this spec that attaches a customer-group price rule and this file covers the
//     read side. What keeps it out of a read slice is the id prefix: the body asserts
//     rules["customer.groups.id"] contains "cusgroup_", but POST /admin/customer-groups mints
//     `group_<uid>` ids (native/admin/edits/12_groups.sql:237) and nests the body metadata under
//     `metadata.profile` (12_groups.sql:215), so no native group can ever carry that prefix. The
//     price-list create echoes the submitted array verbatim into the document
//     (native/admin/pricing/lists.sql:455-456, aggregated back at lists.sql:203-205) and refuses an
//     unknown group with 400 (lists.sql:427-431), so handing the holder a made-up id fails the create
//     instead of the assertion. ./price-list-rules.test.mjs carries that gap with a two-way alias over
//     that one array, which is why the Medusa prefix itself stays an unproven native divergence.
//   - 314-324, 326-362, 364-407, 411-520, 522-587, 589-679, 683-704, 708-721 and 726-757 belong to
//     sibling slices, and price-list/admin/rbac.spec.ts likewise. The folder-wide source-check fails
//     on a duplicate pin, so those ranges are deliberately absent here.
//
// The upstream bodies run inside medusaIntegrationTestRunner, whose beforeAll posts a region, a
// shipping profile, a product, a customer group and two price lists and whose dbUtils.snapshot()
// (spec 113) restores that state for every body. The seven rows kept here read only pricelist1 and
// pricelist2, so ./price-list-create-read.test.mjs supplies exactly those two holders over the
// documented Admin routes and re-seeds them per body.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, pricelist1, pricelist2}) {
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
}
