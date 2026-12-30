# p10 Translation - Upstream Contracts

Source: Medusa 2.25.6 integration tests and route handlers.
Spec files: translation/admin/translation.spec.ts, translation/admin/translation-settings.spec.ts, translation/admin/locale.spec.ts.
Route handlers: packages/medusa/src/api/admin/translations/, packages/medusa/src/api/admin/locales/.

Total declarations: 61 (translation.spec.ts: 30, translation-settings.spec.ts: 23, locale.spec.ts: 8).

---

## Cluster 1: Translation listing and filtering (GET /admin/translations)

| # | Spec file:line | Declaration | Method & path | Request shape | Asserted response | Status |
|---|---|---|---|---|---|---|
| 1 | translation.spec.ts:46 | should list translations (empty initially) | GET /admin/translations | no params | {translations:[], count:0, offset:0, limit:20} | 200 |
| 2 | translation.spec.ts:60 | should list translations after creating some | GET /admin/translations (after batch create) | no params | translations length 2, count 2, arrayContaining both reference/locale/translations | 200 |
| 3 | translation.spec.ts:117 | should filter translations by reference_id | GET /admin/translations?reference_id=prod_1 | query: reference_id | translations length 1, [0].reference_id = "prod_1" | 200 |
| 4 | translation.spec.ts:149 | should filter translations by reference | GET /admin/translations?reference=product_category | query: reference | translations length 1, [0].reference = "product_category" | 200 |
| 5 | translation.spec.ts:183 | should filter translations by locale_code | GET /admin/translations?locale_code=de-DE | query: locale_code | translations length 1, [0].locale_code = "de-DE" | 200 |
| 6 | translation.spec.ts:215 | should filter translations by multiple criteria | GET /admin/translations?reference_id=prod_1&locale_code=fr-FR | query: reference_id + locale_code | translations length 1, objectContaining {reference_id, locale_code, translations} | 200 |
| 7 | translation.spec.ts:259 | should support pagination | GET /admin/translations?limit=2&offset=0 | query: limit, offset | translations length 2, count 3, limit 2, offset 0; second page length 1, offset 2 | 200 |
| 8 | translation.spec.ts:308 | should filter translations using q parameter (JSONB search) | GET /admin/translations?q=chaussures | query: q | translations length 1, [0].reference_id = "prod_1" | 200 |

**Route handler contract** (admin/translations/route.ts):
- Uses query.graph with entity "translation", fields from req.queryConfig.fields, filters from req.filterableFields, pagination from req.queryConfig.pagination.
- Response: `{ translations, count, offset, limit }` where count/offset/limit come from metadata.
- Default pagination: limit=20, offset=0.
- Validator (AdminGetTranslationsParams): q (string, optional), reference_id (string|string[], optional), reference (string, optional), locale_code (string, optional).

**Translation record shape**: `{ id, reference_id, reference, locale_code, translations }` where translations is `Record<string, string>`.
- Default fields: `["id", "reference_id", "reference", "locale_code", "translations"]`.

---

## Cluster 2: Translation batch CRUD (POST /admin/translations/batch)

| # | Spec file:line | Declaration | Method & path | Request body shape | Asserted response | Status |
|---|---|---|---|---|---|---|
| 9 | translation.spec.ts:349 | should create a single translation | POST /admin/translations/batch | {create:[{reference_id, reference, locale_code, translations:{title}}]} | {created:[{id: /^trans_/, reference_id, reference, locale_code, translations}]} | 200 |
| 10 | translation.spec.ts:382 | should create multiple translations | POST /admin/translations/batch | {create:[3 items: product fr-FR, product de-DE, product_variant fr-FR]} | {created: length 3} | 200 |
| 11 | translation.spec.ts:414 | should create translations for different entity types | POST /admin/translations/batch | {create:[product, product_category, product_collection]} | {created: length 3, arrayContaining references} | 200 |
| 12 | translation.spec.ts:455 | should update an existing translation | POST /admin/translations/batch | {update:[{id, translations:{title}}]} | {updated:[{id, translations:{title:"Nouveau titre"}}]} | 200 |
| 13 | translation.spec.ts:496 | should update multiple translations | POST /admin/translations/batch | {update:[{id, translations}, {id, translations}]} | {updated: length 2} | 200 |
| 14 | translation.spec.ts:537 | should delete a translation | POST /admin/translations/batch | {delete:[translationId]} | {deleted:{ids:[id], object:"translation", deleted:true}} | 200 |
| 15 | translation.spec.ts:577 | should delete multiple translations | POST /admin/translations/batch | {delete:[id1, id2]} | {deleted:{ids: length 2}} | 200 |
| 16 | translation.spec.ts:615 | should handle create, update, and delete in a single batch | POST /admin/translations/batch | {create:[...], update:[...], delete:[...]} | {created:1, updated:1, deleted.ids contains target} | 200 |
| 17 | translation.spec.ts:675 | should keep created and updated separate when both are returned in one batch | POST /admin/translations/batch | {create:[5 fresh], update:[5 seeded ids]} | created length 5, updated length 5, no overlap in ids, created have prod_frais_ prefix, updated titles start with "Mis a jour" | 200 |

**Route handler contract** (admin/translations/batch/route.ts):
- Runs batchTranslationsWorkflow with {create, update, delete}.
- Re-fetches created+updated by id set from query.graph.
- Response: `{ created: Translation[], updated: Translation[], deleted: {ids: string[], object: "translation", deleted: true} }`.
- Validator (AdminBatchTranslations): createBatchBody(AdminCreateTranslation, AdminUpdateTranslation).
  - AdminCreateTranslation: {reference_id: string, reference: string, locale_code: string, translations: Record<string, string>}.
  - AdminUpdateTranslation: {id: string, reference_id?: string, reference?: string, locale_code?: string, translations?: Record<string, string>}.
- Body size limit: DEFAULT_BATCH_ENDPOINTS_SIZE_LIMIT.

---

## Cluster 3: Translation statistics (GET /admin/translations/statistics)

| # | Spec file:line | Declaration | Method & path | Request shape | Asserted response | Status |
|---|---|---|---|---|---|---|
| 18 | translation.spec.ts:739 | should return statistics for entity types with no translations | GET /admin/translations/statistics?locales=en-US&locales=fr-FR&entity_types=product | query: locales (multi), entity_types (multi) | {statistics:{product:{expected:16, translated:0, missing:16, by_locale:{"en-US":{expected:8,translated:0,missing:8},"fr-FR":{...}}}}} | 200 |
| 19 | translation.spec.ts:765 | should return statistics with partial translations | GET /admin/translations/statistics?locales=fr-FR&entity_types=product | query | {statistics:{product:{expected:8, translated:3, missing:5, by_locale:{"fr-FR":{expected:8,translated:3,missing:5}}}}} | 200 |
| 20 | translation.spec.ts:817 | should return statistics for multiple entity types | GET /admin/translations/statistics?locales=fr-FR&entity_types=product&entity_types=product_variant | query | product: {expected:4, translated:4, missing:0}, product_variant: {expected:4, translated:1, missing:3} | 200 |
| 21 | translation.spec.ts:882 | should return statistics for multiple locales | GET /admin/translations/statistics?locales=fr-FR&locales=de-DE&entity_types=product | query | product: expected 8, translated 3, missing 5; by_locale fr-FR: {4,2,2}, de-DE: {4,1,3} | 200 |
| 22 | translation.spec.ts:936 | should return zeros for unknown entity types | GET /admin/translations/statistics?locales=fr-FR&entity_types=unknown_entity | query | {statistics:{unknown_entity:{expected:0, translated:0, missing:0, by_locale:{"fr-FR":{0,0,0}}}}} | 200 |
| 23 | translation.spec.ts:953 | should validate required fields | GET /admin/translations/statistics (missing locales or entity_types) | query missing required params | 400 | 400 |

**Route handler contract** (admin/translations/statistics/route.ts):
- Validator: AdminTranslationStatisticsParams: {locales: string|string[] (required), entity_types: string|string[] (required)} - both normalized to arrays via transform.
- Counts entities via query.graph for each entity_type (catches "service not found" -> count 0).
- Calls translationService.getStatistics({locales, entities}).
- Response: `{ statistics: Record<string, {expected, translated, missing, by_locale: Record<string, {expected, translated, missing>}>> }`.
- Statistics computation: expected = entity_count * translatable_field_count * locale_count. translated = count of matching translation fields. missing = expected - translated.

---

## Cluster 4: Translation entities (GET /admin/translations/entities)

| # | Spec file:line | Declaration | Method & path | Request shape | Asserted response | Status |
|---|---|---|---|---|---|---|
| 24 | translation.spec.ts:978 | should return entities with only translatable fields | GET /admin/translations/entities?type=product | query: type | {data:[2 items with id, title, description, material; no status], count:2, offset:0, limit:20} | 200 |
| 25 | translation.spec.ts:1015 | should return empty array for unknown entity type | GET /admin/translations/entities?type=unknown_entity | query: type | {data:[], count:0} | 200 |
| 26 | translation.spec.ts:1026 | should return empty array for a non-translatable entity type | GET /admin/translations/entities?type=order | query: type | {data:[], count:0} | 200 |
| 27 | translation.spec.ts:1042 | should return empty array for entity type with inactive translation settings | GET /admin/translations/entities?type=product (after deactivating setting) | query: type | {data:[], count:0} | 200 |
| 28 | translation.spec.ts:1066 | should support pagination | GET /admin/translations/entities?type=product&limit=2&offset=0 | query: type, limit, offset | data length 2, count 5, limit 2, offset 0; second page length 2, offset 2 | 200 |
| 29 | translation.spec.ts:1097 | should return product variants with their translatable fields | GET /admin/translations/entities?type=product_variant | query: type | {data:[2 items with id, title; no manage_inventory], count:2} | 200 |
| 30 | translation.spec.ts:1125 | should validate required type parameter | GET /admin/translations/entities (no type) | no type param | 400 | 400 |

**Route handler contract** (admin/translations/entities/route.ts):
- Validator: AdminTranslationEntitiesParams: createFindParams({limit:20, offset:0}).merge({type: string (required), id?: string|string[]}).
- Looks up translation_settings for the type with is_active=true.
- If no active settings found: returns {data:[], count:0, offset:0, limit:0}.
- Fetches entities of the given type with fields ["id", ...translatableFields].
- Attaches translations array to each entity.
- Response: `{ data: Entity[], count, offset, limit }`.

---

## Cluster 5: Translation settings batch CRUD (POST /admin/translations/settings/batch)

| # | Spec file:line | Declaration | Method & path | Request body shape | Asserted response | Status |
|---|---|---|---|---|---|---|
| 31 | translation-settings.spec.ts:52 | should create a single translation setting | POST /admin/translations/settings/batch | {create:[{entity_type, fields:[], is_active}]} | {created:[{id, entity_type, fields, is_active, created_at, updated_at}]} | 200 |
| 32 | translation-settings.spec.ts:81 | should create multiple translation settings | POST /admin/translations/settings/batch | {create:[3 items]} | {created: length 3, arrayContaining entity_types and fields} | 200 |
| 33 | translation-settings.spec.ts:131 | should update an existing translation setting | POST /admin/translations/settings/batch | {update:[{id, entity_type, fields}]} | {updated:[{id, entity_type, fields:[title,material], is_active:true}]} | 200 |
| 34 | translation-settings.spec.ts:174 | should update multiple translation settings | POST /admin/translations/settings/batch | {update:[{id, fields}, {id, is_active}]} | {updated: length 2, arrayContaining fields and is_active changes} | 200 |
| 35 | translation-settings.spec.ts:235 | should delete a translation setting | POST /admin/translations/settings/batch | {delete:[settingId]} | {deleted:{ids:[id], object:"translation_settings", deleted:true}} | 200 |
| 36 | translation-settings.spec.ts:268 | should delete multiple translation settings | POST /admin/translations/settings/batch | {delete:[3 ids]} | {deleted:{ids: length 3, object:"translation_settings", deleted:true}} | 200 |
| 37 | translation-settings.spec.ts:312 | should handle deleting with empty array | POST /admin/translations/settings/batch | {delete:[]} | {deleted:{ids:[], object:"translation_settings", deleted:true}} | 200 |
| 38 | translation-settings.spec.ts:331 | should handle create, update, and delete in a single batch | POST /admin/translations/settings/batch | {create:[1], update:[1], delete:[1]} | {created:1, updated:1, deleted.ids contains target} | 200 |
| 39 | translation-settings.spec.ts:400 | should handle empty batch request | POST /admin/translations/settings/batch | {create:[], update:[], delete:[]} | {created:[], updated:[], deleted:{ids:[]}} | 200 |
| 40 | translation-settings.spec.ts:419 | should reject non-translatable entity types | POST /admin/translations/settings/batch | {create:[{entity_type:"NonExistentEntity"}]} | 400, message contains "NonExistentEntity is not a translatable entity" | 400 |
| 41 | translation-settings.spec.ts:443 | should reject invalid fields for translatable entities | POST /admin/translations/settings/batch | {create:[{entity_type:"product_variant", fields:["title","invalid_field","another_invalid"]}]} | 400, message contains "product_variant", "invalid_field", "another_invalid" | 400 |
| 42 | translation-settings.spec.ts:465 | should reject multiple invalid settings in a single batch | POST /admin/translations/settings/batch | {create:[{entity_type:"NonExistentEntity"}, {entity_type:"product_variant", fields:["invalid_field"]}]} | 400, message contains both errors | 400 |
| 43 | translation-settings.spec.ts:495 | should accept valid fields for translatable entities | POST /admin/translations/settings/batch | {create:[product_variant, product_category, product_collection]} | {created: length 3} | 200 |

**Route handler contract** (admin/translations/settings/batch/route.ts):
- Runs batchTranslationSettingsWorkflow with {create, update, delete}.
- Response: `{ created: Setting[], updated: Setting[], deleted: {ids: string[], object: "translation_settings", deleted: true} }`.
- Validator (AdminBatchTranslationSettings): createBatchBody(AdminCreateTranslationSettings, AdminUpdateTranslationSettings).
  - AdminCreateTranslationSettings: {entity_type: string, fields: string[], is_active?: boolean}.
  - AdminUpdateTranslationSettings: {id: string, entity_type?: string, fields?: string[], is_active?: boolean}.
- Validation: entity_type must be a known translatable entity; fields must be valid for that entity type.

---

## Cluster 6: Translation settings listing (GET /admin/translations/settings)

| # | Spec file:line | Declaration | Method & path | Request shape | Asserted response | Status |
|---|---|---|---|---|---|---|
| 44 | translation-settings.spec.ts:554 | should return all translation settings | GET /admin/translations/settings | no params | {translation_settings:{product_variant:{id, fields:["title"], inactive_fields:["material"], is_active:true}, product_category:{...}, product_collection:{fields:[], inactive_fields:["title"], is_active:false}}} | 200 |
| 45 | translation-settings.spec.ts:583 | should return translation settings for a specific entity type | GET /admin/translations/settings?entity_type=product_variant | query: entity_type | {translation_settings:{product_variant:{...}}} | 200 |

**Route handler contract** (admin/translations/settings/route.ts):
- Validator: AdminTranslationSettingsParams: {entity_type?: string, is_active?: booleanString}.
- Calls translationService.getTranslatableFields and getInactiveTranslatableFields.
- Response: `{ translation_settings: Record<string, {id, fields, inactive_fields, is_active}> }`.
- Active setting shows its active fields; inactive setting shows fields:[], inactive_fields:[all].

---

## Cluster 7: translated_field_count recomputation (DB invariant tests)

| # | Spec file:line | Declaration | Method & path | Invariant checked | Status |
|---|---|---|---|---|---|
| 46 | translation-settings.spec.ts:608 | should recompute translated_field_count when setting is activated | POST settings/batch update is_active:true | translated_field_count goes from 0 to 2 after activation | 200 |
| 47 | translation-settings.spec.ts:672 | should recompute translated_field_count when setting is deactivated | POST settings/batch update is_active:false | translated_field_count goes from 2 to 0 after deactivation | 200 |
| 48 | translation-settings.spec.ts:736 | should recompute translated_field_count when fields are added to setting | POST settings/batch update fields:["title","material"] | translated_field_count goes from 1 to 2 | 200 |
| 49 | translation-settings.spec.ts:800 | should recompute translated_field_count when fields are removed from setting | POST settings/batch update fields:["title"] | translated_field_count goes from 2 to 1 | 200 |
| 50 | translation-settings.spec.ts:864 | should recompute translated_field_count for multiple translations when setting is updated | POST settings/batch update fields | Per-translation counts: variant_5=2, variant_6=2, variant_7=1 | 200 |
| 51 | translation-settings.spec.ts:997 | should recompute translated_field_count when both is_active and fields are updated | POST settings/batch update {fields, is_active} | translated_field_count goes from 0 to 2 | 200 |
| 52 | translation-settings.spec.ts:1062 | should handle translations with partial field translations correctly | POST settings/batch update fields:["material"] | translated_field_count goes from 1 to 0 (material not translated) | 200 |

**DB invariant**: `translation.translated_field_count` = count of keys in `translation.translations` that are in the active `translation_settings.fields` for the matching entity_type, and only when `translation_settings.is_active` is true. When settings change, all matching translation rows must be recomputed.

---

## Cluster 8: Locale listing (GET /admin/locales)

| # | Spec file:line | Declaration | Method & path | Request shape | Asserted response | Status |
|---|---|---|---|---|---|---|
| 53 | locale.spec.ts:24 | should list all default locales | GET /admin/locales | no params | {locales: length >= 45, count >= 45, arrayContaining en-US, fr-FR, de-DE, es-ES, ja-JP with names} | 200 |
| 54 | locale.spec.ts:56 | should filter locales by code | GET /admin/locales?code=en-US | query: code | {locales: length 1, [0]:{code:"en-US", name:"English (United States)"}} | 200 |
| 55 | locale.spec.ts:72 | should filter locales by multiple codes | GET /admin/locales?code[]=en-US&code[]=fr-FR&code[]=de-DE | query: code[] (multi) | {locales: length 3, arrayContaining all three} | 200 |
| 56 | locale.spec.ts:89 | should filter locales using q parameter | GET /admin/locales?q=french | query: q | {locales: length >= 1, arrayContaining fr-FR} | 200 |
| 57 | locale.spec.ts:107 | should support pagination | GET /admin/locales?limit=5&offset=0 | query: limit, offset | locales length 5, limit 5, offset 0, count >= 45; second page length 5, offset 5, no overlap | 200 |
| 58 | locale.spec.ts:136 | should return locales with expected fields | GET /admin/locales?code=en-US | query: code | locales[0] has "code" and "name" properties | 200 |

**Route handler contract** (admin/locales/route.ts):
- Uses query.graph with entity "locale", filters from req.filterableFields, fields from req.queryConfig.fields, pagination from req.queryConfig.pagination.
- Response: `{ locales, count, offset, limit }`.
- Validator: AdminGetLocalesParams: createFindParams({offset:0, limit:200}).merge({q?: string, code?: string|string[]}).
- Default fields: ["code", "name"].

---

## Cluster 9: Locale retrieval (GET /admin/locales/:code)

| # | Spec file:line | Declaration | Method & path | Request shape | Asserted response | Status |
|---|---|---|---|---|---|---|
| 59 | locale.spec.ts:149 | should retrieve a locale by code | GET /admin/locales/en-US | path param: code | {locale:{code:"en-US", name:"English (United States)"}} | 200 |
| 60 | locale.spec.ts:161 | should retrieve different locales by code | GET /admin/locales/{fr-FR,de-DE,ja-JP} | path param: code | Each returns correct {locale:{code, name}} | 200 |
| 61 | locale.spec.ts:190 | should return 404 for non-existent locale | GET /admin/locales/xx-XX | path param: code (invalid) | 404 | 404 |

**Route handler contract** (admin/locales/[code]/route.ts):
- Uses query.graph with entity "locale", filters: {code: req.params.code}.
- If not found: throws MedusaError NOT_FOUND.
- Response: `{ locale: {code, name} }`.
- Default fields: ["code", "name"].

---

## Response shape notes

### Translation record
```json
{
  "id": "trans_...",
  "reference_id": "prod_123",
  "reference": "product",
  "locale_code": "fr-FR",
  "translations": { "title": "...", "description": "..." }
}
```

### Translation batch response
```json
{
  "created": [Translation],
  "updated": [Translation],
  "deleted": { "ids": ["trans_..."], "object": "translation", "deleted": true }
}
```

### Translation settings response (GET)
```json
{
  "translation_settings": {
    "product_variant": {
      "id": "...",
      "fields": ["title"],
      "inactive_fields": ["material"],
      "is_active": true
    }
  }
}
```

### Translation settings batch response
```json
{
  "created": [Setting],
  "updated": [Setting],
  "deleted": { "ids": ["..."], "object": "translation_settings", "deleted": true }
}
```
Setting shape: `{ id, entity_type, fields: string[], is_active: boolean, created_at, updated_at }`.

### Translation statistics response
```json
{
  "statistics": {
    "product": {
      "expected": 16,
      "translated": 3,
      "missing": 13,
      "by_locale": {
        "en-US": { "expected": 8, "translated": 0, "missing": 8 },
        "fr-FR": { "expected": 8, "translated": 3, "missing": 5 }
      }
    }
  }
}
```
- `expected` = entity_count * translatable_field_count * locale_count.
- Product has 4 translatable fields (title, description, subtitle, material).
- Product variant has 2 translatable fields (title, material).

### Translation entities response
```json
{
  "data": [{ "id": "...", "title": "...", "description": "...", "translations": [...] }],
  "count": 2,
  "offset": 0,
  "limit": 20
}
```
- Only translatable fields are included (no status, manage_inventory, etc.).
- Empty array for unknown, non-translatable, or inactive entity types.

### Locale record
```json
{ "code": "en-US", "name": "English (United States)" }
```

### Locale list response
```json
{ "locales": [Locale], "count": N, "offset": 0, "limit": 200 }
```

### Locale single response
```json
{ "locale": { "code": "...", "name": "..." } }
```

---

## Auth and policy notes

- All endpoints require admin authentication (adminHeaders).
- Translation routes use PolicyOperation read for GET, and create/update/delete for POST batch.
- Translation settings routes use a separate `translation_setting` policy entity.
- Locale routes use `store_locale` policy entity with read operation.
- The statistics endpoint requires both `locales` and `entity_types` query parameters (400 if missing).
- The entities endpoint requires the `type` query parameter (400 if missing).
