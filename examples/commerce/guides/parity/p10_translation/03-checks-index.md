# p10 Translation - Checks Index

This file lists the Blood HTTP check functions that exercise the upstream Medusa integration test declarations.

## Check functions

| Function | File | Declarations covered |
|---|---|---|
| `p10_read_checks()` | `native/admin/p10_translation/p10_read_checks.blood` | All 61 upstream declarations from translation.spec.ts (30), translation-settings.spec.ts (23), locale.spec.ts (8) |
| `p10_deny_checks()` | `native/admin/p10_translation/p10_deny_checks.blood` | Negative matrix: anonymous, wrong tenant, invalid payload, oversized body, missing idempotency key, missing params, nonexistent resources |

## Entry point wiring

The main entry function `p10_read_checks()` is called from `study.blood` via `p10_study()`. It exercises:

### Cluster 8: Locale listing (GET /admin/locales) - 6 declarations
- `p10_locales_list_default` - Declaration 53
- `p10_locales_filter_by_code` - Declaration 54
- `p10_locales_filter_multi_code` - Declaration 55
- `p10_locales_search_q` - Declaration 56
- `p10_locales_pagination` - Declaration 57
- `p10_locales_fields` - Declaration 58

### Cluster 9: Locale retrieval (GET /admin/locales/:code) - 3 declarations
- `p10_locale_get_by_code` - Declaration 59
- `p10_locale_get_multiple` - Declaration 60
- `p10_locale_not_found` - Declaration 61

### Cluster 1: Translation listing (GET /admin/translations) - 8 declarations
- `p10_translations_list_empty` - Declaration 1
- `p10_translations_list_after_create` - Declaration 2
- `p10_translations_filter_reference_id` - Declaration 3
- `p10_translations_filter_reference` - Declaration 4
- `p10_translations_filter_locale_code` - Declaration 5
- `p10_translations_filter_multi_criteria` - Declaration 6
- `p10_translations_pagination` - Declaration 7
- `p10_translations_search_q` - Declaration 8

### Cluster 2: Translation batch CRUD (POST /admin/translations/batch) - 9 declarations
- `p10_translations_batch_create_single` - Declaration 9
- `p10_translations_batch_create_multiple` - Declaration 10
- `p10_translations_batch_create_different_types` - Declaration 11
- `p10_translations_batch_update_single` - Declaration 12
- `p10_translations_batch_update_multiple` - Declaration 13
- `p10_translations_batch_delete_single` - Declaration 14
- `p10_translations_batch_delete_multiple` - Declaration 15
- `p10_translations_batch_mixed_operations` - Declaration 16
- `p10_translations_batch_keep_separate` - Declaration 17

### Cluster 6: Translation settings listing (GET /admin/translations/settings) - 2 declarations
- `p10_settings_list_all` - Declaration 44
- `p10_settings_filter_entity_type` - Declaration 45

### Cluster 5: Translation settings batch CRUD (POST /admin/translations/settings/batch) - 13 declarations
- `p10_settings_batch_create_single` - Declaration 31
- `p10_settings_batch_create_multiple` - Declaration 32
- `p10_settings_batch_update_single` - Declaration 33
- `p10_settings_batch_update_multiple` - Declaration 34
- `p10_settings_batch_delete_single` - Declaration 35
- `p10_settings_batch_delete_multiple` - Declaration 36
- `p10_settings_batch_delete_empty` - Declaration 37
- `p10_settings_batch_mixed_operations` - Declaration 38
- `p10_settings_batch_empty_request` - Declaration 39
- `p10_settings_batch_reject_non_translatable` - Declaration 40
- `p10_settings_batch_reject_invalid_fields` - Declaration 41
- `p10_settings_batch_reject_multiple_invalid` - Declaration 42
- `p10_settings_batch_accept_valid` - Declaration 43

### Cluster 3: Translation statistics (GET /admin/translations/statistics) - 6 declarations
- `p10_statistics_no_translations` - Declaration 18
- `p10_statistics_partial_translations` - Declaration 19
- `p10_statistics_multiple_entity_types` - Declaration 20
- `p10_statistics_multiple_locales` - Declaration 21
- `p10_statistics_unknown_entity` - Declaration 22
- `p10_statistics_validation_required_params` - Declaration 23

### Cluster 4: Translation entities (GET /admin/translations/entities) - 7 declarations
- `p10_entities_product_translatable_fields` - Declaration 24
- `p10_entities_unknown_type` - Declaration 25
- `p10_entities_non_translatable_type` - Declaration 26
- `p10_entities_inactive_settings` - Declaration 27
- `p10_entities_pagination` - Declaration 28
- `p10_entities_product_variants` - Declaration 29
- `p10_entities_validation_required_type` - Declaration 30

### Denial cases (p10_deny_checks)
- `p10_anonymous_get` / `p10_anonymous_post` - Anonymous access denial for all admin routes (401)
- `p10_shopper_translations_get` / `p10_shopper_locales_get` - Shopper denied on admin routes (403)
- `p10_shopper_translations_mutate` / `p10_shopper_settings_mutate` / `p10_shopper_locales_create` - Shopper mutation denied (403)
- `p10_wrong_tenant_translations_list` / `p10_wrong_tenant_locales_list` / `p10_wrong_tenant_settings_list` - Cross-tenant list denied (403)
- `p10_wrong_tenant_translations_detail` / `p10_wrong_tenant_locales_detail` - Cross-tenant detail not found (404)
- `p10_wrong_tenant_translations_mutate` / `p10_wrong_tenant_settings_mutate` - Cross-tenant mutation denied (403)
- `p10_wrong_tenant_statistics` / `p10_wrong_tenant_entities` - Cross-tenant stats/entities denied (403)
- `p10_invalid_translation_batch_create_missing_fields` - Invalid payload: missing required fields (400)
- `p10_invalid_translation_batch_update_missing_id` - Invalid payload: update without id (400)
- `p10_invalid_settings_batch_create_nonexistent_entity` - Invalid payload: non-translatable entity (400)
- `p10_invalid_settings_batch_create_invalid_fields` - Invalid payload: invalid fields for entity (400)
- `p10_invalid_locale_create_bad_format` - Invalid payload: bad locale format (400)
- `p10_invalid_locale_duplicate` - Duplicate locale creation (409)
- `p10_statistics_missing_locales` / `p10_statistics_missing_entity_types` / `p10_statistics_missing_both_params` - Missing required params (400)
- `p10_entities_missing_type` - Missing required type param (400)
- `p10_translation_not_found` / `p10_locale_not_found` / `p10_translation_delete_not_found` - Nonexistent resources (404)
- `p10_oversized_translation_batch_body` / `p10_oversized_settings_batch_body` - Oversized body (413)
- `p10_translation_batch_missing_idempotency` / `p10_settings_batch_missing_idempotency` / `p10_locale_create_missing_idempotency` - Missing idempotency key (400/401)
- `p10_entities_unknown_type` / `p10_entities_non_translatable_type` - Unknown/non-translatable entity returns empty (200)
- `p10_statistics_unknown_entity_type` - Unknown entity statistics returns zeros (200)

## Notes

- All functions are prefixed with `p10_` and live in namespace `storefront.verify`.
- The checks use existing helper functions: `call`, `field`, `p10_array_field`, `p10_expect_text`.
- Identity tokens: `admin` for admin operations, `alice` for shopper/denial tests, `second-admin` for cross-tenant tests.
- Tests create unique reference IDs with `prod_p10_*` prefix to avoid collisions with other lanes.
- The `translated_field_count` recomputation tests (declarations 46-52) are not exercised here as they require DB-level invariant checks beyond HTTP response assertions. These are marked MISSING in the native audit.
