// Pinned upstream text for the native translation settings suite: the two reads of the
// translatable-field document. Byte-exact Medusa v2.25.6 (commit 099ee0fc6e36300f7b5d654fbfd157ab573014e9) bodies from
// integration-tests/http/__tests__/translation/admin/translation-settings.spec.ts:554-598, recorded in
// ./settings-reads.ranges.json and verified by ./source-check.mjs. The suite's beforeEach files the same
// three rows the spec's own beforeEach files at translation-settings.spec.ts:526-553.
import {it} from "node:test"
import {expect} from "expect"

export function cases({api,adminHeaders}) {
        it("should return all translation settings", async () => {
          const response = await api.get(
            "/admin/translations/settings",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.translation_settings).toEqual({
            product_variant: expect.objectContaining({
              id: expect.any(String),
              fields: ["title"],
              inactive_fields: ["material"],
              is_active: true,
            }),
            product_category: expect.objectContaining({
              id: expect.any(String),
              fields: ["name", "description"],
              inactive_fields: [],
              is_active: true,
            }),
            product_collection: expect.objectContaining({
              id: expect.any(String),
              fields: [],
              inactive_fields: ["title"],
              is_active: false,
            }),
          })
        })
        it("should return translation settings for a specific entity type", async () => {
          const response = await api.get(
            "/admin/translations/settings?entity_type=product_variant",
            adminHeaders
          )

          expect(response.status).toEqual(200)
          expect(response.data.translation_settings).toEqual({
            product_variant: expect.objectContaining({
              id: expect.any(String),
              fields: ["title"],
              inactive_fields: ["material"],
              is_active: true,
            }),
          })
        })
}
