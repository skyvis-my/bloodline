// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/modules/__tests__/tax/admin/tax.spec.ts lines 45-80
//   integration-tests/modules/__tests__/tax/admin/tax.spec.ts lines 82-107
// Lines 31-43 ("should load local provider and custom provider") is excluded from this slice:
// that body asks the resolved tax module service for installed providers and asserts a second one
// the upstream suite seeds from module config, and the native surface only reads providers.
// Verbatim: node examples/commerce/upstream/native/pricing/source-check.mjs tax-rate-read proves
// this file equals git show 099ee0fc:<path> for every pinned range. Assertions are never edited
// here; only the values handed to cases({...}) come from the native host.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, service}) {
      it("can retrieve a tax rate", async () => {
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
          `/admin/tax-rates/${rate.id}`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data).toEqual({
          tax_rate: {
            id: rate.id,
            code: "test",
            rate: 2.5,
            name: "Test Rate",
            metadata: null,
            tax_region_id: region.id,
            is_default: false,
            is_combinable: false,
            created_at: expect.any(String),
            updated_at: expect.any(String),
            deleted_at: null,
            created_by: null,
            rules: [],
            tax_region: expect.any(Object),
          },
        })
      })
      it("can search through tax rates", async () => {
        const region = await service.createTaxRegions({
          country_code: "us",
        })

        await service.createTaxRates({
          tax_region_id: region.id,
          code: "low",
          rate: 2.5,
          name: "low rate",
        })

        await service.createTaxRates({
          tax_region_id: region.id,
          code: "high",
          rate: 5,
          name: "high rate",
        })

        const response = await api.get(`/admin/tax-rates?q=high`, adminHeaders)

        expect(response.status).toEqual(200)
        expect(response.data.tax_rates).toEqual(
          expect.arrayContaining([expect.objectContaining({ code: "high" })])
        )
      })
}
