import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,pricePreference1}) {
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
}
