# P20 Catalog: Consolidated Patches for Serial Integrator

These are the only shared-file edits required to wire p20_catalog lane SQL into
the HTTP dispatch. Apply in order. Each patch is self-contained and independent.

---

## Patch 1: Rewire admin product-options routes 516-517

**File**: `native/sql/91_admin.sql`

**Find** (lines 129-130):
```sql
        WHEN 516 THEN result := shop.api_get_product_options(t,who,rid,sub_id,third_id,filters);
        WHEN 517 THEN result := shop.api_get_product_options_id(t,who,rid,sub_id,third_id,filters);
```

**Replace with**:
```sql
        WHEN 516 THEN result := shop.p20_api_admin_option_list(t,who,rid,sub_id,third_id,filters);
        WHEN 517 THEN result := shop.p20_api_admin_option_detail(t,who,rid,sub_id,third_id,filters);
```

**Reason**: The old functions return `{id, values}` only. The p20_ functions
return `{id, title, is_exclusive, values}` (detail adds `ranks`) and support
`q` and `is_exclusive` query parameter filtering.

**Source functions**: `native/admin/p20_catalog/p20_sql_reads.sql` lines 49 and 70.

---

## Patch 2: Rewire store product-options dispatch with locale routing

**File**: `native/sql/90_request.sql`

**Find** (lines 104-105):
```sql
        WHEN 'option_list' THEN result := shop.option_list(t,who,rid,body);
        WHEN 'option_get' THEN result := shop.option_get(t,who,rid,body);
```

**Replace with**:
```sql
        WHEN 'option_list' THEN result := CASE WHEN body ? 'locale'
            THEN shop.p20_api_store_option_list_locale(t,who,rid,NULL,NULL,body)
            ELSE shop.p20_api_store_option_list(t,who,rid,body) END;
        WHEN 'option_get' THEN result := CASE WHEN body ? 'locale'
            THEN shop.p20_api_store_option_detail_locale(t,who,rid,NULL,NULL,body)
            ELSE shop.p20_api_store_option_detail(t,who,rid,body) END;
```

**Reason**: The old functions return `{id, values}` only. The p20_ functions
return `{id, title, is_exclusive, values}` and support `q`/`is_exclusive`
filtering. When `locale` is present in the body, the locale-aware variants
resolve translated titles/values from `public.translation`, falling back to
originals when no translation exists.

**Note on x-medusa-locale header**: The upstream spec also tests locale via
the `x-medusa-locale` HTTP header. The request dispatcher must extract this
header into `body->'locale'` before reaching this SQL dispatch. If the
dispatcher does not already copy request headers into the body JSON, a
separate change to the header-to-body extraction layer is needed. This is
outside the SQL layer and is not covered by this patch set.

**Source functions**: `native/admin/p20_catalog/p20_sql_reads.sql` lines 136, 158;
`native/admin/p20_catalog/p20_sql_policy.sql` lines 98, 160.

---

## Patch 3: Update study.blood entry point

**File**: `native/admin/p20_catalog/study.blood`

**Find**:
```
priv fn p20_study() needs { http.Client } fails { Failure } {
    p20_smoke()?
    p20_sql_reads_study()?
    p20_sql_policy_study()?
    p20_read_checks()?
}
```

**Replace with**:
```
priv fn p20_study() needs { http.Client } fails { Failure } {
    p20_smoke()?
    p20_sql_reads_study()?
    p20_sql_policy_study()?
    p20_read_checks()?
    p20_write_checks()?
    p20_deny_checks()?
}
```

**Reason**: p20_write_checks() and p20_deny_checks() are defined but not
called from the study entry point.

---

## Patch 4: Add global-to-exclusive validation to option update

**File**: `native/admin/catalog/options.sql`

**Find** (line 495):
```sql
    SELECT shop.catalog_option_revise(t, rid, '', false, body);
```

**Replace with**:
```sql
    SELECT shop.p20_catalog_option_revise(t, rid, '', false, body);
```

**Reason**: Upstream spec product-option.spec.ts L263 expects a 400 error
with message "Cannot change product option: <id> from global to exclusive."
The existing `shop.catalog_option_revise` allows this change silently.
`shop.p20_catalog_option_revise` adds the check before delegating to the
same update logic. Only the `api_option_change` call site is changed;
`api_option_delete`, `api_option_value_change` and `api_option_value_delete`
continue to call the original `catalog_option_revise`.

**Source function**: `native/admin/p20_catalog/p20_sql_validate.sql` line 12.

---

## Removed proposals (were in earlier drafts)

- **Collection/category product membership validation**: The existing
  `shop.catalog_groups_change` in `native/admin/catalog/groups.sql` already
  validates tenant isolation at lines 108-115 by resolving product IDs through
  `shop.pid(t, ...)` with tenant filtering and rejecting cardinality mismatches
  with 404. No additional validation wrapper is needed.
