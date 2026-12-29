import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders}){
      it("should retrieve the currencies", async () => {
        const response = await api.get(
          "/admin/currencies?order=code",
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.currencies).toHaveLength(128)
        expect(response.data.currencies).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              code: "awg",
              name: "Aruban Florin",
            }),
            expect.objectContaining({
              code: "gmd",
              name: "Gambian Dalasi",
            }),
            expect.objectContaining({
              code: "htg",
              name: "Haitian Gourde",
            }),
            expect.objectContaining({
              code: "usd",
              name: "US Dollar",
            }),
          ])
        )
      })
      it("should retrieve the Haitian Gourde filtered with q param", async () => {
        const response = await api.get(
          `/admin/currencies?q=Haitian`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.currencies).toEqual([
          expect.objectContaining({
            code: "htg",
            name: "Haitian Gourde",
            decimal_digits: 2,
          }),
        ])
      })
      it("should retrieve the currencies filtered with q param", async () => {
        const response = await api.get(
          `/admin/currencies?q=us&order=code`,
          adminHeaders
        )

        expect(response.status).toEqual(200)
        expect(response.data.currencies).toEqual(
          expect.arrayContaining([
            expect.objectContaining({
              code: "aud",
              name: "Australian Dollar",
            }),
            expect.objectContaining({
              code: "byn",
              name: "Belarusian Ruble",
            }),
            expect.objectContaining({
              code: "rub",
              name: "Russian Ruble",
            }),
            expect.objectContaining({
              code: "usd",
              name: "US Dollar",
            }),
          ])
        )
      })
}
