import {it} from "node:test"
import {expect} from "expect"
const Modules={STORE:"store"}

export function cases({api,storeHeaders,appContainer}) {
        it("should return store supported locales", async () => {
          const response = await api.get("/store/locales", storeHeaders)

          expect(response.status).toEqual(200)
          expect(response.data.locales).toHaveLength(3)
          expect(response.data.locales).toEqual(
            expect.arrayContaining([
              {
                code: "en-US",
                name: expect.any(String),
              },
              {
                code: "fr-FR",
                name: expect.any(String),
              },
              {
                code: "de-DE",
                name: expect.any(String),
              },
            ])
          )
        })
        it("should return empty array when no locales configured", async () => {
          const storeModule = appContainer.resolve(Modules.STORE)
          const [defaultStore] = await storeModule.listStores(
            {},
            {
              select: ["id"],
              take: 1,
            }
          )
          await storeModule.updateStores(defaultStore.id, {
            supported_locales: [],
          })

          const response = await api.get("/store/locales", storeHeaders)

          expect(response.status).toEqual(200)
          expect(response.data.locales).toEqual([])
        })
}
