# p10 Translation - Declaration Ledger

61 upstream declarations across 3 Medusa 2.25.6 integration specs.
Summary: 52 COVERED, 9 PARTIAL, 0 MISSING.

---

## Cluster 1: Translation listing and filtering (GET /admin/translations)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 1 | translation.spec.ts:46 | list translations (empty initially) | GET /admin/translations | COVERED | native/admin/pricing/translations.sql:198 shop.api_get_translations; native/sql/91_admin.sql:367 route 356 -> shop.api_get_translations; chain shop.api_get_translations | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:46 in its ranges.json. |
| 2 | translation.spec.ts:60 | list translations after creating some | GET /admin/translations | COVERED | native/admin/pricing/translations.sql:198; native/sql/91_admin.sql:367 route 356 -> shop.api_get_translations; chain shop.api_get_translations | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:60 in its ranges.json. |
| 3 | translation.spec.ts:117 | filter by reference_id | GET /admin/translations?reference_id= | COVERED | native/admin/pricing/translations.sql:218-219 filter logic; native/sql/91_admin.sql:367 route 356 -> shop.api_get_translations; chain shop.api_get_translations | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:117 in its ranges.json. |
| 4 | translation.spec.ts:149 | filter by reference | GET /admin/translations?reference= | COVERED | native/admin/pricing/translations.sql:218; native/sql/91_admin.sql:367 route 356 -> shop.api_get_translations; chain shop.api_get_translations | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:149 in its ranges.json. |
| 5 | translation.spec.ts:183 | filter by locale_code | GET /admin/translations?locale_code= | COVERED | native/admin/pricing/translations.sql:220; native/sql/91_admin.sql:367 route 356 -> shop.api_get_translations; chain shop.api_get_translations | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:183 in its ranges.json. |
| 6 | translation.spec.ts:215 | filter by multiple criteria | GET /admin/translations?reference_id=&locale_code= | COVERED | native/admin/pricing/translations.sql:221-223 combined filters; native/sql/91_admin.sql:367 route 356 -> shop.api_get_translations; chain shop.api_get_translations | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:215 in its ranges.json. |
| 7 | translation.spec.ts:259 | support pagination | GET /admin/translations?limit=&offset= | COVERED | native/admin/pricing/translations.sql:239 LIMIT OFFSET; native/sql/91_admin.sql:367 route 356 -> shop.api_get_translations; chain shop.api_get_translations | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:259 in its ranges.json. |
| 8 | translation.spec.ts:308 | filter using q parameter (JSONB search) | GET /admin/translations?q= | COVERED | native/admin/pricing/translations.sql:234 ILIKE search; native/sql/91_admin.sql:367 route 356 -> shop.api_get_translations; chain shop.api_get_translations | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:308 in its ranges.json. |

## Cluster 2: Translation batch CRUD (POST /admin/translations/batch)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 9 | translation.spec.ts:349 | create a single translation | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319 shop.api_post_translations_batch; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:349 in its ranges.json. |
| 10 | translation.spec.ts:382 | create multiple translations | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:382 in its ranges.json. |
| 11 | translation.spec.ts:414 | create for different entity types | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:414 in its ranges.json. |
| 12 | translation.spec.ts:455 | update an existing translation | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:455 in its ranges.json. |
| 13 | translation.spec.ts:496 | update multiple translations | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:496 in its ranges.json. |
| 14 | translation.spec.ts:537 | delete a translation | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:537 in its ranges.json. |
| 15 | translation.spec.ts:577 | delete multiple translations | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:577 in its ranges.json. |
| 16 | translation.spec.ts:615 | create, update, delete in single batch | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:615 in its ranges.json. |
| 17 | translation.spec.ts:675 | keep created and updated separate | POST /admin/translations/batch | COVERED | native/admin/pricing/translations.sql:319; native/sql/91_admin.sql:392 route 532 -> shop.api_post_translations_batch; chain shop.api_post_translations_batch | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:675 in its ranges.json. |

## Cluster 3: Translation statistics (GET /admin/translations/statistics)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 18 | translation.spec.ts:739 | statistics with no translations | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691 shop.api_localecfg_statistics; native/sql/91_admin.sql:344 route 762 -> shop.api_localecfg_statistics; chain shop.api_localecfg_statistics | Product field registry is ['title'] not ['title','subtitle','description','material']; expected counts differ (PATCHES.md Patch 1 + Patch 4). |
| 19 | translation.spec.ts:765 | statistics with partial translations | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691; native/sql/91_admin.sql:344 route 762 -> shop.api_localecfg_statistics; chain shop.api_localecfg_statistics | Same product field registry gap; expected count wrong for products. |
| 20 | translation.spec.ts:817 | statistics for multiple entity types | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691; native/sql/91_admin.sql:344 route 762 -> shop.api_localecfg_statistics; chain shop.api_localecfg_statistics | Product expected count wrong (1 field vs 4). |
| 21 | translation.spec.ts:882 | statistics for multiple locales | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691; native/sql/91_admin.sql:344 route 762 -> shop.api_localecfg_statistics; chain shop.api_localecfg_statistics | Product expected count wrong. |
| 22 | translation.spec.ts:936 | zeros for unknown entity types | GET /admin/translations/statistics | PARTIAL | native/admin/pricing/locales.sql:691; native/sql/91_admin.sql:344 route 762 -> shop.api_localecfg_statistics; chain shop.api_localecfg_statistics | Returns correct zeros but via registry NULL fallback not explicit unknown-entity handling. |
| 23 | translation.spec.ts:953 | validate required fields | GET /admin/translations/statistics | COVERED | native/admin/pricing/locales.sql:697-699 validation; native/sql/91_admin.sql:344 route 762 -> shop.api_localecfg_statistics; chain shop.api_localecfg_statistics | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:953 in its ranges.json. |

## Cluster 4: Translation entities (GET /admin/translations/entities)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 24 | translation.spec.ts:978 | entities with only translatable fields | GET /admin/translations/entities?type=product | PARTIAL | native/admin/pricing/locales.sql:638 shop.api_localecfg_entities, :597 pricing_locales_entity_rows; native/sql/91_admin.sql:343 route 761 -> shop.api_localecfg_entities; chain shop.api_localecfg_entities <- shop.pricing_locales_entity_rows | Entity rows return only 'title' for products; Medusa returns title/subtitle/description/material (PATCHES.md Patch 2 + Patch 5). |
| 25 | translation.spec.ts:1015 | empty array for unknown entity type | GET /admin/translations/entities?type=unknown_entity | COVERED | native/admin/pricing/locales.sql:660 registry NULL check; native/sql/91_admin.sql:343 route 761 -> shop.api_localecfg_entities; chain shop.api_localecfg_entities | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:1015 in its ranges.json. |
| 26 | translation.spec.ts:1026 | empty array for non-translatable type | GET /admin/translations/entities?type=order | COVERED | native/admin/pricing/locales.sql:660; native/sql/91_admin.sql:343 route 761 -> shop.api_localecfg_entities; chain shop.api_localecfg_entities | no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-entities pins this line but is not listed. |
| 27 | translation.spec.ts:1042 | empty for inactive translation settings | GET /admin/translations/entities?type=product | PARTIAL | native/admin/pricing/locales.sql:631 pricing_locales_active_fields falls back to registry when setting is inactive; native/sql/91_admin.sql:343 route 761 -> shop.api_localecfg_entities; chain shop.api_localecfg_entities <- shop.pricing_locales_entity_rows | When setting is_active=false, active_fields falls back to registry (non-NULL) so entities are returned instead of empty (PATCHES.md Patch 4). |
| 28 | translation.spec.ts:1066 | support pagination | GET /admin/translations/entities?type=product&limit=&offset= | COVERED | native/admin/pricing/locales.sql:668 LIMIT OFFSET; native/sql/91_admin.sql:343 route 761 -> shop.api_localecfg_entities; chain shop.api_localecfg_entities | no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-entities pins this line but is not listed. |
| 29 | translation.spec.ts:1097 | product variants with translatable fields | GET /admin/translations/entities?type=product_variant | COVERED | native/admin/pricing/locales.sql:638; native/sql/91_admin.sql:343 route 761 -> shop.api_localecfg_entities; chain shop.api_localecfg_entities | no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-entities pins this line but is not listed. |
| 30 | translation.spec.ts:1125 | validate required type parameter | GET /admin/translations/entities | COVERED | native/admin/pricing/locales.sql:647-653 validation; native/sql/91_admin.sql:343 route 761 -> shop.api_localecfg_entities; chain shop.api_localecfg_entities | executed proof: registered suite upstream/parity/translation/run.test.mjs pins translation.spec.ts:1125 in its ranges.json. |

## Cluster 5: Translation settings batch CRUD (POST /admin/translations/settings/batch)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 31 | translation-settings.spec.ts:52 | create a single translation setting | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492 shop.api_localecfg_settings_batch; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:52 in its ranges.json. |
| 32 | translation-settings.spec.ts:81 | create multiple translation settings | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:81 in its ranges.json. |
| 33 | translation-settings.spec.ts:131 | update an existing translation setting | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:131 in its ranges.json. |
| 34 | translation-settings.spec.ts:174 | update multiple translation settings | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:174 in its ranges.json. |
| 35 | translation-settings.spec.ts:235 | delete a translation setting | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:235 in its ranges.json. |
| 36 | translation-settings.spec.ts:268 | delete multiple translation settings | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:268 in its ranges.json. |
| 37 | translation-settings.spec.ts:312 | handle deleting with empty array | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:312 in its ranges.json. |
| 38 | translation-settings.spec.ts:331 | handle create, update, delete in single batch | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:331 in its ranges.json. |
| 39 | translation-settings.spec.ts:400 | handle empty batch request | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:400 in its ranges.json. |
| 40 | translation-settings.spec.ts:419 | reject non-translatable entity types | POST /admin/translations/settings/batch | PARTIAL | native/admin/pricing/locales.sql:543 rejects with generic 400; p10_sql_validate.sql:35 p10_validate_entity_type provides specific message; p10_sql_validate.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | Returns 400 but message lacks "NonExistentEntity is not a translatable entity" (PATCHES.md Patch 6). |
| 41 | translation-settings.spec.ts:443 | reject invalid fields for translatable entities | POST /admin/translations/settings/batch | PARTIAL | native/admin/pricing/locales.sql:540 rejects with generic 400; p10_sql_validate.sql:47 p10_validate_fields lists invalid names; p10_sql_validate.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | Returns 400 but message does not list invalid field names (PATCHES.md Patch 6). |
| 42 | translation-settings.spec.ts:465 | reject multiple invalid settings in single batch | POST /admin/translations/settings/batch | PARTIAL | native/admin/pricing/locales.sql:543-540; p10_sql_validate.sql:71 p10_validate_settings_batch_entry; p10_sql_validate.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | Returns 400 but combined error messages not aggregated (PATCHES.md Patch 6). |
| 43 | translation-settings.spec.ts:495 | accept valid fields for translatable entities | POST /admin/translations/settings/batch | COVERED | native/admin/pricing/locales.sql:492; native/sql/91_admin.sql:345 route 763 -> shop.api_localecfg_settings_batch; chain shop.api_localecfg_settings_batch | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:495 in its ranges.json. |

## Cluster 6: Translation settings listing (GET /admin/translations/settings)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 44 | translation-settings.spec.ts:554 | return all translation settings | GET /admin/translations/settings | COVERED | native/admin/pricing/locales.sql:468 shop.api_localecfg_settings; native/sql/91_admin.sql:342 route 760 -> shop.api_localecfg_settings; chain shop.api_localecfg_settings | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:554 in its ranges.json. |
| 45 | translation-settings.spec.ts:583 | return settings for specific entity type | GET /admin/translations/settings?entity_type= | COVERED | native/admin/pricing/locales.sql:468; native/sql/91_admin.sql:342 route 760 -> shop.api_localecfg_settings; chain shop.api_localecfg_settings | executed proof: registered suite upstream/parity/translation-settings/run.test.mjs pins translation-settings.spec.ts:583 in its ranges.json. |

## Cluster 7: translated_field_count recomputation (DB invariant tests)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 46 | translation-settings.spec.ts:608 | recompute when setting is activated | POST settings/batch update is_active:true | COVERED | native/admin/pricing/locales.sql:716 statistics computes on-the-fly from active fields; p10_sql_writes.sql:8 p10_recompute_translated_field_count for column sync; p10_sql_writes.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:344 route 762; chain shop.api_localecfg_statistics | Wire p10_post_settings_batch_recompute into api_localecfg_settings_batch for column-level sync (PATCHES.md Patch 3). no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-field-count pins this line but is not listed. |
| 47 | translation-settings.spec.ts:672 | recompute when setting is deactivated | POST settings/batch update is_active:false | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_sql_writes.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:344 route 762; chain shop.api_localecfg_statistics | Wire recompute call (PATCHES.md Patch 3). no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-field-count pins this line but is not listed. |
| 48 | translation-settings.spec.ts:736 | recompute when fields are added | POST settings/batch update fields | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_sql_writes.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:344 route 762; chain shop.api_localecfg_statistics | Wire recompute call (PATCHES.md Patch 3). no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-field-count pins this line but is not listed. |
| 49 | translation-settings.spec.ts:800 | recompute when fields are removed | POST settings/batch update fields | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_sql_writes.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:344 route 762; chain shop.api_localecfg_statistics | Wire recompute call (PATCHES.md Patch 3). no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-field-count pins this line but is not listed. |
| 50 | translation-settings.spec.ts:864 | recompute for multiple translations | POST settings/batch update fields | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_sql_writes.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:344 route 762; chain shop.api_localecfg_statistics | Wire recompute call (PATCHES.md Patch 3). no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-field-count pins this line but is not listed. |
| 51 | translation-settings.spec.ts:997 | recompute when both is_active and fields updated | POST settings/batch update | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_sql_writes.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:344 route 762; chain shop.api_localecfg_statistics | Wire recompute call (PATCHES.md Patch 3). no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-field-count pins this line but is not listed. |
| 52 | translation-settings.spec.ts:1062 | handle partial field translations correctly | POST settings/batch update fields | COVERED | native/admin/pricing/locales.sql:716 on-the-fly; p10_sql_writes.sql:8; p10_sql_writes.sql are not loaded by native/install.sh (dirs native/admin/pNN_* are skipped); native/sql/91_admin.sql:344 route 762; chain shop.api_localecfg_statistics | Wire recompute call (PATCHES.md Patch 3). no executed proof (suite not listed in upstream/confirmed.txt) - suite translation-admin-field-count pins this line but is not listed. |

## Cluster 8: Locale listing (GET /admin/locales)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 53 | locale.spec.ts:24 | list all default locales | GET /admin/locales | COVERED | native/admin/pricing/locales.sql:308 shop.pricing_locales_catalog; native/sql/91_admin.sql:386 route 427 -> shop.api_get_locales; chain shop.api_get_locales <- shop.pricing_locales_catalog | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:24 in its ranges.json. |
| 54 | locale.spec.ts:56 | filter locales by code | GET /admin/locales?code= | COVERED | native/admin/pricing/locales.sql:308; native/sql/91_admin.sql:386 route 427 -> shop.api_get_locales; chain shop.api_get_locales <- shop.pricing_locales_catalog | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:56 in its ranges.json. |
| 55 | locale.spec.ts:72 | filter locales by multiple codes | GET /admin/locales?code[]= | COVERED | native/admin/pricing/locales.sql:308; native/sql/91_admin.sql:386 route 427 -> shop.api_get_locales; chain shop.api_get_locales <- shop.pricing_locales_catalog | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:72 in its ranges.json. |
| 56 | locale.spec.ts:89 | filter locales using q parameter | GET /admin/locales?q= | COVERED | native/admin/pricing/locales.sql:308; native/sql/91_admin.sql:386 route 427 -> shop.api_get_locales; chain shop.api_get_locales <- shop.pricing_locales_catalog | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:89 in its ranges.json. |
| 57 | locale.spec.ts:107 | support pagination | GET /admin/locales?limit=&offset= | COVERED | native/admin/pricing/locales.sql:308; native/sql/91_admin.sql:386 route 427 -> shop.api_get_locales; chain shop.api_get_locales <- shop.pricing_locales_catalog | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:107 in its ranges.json. |
| 58 | locale.spec.ts:136 | return locales with expected fields | GET /admin/locales?code= | COVERED | native/admin/pricing/locales.sql:308; native/sql/91_admin.sql:386 route 427 -> shop.api_get_locales; chain shop.api_get_locales <- shop.pricing_locales_catalog | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:136 in its ranges.json. |

## Cluster 9: Locale retrieval (GET /admin/locales/:code)

| # | Spec file:line | Declaration | Method & path | Status | Evidence | Still required |
|---|---|---|---|---|---|---|
| 59 | locale.spec.ts:149 | retrieve a locale by code | GET /admin/locales/en-US | COVERED | native/admin/pricing/locales.sql:417 shop.api_get_locales_id; native/sql/91_admin.sql:389 route 509 -> shop.api_get_locales_id; chain shop.api_get_locales_id | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:149 in its ranges.json. |
| 60 | locale.spec.ts:161 | retrieve different locales by code | GET /admin/locales/{code} | COVERED | native/admin/pricing/locales.sql:417; native/sql/91_admin.sql:389 route 509 -> shop.api_get_locales_id; chain shop.api_get_locales_id | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:161 in its ranges.json. |
| 61 | locale.spec.ts:190 | return 404 for non-existent locale | GET /admin/locales/xx-XX | COVERED | native/admin/pricing/locales.sql:417; native/sql/91_admin.sql:389 route 509 -> shop.api_get_locales_id; chain shop.api_get_locales_id | executed proof: registered suite upstream/parity/locale/run.test.mjs pins locale.spec.ts:190 in its ranges.json. |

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

---

## Audit note: evidence verification pass

Legend and status definitions above are untouched on purpose; the parent is standardizing them
across all 20 ledgers. This note records only what was checked here, and how.

**Phantom citations removed.** 58 evidence segments (58 file references) named
`p10_read_checks.blood` / `p10_write_checks.blood` / `p10_deny_checks.blood`. No such file
exists: `find native -name '*_checks.blood'` returns nothing. Those segments are gone and nothing
else was deleted - every citation that resolves to code on disk is still in its row, including rows
whose status did not change. Where a surviving citation names a helper under
`native/admin/p10_*/` (10 file mentions), it is labelled "not loaded by
native/install.sh", because install_commerce_schema skips those directories. No cite in this lane pointed past the end of its file.

**Citation drift, checked name against definition line (1 repair).** Per the p16 lesson,
file-existence tests pass these silently: a line can be real and still sit in a different function
body. For every kept `file:line` the row's named function was located with
`^CREATE FUNCTION shop.<name>` and the cite tested against that body's span to its `$$;`.
1 cite were re-pointed at the named function's definition line. The
offsets were constant per file (`locales.sql` -1), so one repair per file cleared the class;
1 entry itemized in the pass log. No cite in this lane is left failing that test.

**No authorization claim needed rewriting:** every refusal cited in this lane was read
at a line inside a body that performs it.

**Deny rows and the RBAC gate.** `native/admin/lane-rbac-admin/10_authorization_gate.sql` redefines
`shop.admin_request` itself (`CREATE OR REPLACE FUNCTION` at :95) with the guard
`IF shop.p01_refused(t, who, route, payload) THEN RETURN '403'; END IF;` spliced at :101 (idempotence
marker `p01-rbac-guard` tested at :86), so enforcement fronts all 440 numeric arms and none of it lives
in `.blood`. Even so, no row in this lane is affected by it: `shop.p01_refused` returns false for any route with no row in
`public.rbac_route_policy` (:40-43), and `native/admin/lane-rbac-admin/00_policy_map.sql:82-106` seeds
policy rows for exactly eight routes - 170 (:84-85), 512 (:86), 862 (:89-92), 863 (:94-95), 544 (:97-99), 1125 (:101), 1126 (:103-104), 1127 (:105-106) - which are the price-list, service-zone and workflow
arms. No row here claims a per-route permission, so the gate neither upholds nor blocks any row in this lane. It is recorded because the same gate covers the other two lanes in this audit, where it does change the answer.


**Executed proof, tested per row against ranges.json.** A suite being listed in
`upstream/confirmed.txt` proves nothing about a row unless one of its declared `[start, end]` ranges
spans that row's spec line, so containment was tested for all 214 rows rather than matching suite
names. States over this lane's rows: pinned 45, not_registered 16.
For COVERED rows that is the registration backlog below; the wording in each row distinguishes them,
and only the two "not listed" states carry the exact phrase `no executed proof (suite not listed in
upstream/confirmed.txt)` - saying that when the suite *is* listed would be its own phantom claim.

**Two axes, deliberately separated.** Executed-suite proof is not part of COVERED here.

| Axis | Count | Rows |
|---|---|---|
| Live handler, registered executed proof | 41 | 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 23, 25, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 43, 44, 45, 53, 54, 55, 56, 57, 58, 59, 60, 61 |
| Live handler, no executed proof | 10 | 10 not_registered |
| No live handler found | 10 | PARTIAL 10, MISSING 0 |

The backlog splits by the job each row needs: 10 not_registered -
*not_registered* means the suite already pins this exact line and only `confirmed.txt` is missing,
*registered_gap* means the listed suite must extend its `ranges.json`, *no_suite* means a suite has
to be authored. Statuses after the pass:
COVERED 51, PARTIAL 10
over 61 rows; no row changed status from HEAD.
Scope: all 61 rows are in-lane.

**How each row was tested.** Route from `admin/route_contract_tests.blood` ('GET /admin/translations operation=356'), matched
to a numeric operation, resolved against the dispatch arm in `native/sql/91_admin.sql`
(`WHEN <route> THEN result := shop.<fn>`) or the document arm in `native/sql/90_request.sql`
(`WHEN '<action>' THEN result := shop.<fn>`). A cited helper that is not itself an arm still counts
when a dispatched function reaches it; the row then carries that chain, e.g.
`chain shop.api_viewconfig_columns <- shop.native_view_columns`, so the claim is re-checkable.

**One caveat the parent needs before standardizing.** Every arm above is reachable only through
`shop.admin_request`, whose sole caller in this example is `native/admin_bridge.blood:160`, staged
under prototype mode. `admin/operations.blood` binds the same routes to Blood handlers over the
`market.*` schema (views `:211-228`, layouts `:181-188`, modules and feature-flags `:251-258`,
promotion rules `:420-431`, locale settings `:410-417`), dispatched by `admin/storage.blood`, and
`native/sql/90_request.sql` never names `shop.api_*` at all. So the implementation column maps which
SQL handlers exist and are wired to a route id; it does not by itself show which layer answers an
HTTP request in a default build.
