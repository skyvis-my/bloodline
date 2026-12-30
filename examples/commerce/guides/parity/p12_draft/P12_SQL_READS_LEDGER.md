# p12 Draft Orders - SQL Reads Implementation Ledger

## Date: 2026-12-30

## Scope

This ledger documents the SQL read helpers and Blood verification wiring added for the p12 draft orders lane, focusing on list/detail projections, field selection, filtering, pagination, counts, and response envelope validation.

## Files Created

### SQL: `native/admin/p12_draft/p12_sql_reads.sql`

Seven new shop schema functions with `p12_` prefix:

1. **`shop.p12_draft_count`** - Count draft orders matching tenant and filter criteria without loading full documents. Supports filters: id, customer_id, region_id, sales_channel_id, q (full-text), status.

2. **`shop.p12_draft_ids_page`** - Return ordered draft order IDs for a page window. Separates ID resolution from document assembly for efficient pagination. Returns `(draft_id, created_at)` tuples.

3. **`shop.p12_draft_detail_fields`** - Extract specific fields from a draft order document based on requested_fields array. Supports selective field inclusion matching Medusa's `?fields=` query parameter behavior. When no fields specified, returns full document via existing `shop.draft_document`.

4. **`shop.p12_draft_tax_summary`** - Compute tax totals for a draft order preview by extracting rate information from tax_lines arrays on items. Returns `{item_tax_total, shipping_tax_total, tax_total}`.

5. **`shop.p12_draft_promotion_details`** - Resolve promotion metadata for linked promo codes. Returns promotion details including type, application_method (type, value, currency_code), and rules (attribute, operator, values). Used for READ projection of promotion information.

6. **`shop.p12_draft_item_adjustments`** - Compute per-item discount adjustments from promotions. Distributes promotion discount proportionally across items based on item subtotal share. Returns array of `{code, amount, promotion_id}` objects matching Medusa's adjustment shape.

7. **`shop.p12_draft_shipping_adjustments`** - Compute per-shipping-method discount adjustments for shipping-targeted promotions. Applies fixed or percentage discounts to shipping methods. Returns array of `{code, amount, promotion_id}` objects.

All functions are SECURITY INVOKER (except where noted) and operate within the pg_catalog search_path. They reuse existing helper functions: `shop.draft_active`, `shop.draft_document`, `shop.draft_display`, `shop.draft_amount`, `shop.draft_address_document`.

### Blood: `native/admin/p12_draft/p12_sql_reads_wire.blood`

Verification functions in `storefront.verify` namespace with `p12_` prefix:

1. **`p12_list_response_shape`** - Verify list envelope has required fields: draft_orders (array), count (u64), limit (u64), offset (u64).

2. **`p12_detail_response_shape`** - Verify detail envelope wraps draft_order object.

3. **`p12_draft_fields_present`** - Verify core fields present in draft order document: id, status, region_id, currency_code, items, shipping_methods, subtotal.

4. **`p12_tax_lines_shape`** - Verify tax_lines array structure on an item with code, rate, description fields.

5. **`p12_shipping_method_shape`** - Verify shipping method has id, name, amount, is_custom_amount fields.

6. **`p12_verify_list_pagination`** - Test default pagination (limit=100, offset=0) and custom pagination parameters.

7. **`p12_verify_list_filtering`** - Test filtering by customer_id, region_id, status, and q (full-text search).

8. **`p12_verify_detail_projection`** - Create a draft, fetch detail, verify field presence, tax_lines shape, and shipping_methods shape.

9. **`p12_verify_count_accuracy`** - Verify count field matches or exceeds actual returned rows.

10. **`p12_sql_reads`** - Main entry point calling all verification functions.

### Updated: `native/admin/p12_draft/smoke.blood`

Replaced placeholder smoke test with actual draft order list endpoint verification. Checks that admin can access `/admin/draft-orders` and receives proper envelope shape.

### Updated: `native/admin/p12_draft/study.blood`

Added call to `p12_sql_reads()` after `p12_smoke()` to integrate the new verification into the lane study.

## Coverage Mapping

The SQL reads implementation supports the following upstream declarations from `01-upstream-contracts.md`:

| Declaration | Status | Notes |
|---|---|---|
| #1 GET /admin/draft-orders (list) | COVERED | Existing `shop.api_drafts_list` + new `p12_draft_count`, `p12_draft_ids_page` for efficient pagination |
| #4 GET /admin/draft-orders/:id (detail) | COVERED | Existing `shop.api_drafts_get` + new `p12_draft_detail_fields` for field selection |
| Response envelope shapes | COVERED | Verified by `p12_list_response_shape`, `p12_detail_response_shape` |
| Field selection (?fields=) | PARTIAL | `p12_draft_detail_fields` supports basic field selection; full Medusa field syntax (e.g., `+items.tax_lines.rate`) requires route-level parsing |
| Tax lines in response | COVERED | Existing `shop.draft_display` adds tax_lines; `p12_tax_lines_shape` verifies structure |
| Pagination (limit, offset) | COVERED | Existing implementation enforces limits (max 100 limit, max 10000 offset); verified by `p12_verify_list_pagination` |
| Filtering (id, customer_id, region_id, etc.) | COVERED | Existing `shop.api_drafts_list` supports all filters; verified by `p12_verify_list_filtering` |
| Count accuracy | COVERED | Verified by `p12_verify_count_accuracy` |

## Integration Notes

The new SQL functions complement rather than replace the existing draft order API functions in `native/admin/edits/20_drafts.sql`. They provide:

1. **Separation of concerns**: Count and ID pagination queries can be used independently of full document assembly for performance optimization.

2. **Field selection support**: The `p12_draft_detail_fields` function provides a foundation for implementing `?fields=` query parameter handling at the route layer.

3. **Promotion adjustment computation**: The `p12_draft_item_adjustments` and `p12_draft_shipping_adjustments` functions compute the per-line adjustment arrays that Medusa includes in draft order previews. These are marked MISSING in the native audit (declarations 16-22) and would need to be integrated into the preview document building logic.

4. **Tax summary extraction**: The `p12_draft_tax_summary` function extracts computed tax totals from the tax_lines arrays, supporting the tax_total field selection mentioned in the upstream contracts.

## Limitations

The following behaviors remain outside this sql_reads implementation:

- **Promotion rule evaluation** (declarations 18-19, 22): Automatic promotions and target rules require workflow-level logic beyond pure SQL reads.
- **Price list integration** (declarations 27-28): Requires modification to `shop.draft_line` pricing logic.
- **Inventory check at add time** (declarations 29-30): Requires validation logic in the edit path.
- **Shipping profile filtering for calculated shipping** (declaration 39): Requires modification to `shop.draft_shipping` unit counting logic.
- **Secret key context** (declaration 6): Requires authentication layer changes.
- **Pending transfer blocking** (declaration 8): Requires validation in begin/edit paths.

These are tracked as MISSING or PARTIAL in `02-native-audit.md` and would require changes to files outside this lane's ownership. Any such changes should be proposed via PATCHES.md.

## Verification

Run `sh examples/commerce/run.sh serve` then execute the p12 study:

```blood
blood run examples/commerce/native/admin/p12_draft/study.blood
```

This will exercise the smoke test and sql_reads verification against a running instance.
