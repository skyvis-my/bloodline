import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,pricePreference1}) {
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
