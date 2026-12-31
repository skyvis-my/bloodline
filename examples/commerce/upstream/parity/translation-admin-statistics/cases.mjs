// Verbatim bodies from translation/admin/translation.spec.ts:739-934 of Medusa v2.25.6, pinned in
// ./ranges.json and verified byte-exact by ../../check.mjs. The original bodies seed products by
// resolving the product module in-process; these paired runners reach the same state through Admin
// HTTP, so the runner passes an appContainer bridge instead of a Medusa container.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,appContainer,Modules}) {
        it("should return statistics for entity types with no translations", async () => {
          const productModule = appContainer.resolve(Modules.PRODUCT)
          await productModule.createProducts([
            { title: "Product 1" },
            { title: "Product 2" },
          ])

          const response = await api.get(
            "/admin/translations/statistics?locales=en-US&locales=fr-FR&entity_types=product",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.statistics).toBeDefined()
          expect(response.data.statistics.product).toEqual({
            // 2 products × 4 translatable fields × 2 locales = 16 expected
            expected: 16,
            translated: 0,
            missing: 16,
            by_locale: {
              "en-US": { expected: 8, translated: 0, missing: 8 },
              "fr-FR": { expected: 8, translated: 0, missing: 8 },
            },
          })
        })
        it("should return statistics with partial translations", async () => {
          const productModule = appContainer.resolve(Modules.PRODUCT)
          const [product1, product2] = await productModule.createProducts([
            { title: "Product 1" },
            { title: "Product 2" },
          ])

          // Create translations for product1 with partial fields
          await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: product1.id,
                  reference: "product",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Produit 1",
                    description: "Description du produit 1",
                  },
                },
                {
                  reference_id: product2.id,
                  reference: "product",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Produit 2",
                  },
                },
              ],
            },
            adminHeaders
          )

          const response = await api.get(
            "/admin/translations/statistics?locales=fr-FR&entity_types=product",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          // 2 products × 4 fields × 1 locale = 8 expected
          // product1 has 2 fields, product2 has 1 field = 3 translated
          expect(response.data.statistics.product).toEqual({
            expected: 8,
            translated: 3,
            missing: 5,
            by_locale: {
              "fr-FR": { expected: 8, translated: 3, missing: 5 },
            },
          })
        })
        it("should return statistics for multiple entity types", async () => {
          const productModule = appContainer.resolve(Modules.PRODUCT)
          const [product] = await productModule.createProducts([
            {
              title: "Product with variant",
              variants: [{ title: "Variant 1" }, { title: "Variant 2" }],
            },
          ])

          await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: product.id,
                  reference: "product",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Produit",
                    description: "Description",
                    subtitle: "Sous-titre",
                    material: "Matériau",
                  },
                },
                {
                  reference_id: product.variants[0].id,
                  reference: "product_variant",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Variante 1",
                  },
                },
              ],
            },
            adminHeaders
          )

          const response = await api.get(
            "/admin/translations/statistics?locales=fr-FR&entity_types=product&entity_types=product_variant",
            adminHeaders
          )

          expect(response.status).toEqual(200)

          // Product: 1 × 4 fields × 1 locale = 4, all translated
          expect(response.data.statistics.product).toEqual({
            expected: 4,
            translated: 4,
            missing: 0,
            by_locale: {
              "fr-FR": { expected: 4, translated: 4, missing: 0 },
            },
          })

          // Variant: 2 × 2 fields × 1 locale = 4, 1 translated
          expect(response.data.statistics.product_variant).toEqual({
            expected: 4,
            translated: 1,
            missing: 3,
            by_locale: {
              "fr-FR": { expected: 4, translated: 1, missing: 3 },
            },
          })
        })
        it("should return statistics for multiple locales", async () => {
          const productModule = appContainer.resolve(Modules.PRODUCT)
          const [product] = await productModule.createProducts([
            { title: "Product" },
          ])

          await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: product.id,
                  reference: "product",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Produit",
                    description: "Description",
                  },
                },
                {
                  reference_id: product.id,
                  reference: "product",
                  locale_code: "de-DE",
                  translations: { title: "Produkt" },
                },
              ],
            },
            adminHeaders
          )

          const response = await api.get(
            "/admin/translations/statistics?locales=fr-FR&locales=de-DE&entity_types=product",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          // 1 product × 4 fields × 2 locales = 8 expected
          // fr-FR: 2 translated, de-DE: 1 translated = 3 total
          expect(response.data.statistics.product.expected).toEqual(8)
          expect(response.data.statistics.product.translated).toEqual(3)
          expect(response.data.statistics.product.missing).toEqual(5)

          expect(response.data.statistics.product.by_locale["fr-FR"]).toEqual({
            expected: 4,
            translated: 2,
            missing: 2,
          })
          expect(response.data.statistics.product.by_locale["de-DE"]).toEqual({
            expected: 4,
            translated: 1,
            missing: 3,
          })
        })
}
