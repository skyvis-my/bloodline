# P14 Shipping - Consolidated Patches for Serial Integrator

All patches target `examples/commerce/native/admin/shipping/18_sets.sql`.
Apply in order. Each patch is self-contained and non-contradictory.

---

## Patch 1: Add RBAC guard to shipping_zone_write

**File**: `native/admin/shipping/18_sets.sql`
**Anchor**: Line 360 `CREATE FUNCTION shop.shipping_zone_write(t text, rid text, sub_id text, body jsonb, creating boolean) RETURNS jsonb`

**Change**: Add `who text` as second parameter and call `shop.p14_zone_write_guard(t, who)` at the start of the function body.

**Before**:
```sql
CREATE FUNCTION shop.shipping_zone_write(t text, rid text, sub_id text, body jsonb, creating boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent_set public.fulfillment_set;
    ...
BEGIN
    PERFORM shop.shipping_set_check_object(body, ARRAY['id','name','country','geo_zones']);
```

**After**:
```sql
CREATE FUNCTION shop.shipping_zone_write(t text, who text, rid text, sub_id text, body jsonb, creating boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent_set public.fulfillment_set;
    ...
BEGIN
    PERFORM shop.p14_zone_write_guard(t, who);
    PERFORM shop.shipping_set_check_object(body, ARRAY['id','name','country','geo_zones']);
```

**Reason**: Medusa specs A6/A7 require fulfillment_set:update permission for service zone create/update. The guard raises 403 if the user lacks the permission.

---

## Patch 2: Update api_zone_add and api_zone_edit to pass who

**File**: `native/admin/shipping/18_sets.sql`
**Anchor**: Lines 425-432

**Before**:
```sql
CREATE FUNCTION shop.api_zone_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_zone_write(t, rid, sub_id, body, true);
$$;

CREATE FUNCTION shop.api_zone_edit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_zone_write(t, rid, sub_id, body, false);
$$;
```

**After**:
```sql
CREATE FUNCTION shop.api_zone_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_zone_write(t, who, rid, sub_id, body, true);
$$;

CREATE FUNCTION shop.api_zone_edit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_zone_write(t, who, rid, sub_id, body, false);
$$;
```

**Reason**: Patch 1 added `who` parameter to `shipping_zone_write`. Callers must pass it.

---

## Patch 3: Add RBAC guard to api_post_fulfillment_sets

**File**: `native/admin/shipping/18_sets.sql`
**Anchor**: Lines 232-235

**Before**:
```sql
CREATE FUNCTION shop.api_post_fulfillment_sets(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_set_write(t, rid, body, true);
$$;
```

**After**:
```sql
CREATE FUNCTION shop.api_post_fulfillment_sets(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.p14_set_create_guard(t, who);
    RETURN shop.shipping_set_write(t, rid, body, true);
END;
$$;
```

**Reason**: Medusa spec requires fulfillment_set:create permission. Convert from LANGUAGE sql to LANGUAGE plpgsql to allow the guard call before the write.

---

## Patch 4: Add RBAC guard to api_delete_fulfillment_sets_one

**File**: `native/admin/shipping/18_sets.sql`
**Anchor**: Lines 475-495

**Before**:
```sql
CREATE FUNCTION shop.api_delete_fulfillment_sets_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent_set public.fulfillment_set := shop.shipping_zone_parent(t, rid);
    zone_id text;
BEGIN
    FOR zone_id IN
```

**After**:
```sql
CREATE FUNCTION shop.api_delete_fulfillment_sets_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent_set public.fulfillment_set := shop.shipping_zone_parent(t, rid);
    zone_id text;
BEGIN
    PERFORM shop.p14_set_delete_guard(t, who);
    FOR zone_id IN
```

**Reason**: Medusa spec requires fulfillment_set:delete permission. Add guard at the start of the existing plpgsql function body.

---

## Patch 5: Update study.blood to call all check suites

**File**: `native/admin/p14_shipping/study.blood`
**Anchor**: Lines 1-8

**Before**:
```blood
namespace storefront.verify

priv fn p14_study() needs { http.Client } fails { Failure } {
    p14_smoke()?
    p14_sql_policy_wire()?
    p14_sql_validate()?
    p14_read_checks()?
}
```

**After**:
```blood
namespace storefront.verify

priv fn p14_study() needs { http.Client } fails { Failure } {
    p14_smoke()?
    p14_sql_validate()?
    p14_sql_policy_wire()?
    p14_read_checks()?
    p14_write_checks()?
    p14_deny_checks()?
}
```

**Reason**: p14_write_checks() and p14_deny_checks() exist but are not called. Adding them exercises 30 write-path checks and 49 denial checks.

---

## Summary

- **Patches 1-4**: Integrate RBAC guards from `p14_sql_policy.sql` into `18_sets.sql` handlers. Converts A6/A7 from MISSING to COVERED.
- **Patch 5**: Wire existing write and deny check suites into study.blood entry point.
- **No changes to**: `admin/operations.blood`, `admin/routes.blood`, `admin/policy.blood`, or any other lane directory.
- **Dependencies**: `p14_sql_policy.sql` must be installed before `18_sets.sql` patches are applied (already true via run.sh staging order).
