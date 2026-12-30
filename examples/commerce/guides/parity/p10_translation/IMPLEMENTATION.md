# p10 Translation Settings - Implementation Ledger

## Lane: p10 - Translation settings, locales, batch jobs and statistics
**Role**: sql_writes (implement missing WRITE paths)
**Spec files**: translation/admin/translation.spec.ts, translation/admin/translation-settings.spec.ts, translation/admin/locale.spec.ts
**Total declarations**: 61

## What was MISSING

7 declarations (translation-settings.spec.ts declarations 16-22) test that `translated_field_count` on `public.translation` rows is recomputed when translation settings change:

| # | Declaration | Behavior |
|---|---|---|
| 46 | should recompute translated_field_count when setting is activated | Count goes from 0 to N after activation |
| 47 | should recompute translated_field_count when setting is deactivated | Count goes from N to 0 after deactivation |
| 48 | should recompute translated_field_count when fields are added | Count increases as more fields become active |
| 49 | should recompute translated_field_count when fields are removed | Count decreases as fields are removed from active list |
| 50 | should recompute for multiple translations when setting is updated | Per-translation counts updated correctly |
| 51 | should recompute when both is_active and fields are updated | Combined change handled atomically |
| 52 | should handle partial field translations correctly | Only counts fields that are both translated AND active |

## Implementation

### New SQL functions (`p10_sql_writes.sql`)

1. **`shop.p10_recompute_translated_field_count(t text, kind text)`**
   - Gets active fields for the given entity type within tenant t
   - If no active setting or inactive: sets all matching translation counts to 0
   - Otherwise: recomputes count as intersection of `translations` keys and active fields
   - Updates `updated_at` only when the count actually changes

2. **`shop.p10_recompute_all_translated_field_counts(t text)`**
   - Called when settings are deleted
   - Iterates over recently-deleted setting kinds and recomputes their counts

3. **`shop.p10_post_settings_batch_recompute(t text, body jsonb)`**
   - Extracts all affected kinds from batch request (create, update, delete arrays)
   - Calls recompute for each affected kind
   - To be wired into `shop.api_localecfg_settings_batch` before RETURN

### Integration patch (PATCHES.md)

The functions need to be called from `shop.api_localecfg_settings_batch` in `native/admin/pricing/locales.sql` at line 592, just before the RETURN statement:

```sql
PERFORM shop.p10_post_settings_batch_recompute(t, body);
```

This ensures that after any settings batch operation (create/update/delete), all affected translation rows have their `translated_field_count` recomputed to match the new active field configuration.

## Coverage status

| Category | Before | After integration |
|---|---|---|
| COVERED | 45 | 52 (+7 from recomputation) |
| PARTIAL | 9 | 9 (unchanged - field registry and error message gaps remain) |
| MISSING | 7 | 0 (resolved by p10 SQL functions) |
| **Total** | **61** | **61** |

## Files created

1. `/examples/commerce/native/admin/p10_translation/p10_sql_writes.sql` - SQL functions for recomputation
2. `/examples/commerce/guides/parity/p10_translation/PATCHES.md` - Integration instructions
3. `/examples/commerce/guides/parity/p10_translation/IMPLEMENTATION.md` - This ledger

## Notes

- All identifiers prefixed with `p10_` to avoid collision with other lanes
- Functions are SECURITY INVOKER (default) and operate within the shop schema
- The recomputation is idempotent - calling it multiple times produces the same result
- Performance: O(n*m) where n = number of translations for the kind, m = number of active fields
- Tenant isolation is preserved via the `starts_with(reference_id, t || ':')` pattern
