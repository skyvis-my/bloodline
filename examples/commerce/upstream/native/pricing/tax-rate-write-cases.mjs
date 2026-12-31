// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/modules/__tests__/tax/admin/tax.spec.ts lines 253-274
//   integration-tests/modules/__tests__/tax/admin/tax.spec.ts lines 276-385
//   integration-tests/modules/__tests__/tax/admin/tax.spec.ts lines 387-434
// Verbatim: node examples/commerce/upstream/native/pricing/source-check.mjs tax-rate-write proves
// this file equals git show 099ee0fc:<path> for every pinned range. Assertions are never edited
// here; only the values handed to cases({...}) come from the native host.
//
// These are the three Admin write bodies for a tax rate: a default rate without a code is refused,
// a created rate can be updated, and a created rate can be deleted. All three run over the Admin
// HTTP surface, so the only names they close over are api, adminHeaders and service, each supplied
// by ./tax-rate-write.test.mjs, which carries every native divergence.
//
// No other suite pins these rows. ../parity/tax-region pins lines 56-104, 106-126, 128-147 and
// 149-165 of integration-tests/http/__tests__/tax-region/admin/tax-region.spec.ts, a different spec,
// and ./tax-region-update re-pins 56-126 of that file for this host only. Within this spec the other
// rows belong to sibling slices of this folder: 31-43, 45-80 and 82-107 to ./tax-rate-read, 109-251
// to tax-rate-rules, 436-471, 473-496 and 498-533 to ./tax-region-lifecycle.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, service}) {
      it("should fail to create a tax rate without a code", async () => {
        const errResponse = await api
          .post(
            `/admin/tax-regions`,
            {
              country_code: "us",
              default_tax_rate: {
                rate: 2,
                name: "default rate",
              },
            },
            adminHeaders
          )
          .catch((e) => e)

        expect(errResponse.response.status).toEqual(400)
        expect(errResponse.response.data).toEqual({
          message:
            "Invalid request: Field 'default_tax_rate, code' is required",
          type: "invalid_data",
        })
      })
      it("can create a tax rate and update it", async () => {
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

        const updateRes = await api.post(
          `/admin/tax-rates/${rateRes.data.tax_rate.id}`,
          {
            code: "updatedcode",
            rate: 12,
            is_combinable: true,
            name: "Another Name",
            metadata: { you: "know it" },
          },
          adminHeaders
        )

        expect(updateRes.status).toEqual(200)
        expect(updateRes.data).toEqual({
          tax_rate: {
            id: expect.any(String),
            code: "updatedcode",
            rate: 12,
            name: "Another Name",
            is_default: false,
            metadata: { you: "know it" },
            tax_region_id: usRegionId,
            deleted_at: null,
            created_at: expect.any(String),
            updated_at: expect.any(String),
            created_by: expect.any(String),
            is_combinable: true,
            tax_region: expect.any(Object),
            rules: [
              expect.objectContaining({
                reference: "product",
                reference_id: "prod_1234",
              }),
            ],
          },
        })
      })
      it("can create a tax rate and delete it", async () => {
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

        const deleteRes = await api.delete(
          `/admin/tax-rates/${rateRes.data.tax_rate.id}`,
          adminHeaders
        )

        expect(deleteRes.status).toEqual(200)
        expect(deleteRes.data).toEqual({
          id: rateRes.data.tax_rate.id,
          object: "tax_rate",
          deleted: true,
        })

        const rates = await service.listTaxRates(
          { id: rateRes.data.tax_rate.id },
          { withDeleted: true }
        )
        expect(rates.length).toEqual(1)
        expect(rates[0].deleted_at).not.toBeNull()
      })
}
