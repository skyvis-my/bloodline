// Verbatim bodies from translation/admin/translation-settings.spec.ts:608-1120 of Medusa v2.25.6,
// pinned in ./ranges.json and verified byte-exact by ../../check.mjs. The original bodies read the
// persisted count through the translation module service; upstream declares it in the enclosing
// describe's beforeEach. The runner binds the same name to a service that reads the column the
// settings batch is supposed to keep in sync, so no assertion below is relaxed.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders,translationModuleService}) {
        it("should recompute translated_field_count when setting is activated", async () => {
          // Create a translation setting that is inactive
          const createResponse = await api.post(
            "/admin/translations/settings/batch",
            {
              create: [
                {
                  entity_type: "product_variant",
                  fields: ["title", "material"],
                  is_active: false,
                },
              ],
            },
            adminHeaders
          )

          const settingId = createResponse.data.created[0].id

          // Create translations with both fields translated
          const translationResponse = await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: "variant_1",
                  reference: "product_variant",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Titre français",
                    material: "Matériau français",
                  },
                },
              ],
            },
            adminHeaders
          )

          const translationId = translationResponse.data.created[0].id

          // Initially, translated_field_count should be 0 since setting is inactive
          const initialTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(initialTranslation.translated_field_count).toEqual(0)

          // Activate the setting
          await api.post(
            "/admin/translations/settings/batch",
            {
              update: [
                {
                  id: settingId,
                  is_active: true,
                },
              ],
            },
            adminHeaders
          )

          // After activation, translated_field_count should be 2 (both fields are translated)
          const updatedTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(updatedTranslation.translated_field_count).toEqual(2)
        })
        it("should recompute translated_field_count when setting is deactivated", async () => {
          // Create an active translation setting
          const createResponse = await api.post(
            "/admin/translations/settings/batch",
            {
              create: [
                {
                  entity_type: "product_variant",
                  fields: ["title", "material"],
                  is_active: true,
                },
              ],
            },
            adminHeaders
          )

          const settingId = createResponse.data.created[0].id

          // Create translations with both fields translated
          const translationResponse = await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: "variant_2",
                  reference: "product_variant",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Titre français",
                    material: "Matériau français",
                  },
                },
              ],
            },
            adminHeaders
          )

          const translationId = translationResponse.data.created[0].id

          // Initially, translated_field_count should be 2 since setting is active
          const initialTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(initialTranslation.translated_field_count).toEqual(2)

          // Deactivate the setting
          await api.post(
            "/admin/translations/settings/batch",
            {
              update: [
                {
                  id: settingId,
                  is_active: false,
                },
              ],
            },
            adminHeaders
          )

          // After deactivation, translated_field_count should be 0
          const updatedTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(updatedTranslation.translated_field_count).toEqual(0)
        })
        it("should recompute translated_field_count when fields are added to setting", async () => {
          // Create a translation setting with only one field
          const createResponse = await api.post(
            "/admin/translations/settings/batch",
            {
              create: [
                {
                  entity_type: "product_variant",
                  fields: ["title"],
                  is_active: true,
                },
              ],
            },
            adminHeaders
          )

          const settingId = createResponse.data.created[0].id

          // Create translations with both fields translated
          const translationResponse = await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: "variant_3",
                  reference: "product_variant",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Titre français",
                    material: "Matériau français",
                  },
                },
              ],
            },
            adminHeaders
          )

          const translationId = translationResponse.data.created[0].id

          // Initially, translated_field_count should be 1 (only title is in active fields)
          const initialTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(initialTranslation.translated_field_count).toEqual(1)

          // Add material field to the setting
          await api.post(
            "/admin/translations/settings/batch",
            {
              update: [
                {
                  id: settingId,
                  fields: ["title", "material"],
                },
              ],
            },
            adminHeaders
          )

          // After adding material, translated_field_count should be 2
          const updatedTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(updatedTranslation.translated_field_count).toEqual(2)
        })
        it("should recompute translated_field_count when fields are removed from setting", async () => {
          // Create a translation setting with both fields
          const createResponse = await api.post(
            "/admin/translations/settings/batch",
            {
              create: [
                {
                  entity_type: "product_variant",
                  fields: ["title", "material"],
                  is_active: true,
                },
              ],
            },
            adminHeaders
          )

          const settingId = createResponse.data.created[0].id

          // Create translations with both fields translated
          const translationResponse = await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: "variant_4",
                  reference: "product_variant",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Titre français",
                    material: "Matériau français",
                  },
                },
              ],
            },
            adminHeaders
          )

          const translationId = translationResponse.data.created[0].id

          // Initially, translated_field_count should be 2
          const initialTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(initialTranslation.translated_field_count).toEqual(2)

          // Remove material field from the setting
          await api.post(
            "/admin/translations/settings/batch",
            {
              update: [
                {
                  id: settingId,
                  fields: ["title"],
                },
              ],
            },
            adminHeaders
          )

          // After removing material, translated_field_count should be 1
          const updatedTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(updatedTranslation.translated_field_count).toEqual(1)
        })
        it("should recompute translated_field_count for multiple translations when setting is updated", async () => {
          // Create a translation setting
          const createResponse = await api.post(
            "/admin/translations/settings/batch",
            {
              create: [
                {
                  entity_type: "product_variant",
                  fields: ["title"],
                  is_active: true,
                },
              ],
            },
            adminHeaders
          )

          const settingId = createResponse.data.created[0].id

          // Create multiple translations
          const translationResponse = await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: "variant_5",
                  reference: "product_variant",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Titre français",
                    material: "Matériau français",
                  },
                },
                {
                  reference_id: "variant_6",
                  reference: "product_variant",
                  locale_code: "de-DE",
                  translations: {
                    title: "Deutscher Titel",
                    material: "Deutsches Material",
                  },
                },
                {
                  reference_id: "variant_7",
                  reference: "product_variant",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Autre titre",
                    // material not translated
                  },
                },
              ],
            },
            adminHeaders
          )

          // Store translation IDs by reference_id and locale for easy lookup
          const translationIds = {
            variant5: translationResponse.data.created.find(
              (t: any) =>
                t.reference_id === "variant_5" && t.locale_code === "fr-FR"
            )!.id,
            variant6: translationResponse.data.created.find(
              (t: any) =>
                t.reference_id === "variant_6" && t.locale_code === "de-DE"
            )!.id,
            variant7: translationResponse.data.created.find(
              (t: any) =>
                t.reference_id === "variant_7" && t.locale_code === "fr-FR"
            )!.id,
          }

          // Initially, all should have translated_field_count = 1 (only title)
          const initialVariant5 =
            await translationModuleService.retrieveTranslation(
              translationIds.variant5
            )
          const initialVariant6 =
            await translationModuleService.retrieveTranslation(
              translationIds.variant6
            )
          const initialVariant7 =
            await translationModuleService.retrieveTranslation(
              translationIds.variant7
            )

          expect(initialVariant5.translated_field_count).toEqual(1)
          expect(initialVariant6.translated_field_count).toEqual(1)
          expect(initialVariant7.translated_field_count).toEqual(1)

          // Add material field to the setting
          const updateResponse = await api.post(
            "/admin/translations/settings/batch",
            {
              update: [
                {
                  id: settingId,
                  fields: ["title", "material"],
                },
              ],
            },
            adminHeaders
          )

          // Verify the setting was updated correctly
          expect(updateResponse.data.updated[0].fields).toEqual([
            "title",
            "material",
          ])

          // After update, translations with material should have count = 2, others = 1
          // Use listTranslations to get fresh data (may be filtered but count should be correct)
          const allUpdatedTranslations =
            await translationModuleService.listTranslations({
              reference: "product_variant",
            })

          const updatedVariant5 = allUpdatedTranslations.find(
            (t: any) => t.id === translationIds.variant5
          )
          const updatedVariant6 = allUpdatedTranslations.find(
            (t: any) => t.id === translationIds.variant6
          )
          const updatedVariant7 = allUpdatedTranslations.find(
            (t: any) => t.id === translationIds.variant7
          )

          // variant_5 and variant_6 have both fields translated
          expect(updatedVariant5.translated_field_count).toEqual(2)
          expect(updatedVariant6.translated_field_count).toEqual(2)
          // variant_7 only has title translated
          expect(updatedVariant7.translated_field_count).toEqual(1)
        })
        it("should recompute translated_field_count when both is_active and fields are updated", async () => {
          // Create a translation setting that is inactive
          const createResponse = await api.post(
            "/admin/translations/settings/batch",
            {
              create: [
                {
                  entity_type: "product_category",
                  fields: ["name"],
                  is_active: false,
                },
              ],
            },
            adminHeaders
          )

          const settingId = createResponse.data.created[0].id

          // Create translations with both fields translated
          const translationResponse = await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: "category_1",
                  reference: "product_category",
                  locale_code: "fr-FR",
                  translations: {
                    name: "Nom français",
                    description: "Description française",
                  },
                },
              ],
            },
            adminHeaders
          )

          const translationId = translationResponse.data.created[0].id

          // Initially, translated_field_count should be 0 since setting is inactive
          const initialTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(initialTranslation.translated_field_count).toEqual(0)

          // Activate the setting and add description field
          await api.post(
            "/admin/translations/settings/batch",
            {
              update: [
                {
                  id: settingId,
                  fields: ["name", "description"],
                  is_active: true,
                },
              ],
            },
            adminHeaders
          )

          // After update, translated_field_count should be 2 (both fields are translated)
          const updatedTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(updatedTranslation.translated_field_count).toEqual(2)
        })
        it("should handle translations with partial field translations correctly", async () => {
          // Create a translation setting with two fields
          const createResponse = await api.post(
            "/admin/translations/settings/batch",
            {
              create: [
                {
                  entity_type: "product_variant",
                  fields: ["title", "material"],
                  is_active: true,
                },
              ],
            },
            adminHeaders
          )

          const settingId = createResponse.data.created[0].id

          // Create translation with only one field translated
          const translationResponse = await api.post(
            "/admin/translations/batch",
            {
              create: [
                {
                  reference_id: "variant_8",
                  reference: "product_variant",
                  locale_code: "fr-FR",
                  translations: {
                    title: "Titre français",
                    // material not translated
                  },
                },
              ],
            },
            adminHeaders
          )

          const translationId = translationResponse.data.created[0].id

          // Initially, translated_field_count should be 1 (only title is translated)
          const initialTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(initialTranslation.translated_field_count).toEqual(1)

          // Remove title from the setting (only material remains)
          await api.post(
            "/admin/translations/settings/batch",
            {
              update: [
                {
                  id: settingId,
                  fields: ["material"],
                },
              ],
            },
            adminHeaders
          )

          // After update, translated_field_count should be 0 (material is not translated)
          const updatedTranslation =
            await translationModuleService.retrieveTranslation(translationId)
          expect(updatedTranslation.translated_field_count).toEqual(0)
        })
}
