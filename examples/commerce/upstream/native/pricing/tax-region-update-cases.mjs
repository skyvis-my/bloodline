import {it} from "node:test"
import {expect} from "expect"

// Native Admin tax-region writes, replayed verbatim from Medusa v2.25.6
// (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9) against the Market server.
//
// Ported from integration-tests/http/__tests__/tax-region/admin/tax-region.spec.ts:
//   56-104   should successfully update a tax region's fieleds
//   106-126  should create a province tax region without a provider
//
// Both bodies read `taxRegion`, which upstream builds in the enclosing beforeEach (spec
// 32-54): a `us` country region on tp_system with a `tx` province under it carrying
// {test:"created"} metadata. tax-region-update.test.mjs replays those two POSTs over Admin
// HTTP before every body and hands the province document in as `taxRegion`, so everything
// below the declaration is the pinned source text.
//
// The destructured names are all the bodies reference: `api` and `adminHeaders` from the
// runner, `taxRegion` from that seed. Upstream's other rows in the same describe, 128-147
// (country region without a provider) and 149-165 (an id that is not there), are already
// pinned for both servers by ../../parity/tax-region/cases.mjs, so they stay out of this
// Market-only slice.
export function cases({api, adminHeaders, taxRegion}) {
        it("should successfully update a tax region's fieleds", async () => {
          let taxRegionResponse = await api.post(
            `/admin/tax-regions/${taxRegion.id}`,
            {
              province_code: "ny",
              metadata: { test: "updated" },
            },
            adminHeaders
          )

          expect(taxRegionResponse.status).toEqual(200)
          expect(taxRegionResponse.data.tax_region).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              province_code: "ny",
              metadata: { test: "updated" },
            })
          )

          taxRegionResponse = await api.post(
            `/admin/tax-regions/${taxRegion.id}`,
            { metadata: { test: "updated 2" } },
            adminHeaders
          )

          expect(taxRegionResponse.status).toEqual(200)
          expect(taxRegionResponse.data.tax_region).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              province_code: "ny",
              metadata: { test: "updated 2" },
            })
          )

          taxRegionResponse = await api.post(
            `/admin/tax-regions/${taxRegion.id}`,
            { province_code: "ca" },
            adminHeaders
          )

          expect(taxRegionResponse.status).toEqual(200)
          expect(taxRegionResponse.data.tax_region).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              province_code: "ca",
              metadata: { test: "updated 2" },
            })
          )
        })
        it("should create a province tax region without a provider", async () => {
          const response = await api.post(
            `/admin/tax-regions`,
            {
              country_code: "us",
              parent_id: taxRegion.id,
              province_code: "ny",
            },
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.tax_region).toEqual(
            expect.objectContaining({
              id: expect.any(String),
              country_code: "us",
              province_code: "ny",
              provider_id: null,
            })
          )
        })
}
