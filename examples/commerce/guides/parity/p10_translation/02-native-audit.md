# p10 Translation / Locales / Settings / Statistics -- Native Audit

## Scope

Three upstream Medusa 2.25.6 integration specs:
- `translation/admin/translation.spec.ts` (30 declarations)
- `translation/admin/translation-settings.spec.ts` (22 declarations)
- `translation/admin/locale.spec.ts` (9 declarations)

Total: 61 declarations.

## Existing native files (owned by other lanes, READ-ONLY for p10)

### Blood check files
- `native/admin/pricing/translations.blood` -- `pricing_translations_study()` exercises scalar and grouped translation CRUD, batch, tenant isolation, filtering, deletion.
- `native/admin/pricing/locales.blood` -- `pricing_locales_study()` exercises locale creation, listing, single retrieval, currency catalog, translation settings batch, entities listing, statistics, tenant isolation.

### SQL function files
- `native/admin/pricing/translations.sql` (lines 1-449)
- `native/admin/pricing/locales.sql` (lines 1-749)

### Route wiring (admin/operations.blood, admin/routes.blood)
All 13 translation/locale admin routes are registered:
- `GET /admin/translations` -> `shop.api_get_translations`
- `GET /admin/translations/{id}` -> `shop.api_get_translations_one`
- `POST /admin/translations` -> `shop.api_post_translations`
- `POST /admin/translations/{id}` -> `shop.api_post_translations_one`
- `DELETE /admin/translations/{id}` -> `shop.api_delete_translations_one`
- `POST /admin/translations/batch` -> `shop.api_post_translations_batch`
- `GET /admin/translations/settings` -> `shop.api_localecfg_settings`
- `POST /admin/translations/settings/batch` -> `shop.api_localecfg_settings_batch`
- `GET /admin/translations/entities` -> `shop.api_localecfg_entities`
- `GET /admin/translations/statistics` -> `shop.api_localecfg_statistics`
- `GET /admin/locales` -> `shop.api_get_locales`
- `GET /admin/locales/{id}` -> `shop.api_get_locales_id`
- `POST /admin/locales` -> `shop.api_locales_create`

## Existing shop SQL function names (do not duplicate)

### translations.sql
- `shop.pricing_translations_locale(code text) -> text`
- `shop.pricing_translations_address(kind text, item text, loc text) -> text`
- `shop.pricing_translations_group(rid text) -> text[]`
- `shop.pricing_translations_scalar_key(rid text, loc text) -> text[]`
- `shop.pricing_translations_scalar_doc(row_data, rid, member) -> jsonb`
- `shop.pricing_translations_group_doc(row_data, item) -> jsonb`
- `shop.pricing_translations_find_scalar(t, rid) -> (row_data, member)`
- `shop.pricing_translations_check_scalar(body, has_id) -> void`
- `shop.pricing_translations_put(t, kind, item, loc, words, append) -> translation`
- `shop.pricing_translations_remove(row_data, member) -> void`
- `shop.pricing_translations_write_scalar(t, rid, body, mode) -> jsonb`
- `shop.pricing_translations_filters(body, member, grammar) -> text[]`
- `shop.pricing_translations_check_group(kind, item, loc, words) -> void`
- `shop.pricing_translations_group_row(t, parts) -> translation`
- `shop.api_get_translations(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_get_translations_one(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_post_translations(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_post_translations_one(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_delete_translations_one(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_post_translations_batch(t, who, rid, sub_id, third_id, body) -> jsonb`

### locales.sql
- `shop.pricing_locales_valid(code text) -> boolean`
- `shop.pricing_locales_registered(t, sought) -> boolean`
- `shop.api_locales_create(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.pricing_locales_projection(selection, defaults, allowed) -> text[]`
- `shop.pricing_locales_project(doc, fields) -> jsonb`
- `shop.pricing_locales_page(value, fallback, lower, upper) -> integer`
- `shop.pricing_locales_values(value, maximum) -> text[]`
- `shop.pricing_locales_catalog(t, sought, body, currency, single) -> jsonb`
- `shop.api_get_locales(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_get_locales_id(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_get_currencies(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_get_currencies_id(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.pricing_locales_registry(kind text) -> text[]`
- `shop.pricing_locales_setting_document(s, kind, listing) -> jsonb`
- `shop.api_localecfg_settings(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_localecfg_settings_batch(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.pricing_locales_entity_rows(t, kind) -> TABLE(id, reference_id, document)`
- `shop.pricing_locales_active_fields(t, kind) -> text[]`
- `shop.api_localecfg_entities(t, who, rid, sub_id, third_id, body) -> jsonb`
- `shop.api_localecfg_statistics(t, who, rid, sub_id, third_id, body) -> jsonb`

## Per-capability audit

### 1. GET /admin/locales (locale.spec.ts declarations 1-6) -- COVERED

File: `native/admin/pricing/locales.sql` lines 308-410, function `shop.pricing_locales_catalog`
Blood: `native/admin/pricing/locales.blood` lines 13-22

Response fields: `{locales: [{code, name}], count, offset, limit}`. Supports `code[]` multi-filter, `q` search, `fields` projection, `order` sorting, `limit`/`offset` pagination. Returns 52 catalog locales from the seed. Tenant isolation via `pricing_locales_registered`. Anonymous/shopper denial verified at locales.blood:7-8.

### 2. GET /admin/locales/:code (locale.spec.ts declarations 7-9) -- COVERED

File: `native/admin/pricing/locales.sql` lines 417-420, function `shop.api_get_locales_id`
Blood: `native/admin/pricing/locales.blood` lines 16-19

Response: `{locale: {code, name}}`. Returns 404 for unknown codes. Tenant isolation at line 13 (`second-admin` gets 404).

### 3. POST /admin/locales (not in upstream specs but registered) -- COVERED

File: `native/admin/pricing/locales.sql` lines 228-255, function `shop.api_locales_create`
Blood: `native/admin/pricing/locales.blood` lines 10-12

Creates tenant-scoped locale registration. Returns 409 on duplicate.

### 4. GET /admin/translations (translation.spec.ts declarations 1-8) -- COVERED

File: `native/admin/pricing/translations.sql` lines 198-246, function `shop.api_get_translations`
Blood: `native/admin/pricing/translations.blood` lines 44-50

Response: `{translations: [...], count, limit, offset}`. Supports `q` (ILIKE search), `reference`, `reference_id`, `locale_code` filters, pagination. Tenant-scoped via `starts_with(reference_id, t || ':')`. Returns grouped documents with `id, reference, reference_id, locale_code, translations, created_at, updated_at`.

### 5. GET /admin/translations/{id} (not directly in upstream specs) -- COVERED

File: `native/admin/pricing/translations.sql` lines 248-268, function `shop.api_get_translations_one`

Supports both grouped IDs (`trans_{ref}-{item}--{locale}`) and scalar IDs.

### 6. POST /admin/translations (scalar create, not in upstream specs) -- COVERED

File: `native/admin/pricing/translations.sql` lines 270-275

### 7. POST /admin/translations/{id} (scalar update, not in upstream specs) -- COVERED

File: `native/admin/pricing/translations.sql` lines 277-282

### 8. DELETE /admin/translations/{id} (not in upstream specs) -- COVERED

File: `native/admin/pricing/translations.sql` lines 284-294

### 9. POST /admin/translations/batch (translation.spec.ts declarations 9-17) -- COVERED

File: `native/admin/pricing/translations.sql` lines 319-448, function `shop.api_post_translations_batch`
Blood: `native/admin/pricing/translations.blood` lines 27-58

Handles two formats:
- `{translations: [{id, locale, value}]}` -- scalar upsert array
- `{create: [{reference, reference_id, locale_code, translations}], update: [{id, translations}], delete: [id]}` -- grouped CRUD

Response for grouped: `{created: [...], updated: [...], deleted: {ids, object, deleted}}`. Advisory lock, 32-item limit, tenant isolation, conflict detection (409), duplicate ID rejection (400).

### 10. GET /admin/translations/statistics (translation.spec.ts declarations 18-23) -- PARTIAL

File: `native/admin/pricing/locales.sql` lines 691-748, function `shop.api_localecfg_statistics`
Blood: `native/admin/pricing/locales.blood` lines 51-53, 63-64

Response: `{statistics: {locale: {kind: {expected, translated, missing, coverage, by_locale}}}}`. Requires both `locales` and `entity_types` parameters (400 otherwise).

**Gap**: The field registry (`pricing_locales_registry` at locales.sql:432-444) maps `product -> ['title']` only. Medusa uses 4 product fields: `title, subtitle, description, material`. This means:
- Statistics expected counts differ (native: 1 field per product, Medusa: 4 fields)
- Upstream test at translation.spec.ts:754 expects `2 products x 4 fields x 2 locales = 16` but native would compute `2 x 1 x 2 = 4`
- Similarly for product_variant: native has `['title','material']` (2 fields), matching Medusa's 2 fields
- For product_category: native has `['name','description']` (2 fields), matching Medusa

Declarations 18-22 are PARTIAL because the route works but the expected counts differ for products. Declaration 23 (validation) is COVERED.

### 11. GET /admin/translations/entities (translation.spec.ts declarations 24-30) -- PARTIAL

File: `native/admin/pricing/locales.sql` lines 638-689, function `shop.api_localecfg_entities`
Helper: `native/admin/pricing/locales.sql` lines 597-629, function `pricing_locales_entity_rows`

Response: `{data: [{id, ...translatable_fields, translations: [{locale, ...}]}], count, offset, limit}`.

**Gap**: For products, `pricing_locales_entity_rows` returns only `jsonb_build_object('title', p.title)`. Medusa returns title, subtitle, description, material. Upstream test at translation.spec.ts:1008-1012 expects `entity.description` and `entity.material` to be defined. Native would omit them.

Declaration 24 is PARTIAL. Declarations 25-30 are COVERED (unknown entity returns empty, non-translatable returns empty, inactive settings returns empty, pagination works, variants return title+material, type validation works).

### 12. GET /admin/translations/settings (translation-settings.spec.ts declarations 14-15) -- COVERED

File: `native/admin/pricing/locales.sql` lines 468-490, function `shop.api_localecfg_settings`
Blood: `native/admin/pricing/locales.blood` lines 46-47, 71

Response: `{translation_settings: {kind: {id, fields, inactive_fields, is_active}}}`. Supports `entity_type` and `is_active` filters. Tenant-scoped. Inactive settings show empty fields in listing mode.

### 13. POST /admin/translations/settings/batch (translation-settings.spec.ts declarations 1-9, 13) -- COVERED

File: `native/admin/pricing/locales.sql` lines 492-595, function `shop.api_localecfg_settings_batch`
Blood: `native/admin/pricing/locales.blood` lines 39-48, 69, 76-79

Handles `{create: [{entity_type, fields, is_active}], update: [{id, fields?, is_active?}], delete: [kind]}`. Response: `{created, updated, deleted: {ids, object, deleted}}`. Field validation against `pricing_locales_registry`. Tenant-scoped with advisory lock. Empty arrays accepted.

### 14. POST /admin/translations/settings/batch validation (translation-settings.spec.ts declarations 10-12) -- PARTIAL

The native code rejects non-translatable entity types (400) and invalid fields (400) via `pricing_locales_registry` lookup and `<@` array containment check. However, the error messages are generic `shop.reject(400)` rather than Medusa's specific format:
- Medusa: `"NonExistentEntity is not a translatable entity"`
- Medusa: lists `"invalid_field"` and `"another_invalid"` in the message

The native code returns 400 without these specific messages. Upstream tests check `response.data.message.toContain(...)`.

### 15. translated_field_count recomputation (translation-settings.spec.ts declarations 16-22) -- MISSING

Seven upstream declarations test that when translation settings change (activate, deactivate, add fields, remove fields, combined changes), the `translated_field_count` column on existing `public.translation` rows is recomputed to reflect only the currently active fields.

The native code does NOT implement this. When `api_localecfg_settings_batch` updates a setting, it changes the `translation_settings` row but does not update `translated_field_count` on any `public.translation` rows. The `translated_field_count` is only set during translation writes (`pricing_translations_put` at translations.sql:118-122) based on the actual translation content, not filtered by active settings.

In Medusa, activating a setting recomputes `translated_field_count` to count only fields that are both translated and in the active field list. Deactivating sets it to 0. The native code has no trigger or post-update hook for this.

## Summary counts

| Category | Count | Declarations |
|---|---|---|
| COVERED | 45 | Locale list/get/create, translation list/get/create/update/delete, batch CRUD, settings list/batch CRUD, entities edge cases, statistics validation |
| PARTIAL | 9 | Statistics field registry mismatch (5), entities missing product fields (1), validation error messages (3) |
| MISSING | 7 | translated_field_count recomputation on settings change (7) |
| **Total** | **61** | |

## What the native implementation does NOT do versus Medusa

1. **translated_field_count recomputation** -- When translation settings are activated, deactivated, or have their fields changed, Medusa updates `translated_field_count` on all affected translation rows to reflect only the intersection of translated fields and active setting fields. The native code never touches `translated_field_count` after the initial translation write. (7 declarations)

2. **Product entity field completeness** -- `pricing_locales_entity_rows` returns only `title` for products. Medusa returns `title, subtitle, description, material`. This affects both the entities listing and the statistics expected counts. (1 declaration directly, 5 indirectly via statistics)

3. **Statistics expected counts** -- Because the product field registry is `['title']` instead of `['title','subtitle','description','material']`, statistics expected/translated/missing counts differ from Medusa for any product-level query. (5 declarations)

4. **Validation error message format** -- Medusa returns specific messages naming the invalid entity type and field names. The native code returns generic 400 rejections. (3 declarations)

5. **Store locale endpoint integration** -- `GET /store/locales` is registered (`LocalesList` operation) but its behavior relative to admin-registered custom locales and store-specific locale lists is not exercised by this lane's specs. (Not counted in the 61 but noted for completeness.)
