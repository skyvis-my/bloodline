// Market-only copy of the Admin tax-region lifecycle slice of Medusa v2.25.6 (commit
// 099ee0fc6e36300f7b5d654fbfd157ab573014e9). The bodies below are byte-exact, indentation and
// all, from integration-tests/http/__tests__/tax-region/admin/tax-region.spec.ts lines
// 128-147 and 149-165 and integration-tests/modules/__tests__/tax/admin/tax.spec.ts
// lines 436-471, 473-496 and 498-533, pinned in tax-region-lifecycle.ranges.json and re-read
// from the git objects by source-check.mjs in this folder. Do not edit a body here.
//
// Row 169-181 of the tax-region spec ("updateTaxRegionsWorkflow - should not call listTaxRegions
// when data is empty") is deliberately not pinned here: it resolves the TAX module from the test
// container and asserts on a Jest spy, so no Admin request exists to replay. It stays unpinned
// until either the workflow gets an HTTP surface or the repo carries container-level checks.
//
// The names the upstream Jest harness supplied instead of a request are settled by
// tax-region-lifecycle.test.mjs:
//   api, adminHeaders  the Axios client at MARKET_BASE with the demo admin bearer
//   service            the tax module the module spec seeds through, answered over Admin HTTP
// Note that the first four rows are already pinned verbatim by ../parity/tax-region (confirmed).

import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, service}) {
        it("should fail to create a country tax region without a provider", async () => {
          const {
            response: { status, data },
          } = await api
            .post(
              `/admin/tax-regions`,
              {
                country_code: "uk",
              },
              adminHeaders
            )
            .catch((err) => err)

          expect(status).toEqual(400)
          expect(data).toEqual({
            message:
              "Invalid request: Provider is required when creating a non-province tax region.",
            type: "invalid_data",
          })
        })
        it("should throw if tax region does not exist", async () => {
          const {
            response: { status, data },
          } = await api
            .post(
              `/admin/tax-regions/does-not-exist`,
              { province_code: "ny", metadata: { test: "updated" } },
              adminHeaders
            )
            .catch((err) => err)

          expect(status).toEqual(404)
          expect(data).toEqual({
            message: 'TaxRegion with id "does-not-exist" not found',
            type: "not_found",
          })
        })
      it("can retrieve a tax region", async () => {
        const region = await service.createTaxRegions({
          country_code: "us",
        })

        const rate = await service.createTaxRates({
          tax_region_id: region.id,
          code: "test",
          rate: 2.5,
          name: "Test Rate",
        })

        const response = await api.get(
          `/admin/tax-regions/${region.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual({
          tax_region: {
            id: region.id,
            country_code: "us",
            province_code: null,
            parent_id: null,
            provider_id: null,
            created_by: null,
            created_at: expect.any(String),
            updated_at: expect.any(String),
            tax_rates: expect.any(Array),
            deleted_at: null,
            metadata: null,
            children: [],
            parent: null,
          },
        })
      })
      it("can search through tax regions", async () => {
        await service.createTaxRegions([
          {
            country_code: "us",
            province_code: "texas",
          },
          {
            country_code: "us",
            province_code: "florida",
          },
        ])

        const response = await api.get(`/admin/tax-regions?q=ida`, adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.tax_regions).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              country_code: "us",
              province_code: "florida",
            }),
          ])
        )
      })
      it("can create a tax region and delete it", async () => {
        const regionRes = await api.post(
          `/admin/tax-regions`,
          {
            country_code: "us",
            provider_id: "tp_system",
            default_tax_rate: {
              code: "default",
              rate: 2,
              name: "default rate",
            },
          },
          adminHeaders
        )

        const usRegionId = regionRes.data.tax_region.id

        const deleteRes = await api.delete(
          `/admin/tax-regions/${usRegionId}`,
          adminHeaders
        )

        expect(deleteRes.status).toEqual(200)
        expect(deleteRes.data).toEqual({
          id: usRegionId,
          object: "tax_region",
          deleted: true,
        })

        const rates = await service.listTaxRegions(
          { id: usRegionId },
          { withDeleted: true }
        )
        expect(rates.length).toEqual(1)
        expect(rates[0].deleted_at).not.toBeNull()
      })
}
