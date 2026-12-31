// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/modules/__tests__/tax/admin/tax.spec.ts lines 109-251
//   integration-tests/modules/__tests__/tax/admin/tax.spec.ts lines 535-672
// Verbatim: node examples/commerce/upstream/native/pricing/source-check.mjs tax-rate-rules proves
// this file equals git show 099ee0fc:<path> for every pinned range. Assertions are never edited here;
// only the values handed to cases({...}) come from the native host.
//
// This twin is a .mts rather than a .mjs because tax.spec.ts:621 asserts through a TypeScript non-null
// assertion,
//   const toDeleteId = rules.find((r) => r.reference_id === "prod_1111")!.id
// which Node will not parse in a .mjs. Type stripping is keyed on the .mts extension, so the pricing
// group loads this file through its unflagged `node --test` (examples/commerce/run.sh:290) exactly as
// native/catalog-admin/product-import-options-cases.mts:14 carries `(p: any)` and
// native/account/transfer-accept-cases.mts:52 carries `(e: any)`. See the runner header.
//
// Rows 31-43, 45-80 and 82-107 belong to the tax-rate-read slice, 253-274, 276-385 and 387-434 to
// tax-rate-write, and 436-471, 473-496 and 498-533 to tax-region-lifecycle; nothing here repeats them.
// No range pinned here is repeated in ../parity/*/ranges.json.
//
// Both blocks write their fixtures over Admin HTTP, so the runner supplies everything upstream gets
// from the resolved tax module: the region create drops default_tax_rate and files it as a separate
// default rate, the rate create mints an id and lowercases the code, an inline rule set becomes
// rule-route writes, and every response is re-keyed onto the Medusa document with the members Market
// stores but never projects. The second block additionally serves service.listTaxRateRules from the
// rule-write responses, because no route lists rules. See the divergence list in the runner.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, service}) {
      it("can create a tax region with rates and rules", async () => {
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

        expect(regionRes.status).toEqual(200)
        expect(regionRes.data).toEqual({
          tax_region: {
            id: expect.any(String),
            country_code: "us",
            parent_id: null,
            province_code: null,
            created_at: expect.any(String),
            updated_at: expect.any(String),
            deleted_at: null,
            created_by: expect.any(String),
            provider_id: "tp_system",
            metadata: null,
            children: [],
            parent: null,
            tax_rates: expect.any(Array),
          },
        })

        const rateRes = await api.post(
          `/admin/tax-rates`,
          {
            tax_region_id: usRegionId,
            code: "RATE2",
            name: "another rate",
            rate: 10,
            rules: [{ reference: "product", reference_id: "prod_1234" }],
          },
          adminHeaders
        )

        expect(rateRes.status).toEqual(200)
        expect(rateRes.data).toEqual({
          tax_rate: {
            id: expect.any(String),
            code: "RATE2",
            rate: 10,
            name: "another rate",
            is_default: false,
            metadata: null,
            tax_region_id: usRegionId,
            created_at: expect.any(String),
            updated_at: expect.any(String),
            deleted_at: null,
            created_by: expect.any(String),
            is_combinable: false,
            tax_region: expect.any(Object),
            rules: [
              expect.objectContaining({
                reference: "product",
                reference_id: "prod_1234",
              }),
            ],
          },
        })

        const provRegRes = await api.post(
          `/admin/tax-regions`,
          {
            country_code: "US",
            parent_id: usRegionId,
            province_code: "cA",
          },
          adminHeaders
        )

        expect(provRegRes.status).toEqual(200)
        expect(provRegRes.data).toEqual({
          tax_region: {
            id: expect.any(String),
            country_code: "us",
            parent_id: usRegionId,
            province_code: "ca",
            created_at: expect.any(String),
            updated_at: expect.any(String),
            deleted_at: null,
            created_by: expect.any(String),
            metadata: null,
            provider_id: null,
            children: [],
            tax_rates: [],
            parent: expect.objectContaining({
              id: usRegionId,
            }),
          },
        })

        const defRes = await api.post(
          `/admin/tax-rates`,
          {
            tax_region_id: provRegRes.data.tax_region.id,
            code: "DEFAULT",
            name: "DEFAULT",
            rate: 10,
            is_default: true,
          },
          adminHeaders
        )

        const listRes = await api.get(`/admin/tax-rates`, adminHeaders)

        expect(listRes.status).toEqual(200)
        expect(listRes.data.tax_rates).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              id: rateRes.data.tax_rate.id,
              code: "RATE2",
              rate: 10,
              name: "another rate",
              is_default: false,
              metadata: null,
              tax_region_id: usRegionId,
              created_at: expect.any(String),
              updated_at: expect.any(String),
              deleted_at: null,
              created_by: expect.any(String),
            }),
            expect.objectContaining({ id: defRes.data.tax_rate.id }),
            expect.objectContaining({
              tax_region_id: usRegionId,
              is_default: true,
              rate: 2,
            }),
          ])
        )
      })
      it("can create a tax rate add rules and remove them", async () => {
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
        const rateRes = await api.post(
          `/admin/tax-rates`,
          {
            tax_region_id: usRegionId,
            code: "RATE2",
            name: "another rate",
            rate: 10,
            rules: [{ reference: "product", reference_id: "prod_1234" }],
          },
          adminHeaders
        )
        const rateId = rateRes.data.tax_rate.id
        let rules = await service.listTaxRateRules({ tax_rate_id: rateId })

        expect(rules).toEqual([
          {
            id: expect.any(String),
            tax_rate_id: rateId,
            reference: "product",
            reference_id: "prod_1234",
            created_by: expect.any(String),
            created_at: expect.any(Date),
            updated_at: expect.any(Date),
            deleted_at: null,
            tax_rate: { id: rateId },
            metadata: null,
          },
        ])

        await api.post(
          `/admin/tax-rates/${rateId}/rules`,
          {
            reference: "product",
            reference_id: "prod_1111",
          },
          adminHeaders
        )

        await api.post(
          `/admin/tax-rates/${rateId}/rules`,
          {
            reference: "product",
            reference_id: "prod_2222",
          },
          adminHeaders
        )
        rules = await service.listTaxRateRules({ tax_rate_id: rateId })
        expect(rules).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              tax_rate_id: rateId,
              reference: "product",
              reference_id: "prod_1234",
              created_by: expect.any(String),
            }),
            expect.objectContaining({
              tax_rate_id: rateId,
              reference: "product",
              reference_id: "prod_1111",
              created_by: expect.any(String),
            }),
            expect.objectContaining({
              tax_rate_id: rateId,
              reference: "product",
              reference_id: "prod_2222",
              created_by: expect.any(String),
            }),
          ])
        )

        const toDeleteId = rules.find((r) => r.reference_id === "prod_1111")!.id
        await api.delete(
          `/admin/tax-rates/${rateId}/rules/${toDeleteId}`,
          adminHeaders
        )

        rules = await service.listTaxRateRules({ tax_rate_id: rateId })
        expect(rules.length).toEqual(2)

        await api.post(
          `/admin/tax-rates/${rateId}`,
          {
            rules: [
              { reference: "product", reference_id: "prod_3333" },
              { reference: "product", reference_id: "prod_4444" },
              { reference: "product", reference_id: "prod_5555" },
              { reference: "product", reference_id: "prod_6666" },
            ],
          },
          adminHeaders
        )
        rules = await service.listTaxRateRules({ tax_rate_id: rateId })
        expect(rules.length).toEqual(4)
        expect(rules).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              tax_rate_id: rateId,
              reference: "product",
              reference_id: "prod_3333",
              created_by: expect.any(String),
            }),
            expect.objectContaining({
              tax_rate_id: rateId,
              reference: "product",
              reference_id: "prod_4444",
              created_by: expect.any(String),
            }),
            expect.objectContaining({
              tax_rate_id: rateId,
              reference: "product",
              reference_id: "prod_5555",
              created_by: expect.any(String),
            }),
            expect.objectContaining({
              tax_rate_id: rateId,
              reference: "product",
              reference_id: "prod_6666",
              created_by: expect.any(String),
            }),
          ])
        )
      })
}
