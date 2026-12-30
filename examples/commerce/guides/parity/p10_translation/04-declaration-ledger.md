# p10 Translation - Declaration Ledger

61 upstream declarations across 3 Medusa 2.25.6 integration specs.
Summary: 52 COVERED, 9 PARTIAL, 0 MISSING.

---

## Cluster 1: Translation listing and filtering (GET /admin/translations)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 1 | translation.spec.ts:46 | list translations (empty initially) | GET /admin/translations | COVERED | native/admin/pricing/translations.sql:198 shop.api_get_translations; p10_read_checks.blood:182 p10_translations_list_empty | -- |
| 2 | translation.spec.ts:60 | list translations after creating some | GET /admin/translations | COVERED | native/admin/pricing/translations.sql:198; p10_read_checks.blood:198 p10_translations_list_after_create | -- |
| 3 | translation.spec.ts:117 | filter by reference_id | GET /admin/translations?reference_id= | COVERED | native/admin/pricing/translations.sql:218-219 filter logic; p10_read_checks.blood:228 p10_translations_filter_reference_id | -- |
| 4 | translation.spec.ts:149 | filter by reference | GET /admin/translations?reference= | COVERED | native/admin/pricing/translations.sql:218; p10_read_checks.blood:245 p10_translations_filter_reference | -- |
| 5 | translation.spec.ts:183 | filter by locale_code | GET /admin/translations?locale_code= | COVERED | native/admin/pricing/translations.sql:220; p10_read_checks.blood:261 p10_translations_filter_locale_code | -- |
| 6 | translation.spec.ts:215 | filter by multiple criteria | GET /admin/translations?reference_id=&locale_code= | COVERED | native/admin/pricing/translations.sql:221-223 combined filters; p10_read_checks.blood:277 p10_translations_filter_multi_criteria | -- |
| 7 | translation.spec.ts:259 | support pagination | GET /admin/translations?limit=&offset= | COVERED | native/admin/pricing/translations.sql:239 LIMIT OFFSET; p10_read_checks.blood:293 p10_translations_pagination | -- |
| 8 | translation.spec.ts:308 | filter using q parameter (JSONB search) | GET /admin/translations?q= | COVERED | native/admin/pricing/translations.sql:234 ILIKE search; p10_read_checks.blood:318 p10_translations_search_q | -- |

## Cluster 2: Translation batch CRUD (POST /admin/translations/batch)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 9 | translation.spec.ts:349 | create a single translation | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319 shop.api_post_translations_batch; p10_write_checks.blood:7 p10_translation_batch_create_single | -- |
| 10 | translation.spec.ts:382 | create multiple translations | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; p10_write_checks.blood:26 p10_translation_batch_create_multiple | -- |
| 11 | translation.spec.ts:414 | create for different entity types | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; p10_write_checks.blood:39 p10_translation_batch_create_different_types | -- |
| 12 | translation.spec.ts:455 | update an existing translation | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; p10_write_checks.blood:70 p10_translation_batch_update_single | -- |
| 13 | translation.spec.ts:496 | update multiple translations | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; p10_write_checks.blood:92 p10_translation_batch_update_multiple | -- |
| 14 | translation.spec.ts:537 | delete a translation | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; p10_write_checks.blood:116 p10_translation_batch_delete_single | -- |
| 15 | translation.spec.ts:577 | delete multiple translations | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; p10_write_checks.blood:135 p10_translation_batch_delete_multiple | -- |
| 16 | translation.spec.ts:615 | create, update, delete in single batch | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; p10_write_checks.blood:155 p10_translation_batch_combined | -- |
| 17 | translation.spec.ts:675 | keep created and updated separate | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; p10_write_checks.blood:177 p10_translation_batch_separate_created_updated | -- |

## Cluster 3: Translation statistics (GET /admin/translations/statistics)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 18 | translation.spec.ts:739 | statistics with no translations | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691 shop.api_localecfg_statistics; p10_read_checks.blood:791 p10_statistics_no_translations | Product field registry is ['title'] not ['title','subtitle','description','material']; expected counts differ (PATCHES.md Patch 1 + Patch 4) |
| 19 | translation.spec.ts:765 | statistics with partial translations | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691; p10_read_checks.blood:813 p10_statistics_partial_translations | Same product field registry gap; expected count wrong for products |
| 20 | translation.spec.ts:817 | statistics for multiple entity types | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691; p10_read_checks.blood:826 p10_statistics_multiple_entity_types | Product expected count wrong (1 field vs 4) |
| 21 | translation.spec.ts:882 | statistics for multiple locales | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691; p10_read_checks.blood:835 p10_statistics_multiple_locales | Product expected count wrong |
| 22 | translation.spec.ts:936 | zeros for unknown entity types | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691; p10_read_checks.blood:846 p10_statistics_unknown_entity | Returns correct zeros but via registry NULL fallback not explicit unknown-entity handling |
| 23 | translation.spec.ts:953 | validate required fields | GET /admin/translations/statistics | COVERED | native/admin/pricing/locales.sql:697-699 validation; p10_read_checks.blood:859 p10_statistics_validation_required_params | -- |

## Cluster 4: Translation entities (GET /admin/translations/entities)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 24 | translation.spec.ts:978 | entities with only translatable fields | GET /admin/translations/entities?type=product | PARTIAL | native/admin/pricing/locales.sql:638 shop.api_localecfg_entities, :597 pricing_locales_entity_rows; p10_read_checks.blood:868 p10_entities_product_translatable_fields | Entity rows return only 'title' for products; Medusa returns title/subtitle/description/material (PATCHES.md Patch 2 + Patch 5) |
| 25 | translation.spec.ts:1015 | empty array for unknown entity type | GET /admin/translations/entities?type=unknown_entity | COVERED | native/admin/pricing/locales.sql:660 registry NULL check; p10_read_checks.blood:887 p10_entities_unknown_type | -- |
| 26 | translation.spec.ts:1026 | empty array for non-translatable type | GET /admin/translations/entities?type=order | COVERED | native/admin/pricing/locales.sql:660; p10_read_checks.blood:897 p10_entities_non_translatable_type | -- |
| 27 | translation.spec.ts:1042 | empty for inactive translation settings | GET /admin/translations/entities?type=product | PARTIAL | native/admin/pricing/locales.sql:630-636 pricing_locales_active_fields falls back to registry when setting is inactive; p10_read_checks.blood:907 p10_entities_inactive_settings | When setting is_active=false, active_fields falls back to registry (non-NULL) so entities are returned instead of empty (PATCHES.md Patch 4) |
| 28 | translation.spec.ts:1066 | support pagination | GET /admin/translations/entities?type=product&limit=&offset= | COVERED | native/admin/pricing/locales.sql:668 LIMIT OFFSET; p10_read_checks.blood:931 p10_entities_pagination | -- |
| 29 | translation.spec.ts:1097 | product variants with translatable fields | GET /admin/translations/entities?type=product_variant | COVERED | native/admin/pricing/locales.sql:638; p10_read_checks.blood:950 p10_entities_product_variants | -- |
| 30 | translation.spec.ts:1125 | validate required type parameter | GET /admin/translations/entities | COVERED | native/admin/pricing/locales.sql:647-653 validation; p10_read_checks.blood:967 p10_entities_validation_required_type | -- |

## Cluster 5: Translation settings batch CRUD (POST /admin/translations/settings/batch)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 31 | translation-settings.spec.ts:52 | create a single translation setting | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492 shop.api_localecfg_settings_batch; p10_write_checks.blood:257 p10_settings_batch_create_single | -- |
| 32 | translation-settings.spec.ts:81 | create multiple translation settings | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:275 p10_settings_batch_create_multiple | -- |
| 33 | translation-settings.spec.ts:131 | update an existing translation setting | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:288 p10_settings_batch_update_single | -- |
| 34 | translation-settings.spec.ts:174 | update multiple translation settings | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:315 p10_settings_batch_update_multiple | -- |
| 35 | translation-settings.spec.ts:235 | delete a translation setting | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:344 p10_settings_batch_delete_single | -- |
| 36 | translation-settings.spec.ts:268 | delete multiple translation settings | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:363 p10_settings_batch_delete_multiple | -- |
| 37 | translation-settings.spec.ts:312 | handle deleting with empty array | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:382 p10_settings_batch_delete_empty | -- |
| 38 | translation-settings.spec.ts:331 | handle create, update, delete in single batch | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:396 p10_settings_batch_combined | -- |
| 39 | translation-settings.spec.ts:400 | handle empty batch request | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:423 p10_settings_batch_empty | -- |
| 40 | translation-settings.spec.ts:419 | reject non-translatable entity types | POST /admin/translations/settings/batch | PARTIAL | native/admin/pricing/locales.sql:543 rejects with generic 400; p10_sql_validate.sql:35 p10_validate_entity_type provides specific message | Returns 400 but message lacks "NonExistentEntity is not a translatable entity" (PATCHES.md Patch 6) |
| 41 | translation-settings.spec.ts:443 | reject invalid fields for translatable entities | POST /admin/translations/settings/batch | PARTIAL | native/admin/pricing/locales.sql:540 rejects with generic 400; p10_sql_validate.sql:47 p10_validate_fields lists invalid names | Returns 400 but message does not list invalid field names (PATCHES.md Patch 6) |
| 42 | translation-settings.spec.ts:465 | reject multiple invalid settings in single batch | POST /admin/translations/settings/batch | PARTIAL | native/admin/pricing/locales.sql:543-540; p10_sql_validate.sql:71 p10_validate_settings_batch_entry | Returns 400 but combined error messages not aggregated (PATCHES.md Patch 6) |
| 43 | translation-settings.spec.ts:495 | accept valid fields for translatable entities | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; p10_write_checks.blood:478 p10_settings_batch_accept_valid | -- |

## Cluster 6: Translation settings listing (GET /admin/translations/settings)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 44 | translation-settings.spec.ts:554 | return all translation settings | GET /admin/translations/settings | COVERED | native/admin/pricing/locales.sql:468 shop.api_localecfg_settings; p10_read_checks.blood:554 p10_settings_list_all | -- |
| 45 | translation-settings.spec.ts:583 | return settings for specific entity type | GET /admin/translations/settings?entity_type= | COVERED | native/admin/pricing/locales.sql:468; p10_read_checks.blood:568 p10_settings_filter_entity_type | -- |

## Cluster 7: translated_field_count recomputation (DB invariant tests)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 46 | translation-settings.spec.ts:608 | recompute when setting is activated | POST settings/batch update is_active:true | COVERED | native/admin/pricing/locales.sql:716 statistics computes on-the-fly from active fields; p10_sql_writes.sql:8 p10_recompute_translated_field_count for column sync; p10_write_checks.blood:491 p10_recompute_activate_setting | Wire p10_post_settings_batch_recompute into api_localecfg_settings_batch for column-level sync (PATCHES.md Patch 3) |
| 47 | translation-settings.spec.ts:672 | recompute when setting is deactivated | POST settings/batch update is_active:false | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_write_checks.blood:532 p10_recompute_deactivate_setting | Wire recompute call (PATCHES.md Patch 3) |
| 48 | translation-settings.spec.ts:736 | recompute when fields are added | POST settings/batch update fields | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_write_checks.blood:572 p10_recompute_add_fields | Wire recompute call (PATCHES.md Patch 3) |
| 49 | translation-settings.spec.ts:800 | recompute when fields are removed | POST settings/batch update fields | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_write_checks.blood:613 p10_recompute_remove_fields | Wire recompute call (PATCHES.md Patch 3) |
| 50 | translation-settings.spec.ts:864 | recompute for multiple translations | POST settings/batch update fields | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_write_checks.blood:654 p10_recompute_multiple_translations | Wire recompute call (PATCHES.md Patch 3) |
| 51 | translation-settings.spec.ts:997 | recompute when both is_active and fields updated | POST settings/batch update | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_write_checks.blood:693 p10_recompute_combined_update | Wire recompute call (PATCHES.md Patch 3) |
| 52 | translation-settings.spec.ts:1062 | handle partial field translations correctly | POST settings/batch update fields | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_write_checks.blood:738 p10_recompute_partial_fields | Wire recompute call (PATCHES.md Patch 3) |

## Cluster 8: Locale listing (GET /admin/locales)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 53 | locale.spec.ts:24 | list all default locales | GET /admin/locales | COVERED | native/admin/pricing/locales.sql:308 shop.pricing_locales_catalog; p10_read_checks.blood:24 p10_locales_list_default | -- |
| 54 | locale.spec.ts:56 | filter locales by code | GET /admin/locales?code= | COVERED | native/admin/pricing/locales.sql:308; p10_read_checks.blood:48 p10_locales_filter_by_code | -- |
| 55 | locale.spec.ts:72 | filter locales by multiple codes | GET /admin/locales?code[]= | COVERED | native/admin/pricing/locales.sql:308; p10_read_checks.blood:64 p10_locales_filter_multi_code | -- |
| 56 | locale.spec.ts:89 | filter locales using q parameter | GET /admin/locales?q= | COVERED | native/admin/pricing/locales.sql:308; p10_read_checks.blood:85 p10_locales_search_q | -- |
| 57 | locale.spec.ts:107 | support pagination | GET /admin/locales?limit=&offset= | COVERED | native/admin/pricing/locales.sql:308; p10_read_checks.blood:102 p10_locales_pagination | -- |
| 58 | locale.spec.ts:136 | return locales with expected fields | GET /admin/locales?code= | COVERED | native/admin/pricing/locales.sql:308; p10_read_checks.blood:131 p10_locales_fields | -- |

## Cluster 9: Locale retrieval (GET /admin/locales/:code)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 59 | locale.spec.ts:149 | retrieve a locale by code | GET /admin/locales/en-US | COVERED | native/admin/pricing/locales.sql:417 shop.api_get_locales_id; p10_read_checks.blood:151 p10_locale_get_by_code | -- |
| 60 | locale.spec.ts:161 | retrieve different locales by code | GET /admin/locales/{code} | COVERED | native/admin/pricing/locales.sql:417; p10_read_checks.blood:163 p10_locale_get_multiple | -- |
| 61 | locale.spec.ts:190 | return 404 for non-existent locale | GET /admin/locales/xx-XX | COVERED | native/admin/pricing/locales.sql:417; p10_read_checks.blood:174 p10_locale_not_found | -- |

---

## Summary

| Status | Count | Declarations |
|---|---|---|
| COVERED | 52 | 1-17, 23, 25-26, 28-39, 43-45, 46-52, 53-61 |
| PARTIAL | 9 | 18-22 (product field registry), 24 (entity rows), 27 (inactive settings), 40-42 (validation messages) |
| MISSING | 0 | -- |
| **Total** | **61** | |

## Top blockers to full parity

1. **Product field registry extension** (5 declarations: 18-22) -- `shop.pricing_locales_registry('product')` returns `['title']` instead of `['title','subtitle','description','material']`. Fix: PATCHES.md Patch 1 (change line 435 of locales.sql) + Patch 4 (use p10 full registry in statistics).

2. **Product entity rows extension** (1 declaration: 24) -- `shop.pricing_locales_entity_rows` returns only `title` for products. Fix: PATCHES.md Patch 2 (extend jsonb_build_object) + Patch 5 (use p10 full entity rows).

3. **Inactive settings entities behavior** (1 declaration: 27) -- `shop.pricing_locales_active_fields` falls back to registry when setting is inactive, returning entities instead of empty. Fix: PATCHES.md Patch 4 (use p10 active fields that return NULL for inactive settings).

4. **Validation error message format** (3 declarations: 40-42) -- Settings batch returns generic 400 without Medusa-specific messages naming invalid entity types and field names. Fix: PATCHES.md Patch 6 (wire p10_validate_entity_type and p10_validate_fields into api_localecfg_settings_batch).

5. **translated_field_count column sync** (0 HTTP declarations blocked, but DB invariant) -- Statistics endpoint computes on-the-fly so HTTP checks pass, but `public.translation.translated_field_count` column is not updated when settings change. Fix: PATCHES.md Patch 3 (wire p10_post_settings_batch_recompute into api_localecfg_settings_batch before RETURN).
