// Pinned from Medusa 2.25.6 (099ee0fc) upstream integration tests. Each block below is
//   integration-tests/http/__tests__/price-preference/admin/price-preference.spec.ts lines 48-68
//   integration-tests/http/__tests__/price-preference/admin/price-preference.spec.ts lines 70-89
//   integration-tests/http/__tests__/price-preference/admin/price-preference.spec.ts lines 93-112
//   integration-tests/http/__tests__/price-preference/admin/price-preference.spec.ts lines 113-128
//   integration-tests/http/__tests__/price-preference/admin/price-preference.spec.ts lines 132-147
//   integration-tests/http/__tests__/price-preference/admin/price-preference.spec.ts lines 151-171
//   integration-tests/http/__tests__/price-preference/admin/price-preference.spec.ts lines 172-190
//   integration-tests/http/__tests__/price-preference/admin/price-preference.spec.ts lines 194-226
// Verbatim: node examples/commerce/upstream/native/pricing/source-check.mjs price-preference-crud
// proves this file equals git show 099ee0fc:<path> for every pinned range. Assertions are never
// edited here; only the state handed to cases({...}) comes from the native host.
//
// OVERLAP: these same 8 ranges are already pinned verbatim elsewhere in this checkout -- lines
// 48-68, 132-147 and 172-190 in ../../parity/price-preference/ranges.json and lines 70-89, 93-112,
// 113-128, 151-171 and 194-226 in ../../parity/price-preference-crud/ranges.json. Nothing in the
// bodies is new to this repo; the point of this pair is a native-only replay of the whole
// price-preference CRUD area in one file (see the header of price-preference-crud.test.mjs for what
// that costs and for the native checks parity already carries better).
import {it} from "node:test"
import {expect} from "expect"

export function cases({api, adminHeaders, pricePreference1}) {
        it("creates a price preference", async () => {
          const newPricePreference = (
            await api.post(
              "/admin/price-preferences",
              {
                attribute: "region_id",
                value: "region-2",
                is_tax_inclusive: true,
              },
              adminHeaders
            )
          ).data.price_preference

          expect(newPricePreference).toEqual(
            expect.objectContaining({
              attribute: "region_id",
              value: "region-2",
              is_tax_inclusive: true,
            })
          )
        })
        it("creates a price preference with false tax inclusivity by default", async () => {
          const newPricePreference = (
            await api.post(
              "/admin/price-preferences",
              {
                attribute: "region_id",
                value: "region-2",
              },
              adminHeaders
            )
          ).data.price_preference

          expect(newPricePreference).toEqual(
            expect.objectContaining({
              attribute: "region_id",
              value: "region-2",
              is_tax_inclusive: false,
            })
          )
        })
        it("returns a list of price preferences", async () => {
          const response = (
            await api.get("/admin/price-preferences", adminHeaders)
          ).data.price_preferences

          expect(response).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                attribute: "region_id",
                value: "region-1",
                is_tax_inclusive: true,
              }),
              expect.objectContaining({
                attribute: "currency_code",
                value: "EUR",
                is_tax_inclusive: true,
              }),
            ])
          )
        })
        it("filters price preferences by attribute", async () => {
          const response = (
            await api.get(
              "/admin/price-preferences?attribute=region_id",
              adminHeaders
            )
          ).data.price_preferences

          expect(response).toEqual([
            expect.objectContaining({
              attribute: "region_id",
              value: "region-1",
              is_tax_inclusive: true,
            }),
          ])
        })
        it("returns a price preference by :id", async () => {
          const response = (
            await api.get(
              `/admin/price-preferences/${pricePreference1.id}`,
              adminHeaders
            )
          ).data.price_preference

          expect(response).toEqual(
            expect.objectContaining({
              attribute: "region_id",
              value: "region-1",
              is_tax_inclusive: true,
            })
          )
        })
        it("updates a price preference", async () => {
          const response = (
            await api.post(
              `/admin/price-preferences/${pricePreference1.id}`,
              {
                attribute: "region_id",
                value: "region-2",
                is_tax_inclusive: false,
              },
              adminHeaders
            )
          ).data.price_preference

          expect(response).toEqual(
            expect.objectContaining({
              attribute: "region_id",
              value: "region-2",
              is_tax_inclusive: false,
            })
          )
        })
        it("updates the tax inclusivity in the price preference", async () => {
          const response = (
            await api.post(
              `/admin/price-preferences/${pricePreference1.id}`,
              {
                is_tax_inclusive: false,
              },
              adminHeaders
            )
          ).data.price_preference

          expect(response).toEqual(
            expect.objectContaining({
              attribute: "region_id",
              value: "region-1",
              is_tax_inclusive: false,
            })
          )
        })
        it("Deletes a price preference", async () => {
          const deleteResponse = await api.delete(
            `/admin/price-preferences/${pricePreference1.id}`,
            adminHeaders
          )

          const remainingPricePreferences = (
            await api.get("/admin/price-preferences", adminHeaders)
          ).data.price_preferences

          expect(deleteResponse.data).toEqual(
            expect.objectContaining({
              id: pricePreference1.id,
              object: "price_preference",
              deleted: true,
            })
          )

          expect(remainingPricePreferences).toEqual(
            expect.arrayContaining([
              expect.objectContaining({
                attribute: "currency_code",
                value: "EUR",
                is_tax_inclusive: true,
              }),
              expect.objectContaining({
                attribute: "currency_code",
                value: "eur",
                is_tax_inclusive: false,
              }),
            ])
          )
        })
}
