# P05 Product Lane — Consolidated Integration Patches

**Purpose**: Wire p05 SQL functions into the admin route dispatcher to enable Medusa 2.25.6 parity behaviors.
**Applies to**: Serial integrator after all 20 lanes complete.
**Date**: 2026-12-30

## Critical Pre-Requisite: Fix Duplicate p05_smoke()

**Problem**: Three files define `p05_smoke()`:
- `native/admin/p05_product/smoke.blood` (line 6)
- `native/admin/p05_product/p05_sql_writes_wire.blood` (line 131)
- `native/admin/p05_product/p05_sql_policy_wire.blood` (line 145)

**Solution**: Keep only `smoke.blood` version. Remove `p05_smoke()` from the other two files.

---

## Patch 1: Add Missing Route 1301 (POST /admin/products/{id}) to Dispatch

**File**: `examples/commerce/native/sql/91_admin.sql`
**Location**: Line 62 (after WHEN 1300)
**Add**:
```sql
WHEN 1301 THEN result := shop.p05_product_update(t,who,rid,sub_id,third_id,body);
```
**Reason**: Route 1301 (CATALOG_EDIT) is defined in operations.blood but not dispatched. The existing `shop.catalog_edit` is only called via 'reprice' action in 90_request.sql (storefront path). Admin product update needs its own dispatch entry pointing to `p05_product_update` for full Medusa shape support (metadata deletion, sales channel replace, image/tag replacement, variant create/update within product update).

---

## Patch 2: Replace Product Batch Handler (Route 1300)

**File**: `examples/commerce/native/sql/91_admin.sql`
**Location**: Line 62
**Change**:
```sql
-- FROM:
WHEN 1300 THEN result := shop.api_catalog_batch(t,who,rid,sub_id,third_id,body);
-- TO:
WHEN 1300 THEN result := shop.p05_product_batch_full(t,who,rid,body);
```
**Reason**: Existing `shop.api_catalog_batch` only supports compact product shape (id, title, unit_price, stock, metadata, images, status). Medusa's batch endpoint supports full product shape with variants, options, categories, sales_channels. `p05_product_batch_full` delegates to `shop.catalog_product_create` for complex products while maintaining backward compatibility.

**Note**: `p05_product_batch_full` signature is `(t text, who text, body jsonb)` but dispatch expects `(t, who, rid, sub_id, third_id, body)`. Create wrapper:
```sql
CREATE FUNCTION shop.p05_product_batch_full_wrapper(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.p05_product_batch_full(t, who, body);
END;
$$;
```
Then dispatch to `shop.p05_product_batch_full_wrapper`.

---

## Patch 3: Replace Collection Products Batch Handler (Route 920)

**File**: `examples/commerce/native/sql/91_admin.sql`
**Location**: Line 65
**Change**:
```sql
-- FROM:
WHEN 920 THEN result := shop.api_productgroups_collection_products(t,who,rid,sub_id,third_id,body);
-- TO:
WHEN 920 THEN result := shop.p05_collection_products_batch(t,who,rid,body);
```
**Reason**: Medusa supports batch add/remove products to collections via single endpoint with add[]/remove[] arrays. `p05_collection_products_batch` implements exact Medusa contract with validation.

**Note**: Create wrapper for signature mismatch (same as Patch 2).

---

## Patch 4: Replace Option Batch Handler (Route 981)

**File**: `examples/commerce/native/sql/91_admin.sql`
**Location**: Line 85
**Change**:
```sql
-- FROM:
WHEN 981 THEN result := shop.api_optionbatch_products_id_options_batch(t,who,rid,sub_id,third_id,body);
-- TO:
WHEN 981 THEN result := shop.p05_option_batch_dispatch(t,who,rid,sub_id,third_id,body);
```
**Reason**: Medusa supports three types of option batch operations: add by IDs (linking global options), add inline (creating exclusive options), remove by IDs, and update values with ranks. Existing handler may not support all cases, especially rank validation for global vs exclusive options.

**Required**: Create dispatcher function in `p05_sql_writes.sql`:
```sql
CREATE FUNCTION shop.p05_option_batch_dispatch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    additions jsonb := coalesce(body->'add', '[]'::jsonb);
    removals jsonb := coalesce(body->'remove', '[]'::jsonb);
    updates jsonb := coalesce(body->'update', '[]'::jsonb);
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['add','remove','update'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Handle ID-based additions (string array = option IDs to link)
    IF jsonb_array_length(additions) > 0 AND jsonb_typeof(additions->0) = 'string' THEN
        PERFORM shop.p05_option_batch_add_by_ids(t, who, rid, additions);
    ELSIF jsonb_array_length(additions) > 0 THEN
        -- Inline option creation (object array with title/values)
        PERFORM shop.p05_option_batch_add_inline(t, who, rid, additions);
    END IF;

    -- Handle removals
    IF jsonb_array_length(removals) > 0 THEN
        PERFORM shop.p05_option_batch_remove_by_ids(t, who, rid, removals);
    END IF;

    -- Handle updates with ranks
    IF jsonb_array_length(updates) > 0 THEN
        PERFORM shop.p05_option_batch_update_values_with_ranks(t, who, rid, updates);
    END IF;

    RETURN shop.api_get_products_id_options(t, who, rid, '', '', '{}');
END;
$$;
```

---

## Patch 5: Replace Inventory Item Batch Handler (Route 943)

**File**: `examples/commerce/native/sql/91_admin.sql`
**Location**: Line 75
**Change**:
```sql
-- FROM:
WHEN 943 THEN result := shop.api_variantlinks_batch(t,who,rid,sub_id,third_id,body);
-- TO:
WHEN 943 THEN result := shop.p05_inventory_item_batch(t,who,rid,body);
```
**Reason**: Existing handler uses different parameter structure. Medusa expects per-variant inventory item operations with variant_id and inventory_item_id in each entry. `p05_inventory_item_batch` implements exact Medusa contract.

**Note**: Create wrapper for signature mismatch.

---

## Patch 6: Replace Variant Update Handler (Route 529)

**File**: `examples/commerce/native/sql/91_admin.sql`
**Location**: Line 137
**Change**:
```sql
-- FROM:
WHEN 529 THEN result := shop.api_post_products_id_variants_variant(t,who,rid,sub_id,third_id,body);
-- TO:
WHEN 529 THEN result := shop.p05_variant_update_preserve_prices(t,who,rid,sub_id,third_id,body);
```
**Reason**: Existing handler may not properly preserve prices when prices field is omitted. Medusa semantics require price preservation unless explicitly updated. `p05_variant_update_preserve_prices` validates no prices in body and calls `shop.catalog_variant_write` without touching prices.

**Note**: `sub_id` is the variant_id parameter.

---

## Patch 7: Wire Validators into Existing Handlers

**File**: `examples/commerce/native/admin/catalog/products.sql` (shop.api_get_products)
**Location**: Line 156 (after `filters jsonb := shop.catalog_product_filters(body);`)
**Add**:
```sql
-- Validate filters with extended p05 validator
PERFORM shop.p05_product_list_filters(filters);
```
**Reason**: Existing `shop.catalog_product_filters` does basic validation. `p05_product_list_filters` adds Medusa-style array filter support and comma-separated values.

---

**File**: `examples/commerce/native/admin/catalog/variants.sql` (shop.api_variants_create)
**Location**: Line 621 (function start)
**Add**:
```sql
-- Validate variant create body
PERFORM shop.p05_validate_variant_create(body);
-- Check for duplicate inventory items
IF body ? 'inventory_items' THEN
    PERFORM shop.p05_check_duplicate_inventory_items(body);
END IF;
-- Verify inventory items exist
IF body ? 'inventory_items' THEN
    PERFORM shop.p05_check_inventory_items_exist(t, ARRAY(SELECT jsonb_array_elements_text(body->'inventory_items'->'id')));
END IF;
```
**Reason**: Validators ensure Medusa error contracts (400 for missing required_quantity, 400 for nonexistent inventory item, 400 for duplicate inventory items).

---

**File**: `examples/commerce/native/admin/catalog/products.sql` (shop.publish)
**Location**: Line 1 (function start)
**Add**:
```sql
-- Validate product create body
PERFORM shop.p05_validate_product_create(body);
-- Check handle uniqueness
IF body ? 'handle' THEN
    PERFORM shop.p05_check_handle_unique(t, body->>'handle');
END IF;
```
**Reason**: Validators ensure Medusa error contracts (400 for invalid title, shipping_profile_id, variants/images/tags arrays, metadata).

---

## Patch 8: Grant Execute Permissions

**File**: `examples/commerce/native/grants.sql`
**Location**: End of file
**Add**:
```sql
-- P05 Product Lane: Grant execute on new SQL functions
GRANT EXECUTE ON FUNCTION
    shop.p05_metadata_merge(jsonb, jsonb),
    shop.p05_product_channels_replace(text, text, text, jsonb),
    shop.p05_product_update(text, text, text, text, text, jsonb),
    shop.p05_product_update(text, text, text, jsonb),
    shop.p05_variant_update_preserve_prices(text, text, text, text, text, jsonb),
    shop.p05_variant_update_preserve_prices(text, text, text, text, jsonb),
    shop.p05_option_batch_add_by_ids(text, text, text, jsonb),
    shop.p05_option_batch_remove_by_ids(text, text, text, jsonb),
    shop.p05_option_batch_add_inline(text, text, text, jsonb),
    shop.p05_option_batch_update_values_with_ranks(text, text, text, jsonb),
    shop.p05_option_batch_dispatch(text, text, text, text, text, jsonb),
    shop.p05_inventory_item_batch(text, text, text, jsonb),
    shop.p05_inventory_item_batch(text, text, text, text, text, jsonb),
    shop.p05_product_batch_full(text, text, jsonb),
    shop.p05_product_batch_full_wrapper(text, text, text, text, text, jsonb),
    shop.p05_collection_products_batch(text, text, text, jsonb),
    shop.p05_collection_products_batch(text, text, text, text, text, jsonb),
    shop.p05_product_list_filters(jsonb),
    shop.p05_validate_status(jsonb),
    shop.p05_check_handle_unique(text, text, text),
    shop.p05_check_variant_codes_unique(text, text, text, text, text, text),
    shop.p05_check_inventory_items_exist(text, text[]),
    shop.p05_check_duplicate_inventory_items(jsonb),
    shop.p05_validate_inventory_item_link(jsonb),
    shop.p05_validate_product_create(jsonb),
    shop.p05_validate_variant_create(jsonb),
    shop.p05_validate_product_update(jsonb),
    shop.p05_validate_product_batch(jsonb),
    shop.p05_validate_import_file(jsonb),
    shop.p05_validate_export_request(jsonb),
    shop.p05_validate_idempotency_key(text),
    shop.p05_check_tenant_ownership(text, text, text),
    shop.p05_validate_option_ranks(text, text, jsonb),
    shop.p05_validate_store_publishable_key(text, text),
    shop.p05_key_sales_channels(text, text),
    shop.p05_key_allows_channel(text, text),
    shop.p05_validate_sales_channels_in_key_scope(text, text, text[]),
    shop.p05_product_accessible_via_channels(text, text, text),
    shop.p05_product_sales_channels(text, text),
    shop.p05_can_import_products(text, text),
    shop.p05_can_export_products(text, text),
    shop.p05_record_import_start(text, text, text, jsonb),
    shop.p05_record_import_confirm(text, text, text),
    shop.p05_record_export_start(text, text, text, jsonb),
    shop.p05_record_export_complete(text, text, text),
    shop.p05_validate_sku_search_term(text),
    shop.p05_validate_batch_limit(text, integer, integer),
    shop.p05_validate_batch_payload(jsonb, text[]),
    shop.p05_validate_inventory_item_tenant(text, text),
    shop.p05_variant_has_reservations(text, text)
TO shop;
```
**Reason**: New SECURITY DEFINER/INVOKER functions require explicit grant to the shop role for execution.

---

## Patch 9: Update study.blood to Call All Check Functions

**File**: `examples/commerce/native/admin/p05_product/study.blood`
**Change**:
```blood
namespace storefront.verify

priv fn p05_study() needs { http.Client } fails { Failure } {
    p05_smoke()?
    p05_sql_reads_study()?
    p05_deny_checks()?
    p05_write_checks()?
}
```
**Reason**: Current study.blood only calls p05_smoke() and p05_sql_reads_study(). Missing p05_deny_checks() and p05_write_checks() which cover auth denial matrix and write path behaviors.

---

## Summary of Changes

| File | Lines Changed | Purpose |
|------|---------------|---------|
| 91_admin.sql | 7 dispatch entries | Wire p05 SQL functions to admin routes |
| p05_sql_writes.sql | +30 lines | Add wrapper functions and option batch dispatcher |
| grants.sql | +50 lines | Grant execute on 47 new SQL functions |
| products.sql | +10 lines | Wire validators into product create/list |
| variants.sql | +10 lines | Wire validators into variant create |
| study.blood | 2 lines | Add missing check function calls |
| smoke.blood | 0 | Keep as-is (canonical p05_smoke) |
| p05_sql_writes_wire.blood | -13 lines | Remove duplicate p05_smoke() |
| p05_sql_policy_wire.blood | -23 lines | Remove duplicate p05_smoke() |

**Total**: ~140 lines changed across 9 files.

**Expected Impact**: ~40 PARTIAL→COVERED transitions (route wiring enables p05 enhancements). Coverage improves from 65/105/49 to ~105/65/49.
