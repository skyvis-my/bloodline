# p12 Draft Orders -- Consolidated Patches for Serial Integrator

All patches target files outside the p12_draft lane. Each patch is atomic and
ordered so later patches can depend on earlier ones. No two patches touch the
same anchor line.

---

## Patch A: Grant shipping_profile SELECT to shop

**File**: `native/admin/edits/20_drafts.sql` (top, after existing GRANTs)
**Add**:
```sql
GRANT SELECT ON public.shipping_profile TO shop;
```
**Reason**: Patch E needs to join product -> shipping_profile. The p12_sql_writes.sql already issues this GRANT but the integrator should ensure it is present in the main file if not already granted elsewhere.

---

## Patch B: Wire pending-transfer check into draft edit entry

**File**: `native/admin/edits/20_drafts.sql`
**Anchor**: Line 612 (`IF NOT placed.is_draft_order OR (shop.draft_active(placed)).id IS NOT NULL THEN PERFORM shop.reject(400); END IF;`)
**Add after** the existing line:
```sql
    PERFORM shop.p12_check_no_pending_transfer(placed);
```
**Reason**: Declarations #8. Upstream expects pending transfer to block edit/items and edit/confirm. The helper exists in `p12_sql_policy.sql:21`.

---

## Patch C: Wire stock check into item-add action

**File**: `native/admin/edits/21_draft_actions.sql`
**Anchor**: After line 92 (start of `shop.draft_item_action`, after the variant lookup)
**Add**:
```sql
    IF NOT shop.p12_check_stock_available(t, variant_id, quantity, placed.sales_channel_id)
       AND NOT allow_backorder THEN
        PERFORM shop.reject(400);
    END IF;
```
**Reason**: Declarations #13-14. Upstream rejects out-of-stock at add time unless allow_backorder. Helper exists in `p12_sql_policy.sql:184` and `p12_sql_writes.sql:13`.

---

## Patch D: Wire per-item and shipping promotion adjustments into draft_document

**File**: `native/admin/edits/20_drafts.sql`
**Anchor**: Line 301 (`shop.draft_document`) -- inside the item serialization loop, after building each item's JSON
**Add** to each item object:
```sql
    || jsonb_build_object('adjustments', shop.p12_item_adjustments(t, snapshot))
```
**Anchor 2**: Line 388-393 (`draft_commit_snapshot`, shipping method persist) -- add adjustments to shipping method JSON
**Add**:
```sql
    || jsonb_build_object('adjustments', shop.p12_shipping_adjustments(t, snapshot))
```
**Reason**: Declarations #21-22. Upstream expects per-item `adjustments` array and `shipping_methods[].adjustments` when promotions are applied. Helpers exist in `p12_sql_policy.sql:62` and `p12_sql_policy.sql:130`.

---

## Patch E: Wire shipping-profile filtering into calculated shipping

**File**: `native/admin/edits/20_drafts.sql`
**Anchor**: Line 183 (`(SELECT coalesce(sum((line->>'quantity')::numeric),0) FROM jsonb_array_elements(items) line)`)
**Replace** with:
```sql
    (SELECT coalesce(sum((line->>'quantity')::numeric),0)
     FROM jsonb_array_elements(shop.p12_filter_items_by_shipping_profile(items, s.id)) line)
```
**Reason**: Declaration #39. Upstream prices calculated shipping using only items matching the option's shipping profile. Helper exists in `p12_sql_writes.sql:47`.

---

## Patch F: Wire price list lookup into draft_line

**File**: `native/admin/edits/20_drafts.sql`
**Anchor**: Line 139 (`AND price.price_list_id IS NULL AND price.currency_code = currency`)
**Replace** the price lookup block (lines 136-140) with:
```sql
    JOIN public.price price ON price.price_set_id = ps.id AND price.deleted_at IS NULL
        AND price.currency_code = currency
        AND price.min_quantity IS NULL AND price.max_quantity IS NULL
        AND (price.price_list_id IS NULL
             OR price.price_list_id = shop.p12_get_price_list_amount(t, customer_id))
```
**Also** add `compare_at_unit_price` to the result JSON (line 151-157) using the base price when a price list amount is used.
**Reason**: Declarations #11-12. Upstream applies price list amounts for customer groups. Helper exists in `p12_sql_writes.sql`.

---

## Patch G: Replace flat tax with jurisdiction-based rate in conversion

**File**: `native/admin/edits/20_drafts.sql`
**Anchor**: Line 712 (`tax := round((subtotal - discount) * 0.05);`)
**Replace** with:
```sql
    tax := round((subtotal - discount) * shop.pricing_tax_line_rate(placed.shipping_address_id));
```
**Reason**: Declaration #17. Upstream recomputes tax when shipping address changes. The preview already uses `shop.pricing_tax_line_rate` via `draft_display`; conversion should too.

---

## Patch H: Wire deleted-promotion graceful handling

**File**: `native/admin/edits/21_draft_actions.sql`
**Anchor**: Line 7 (`shop.draft_promotion_id`) -- in the resolution logic
**Replace** the NULL rejection with a call to `shop.p12_filter_valid_promo_codes`:
```sql
    codes := shop.p12_filter_valid_promo_codes(t, body->'promo_codes');
```
**Reason**: Declaration #26. Upstream returns empty promotions when a linked promotion is deleted, not 404. Helper exists in `p12_sql_policy.sql:43`.

---

## Patch I: Wire validation helpers into api_drafts_create

**File**: `native/admin/edits/20_drafts.sql`
**Anchor**: Lines 508-548 (validation block in `shop.api_drafts_create`)
**Changes** (all optional, improve error precision):
1. After line 508, add: `PERFORM shop.p12_validate_email(body);`
2. Replace line 510-514 region lookup with: `area := shop.p12_validate_region(t, body);` (keep legacy path)
3. Replace line 515 currency check with: `PERFORM shop.p12_validate_currency(area, body);`
4. Replace line 516 channel lookup with: `channel_key := shop.p12_validate_channel(t, body);`
5. Replace line 517 customer lookup with: `selected_customer := shop.p12_validate_customer(t, body);`
6. Replace lines 518-519 items array check with: `PERFORM shop.p12_validate_items(body);`
7. Replace lines 538-541 shipping methods check with: `PERFORM shop.p12_validate_shipping_methods(body);`
8. Replace line 548 promo codes with: `codes := shop.p12_validate_promo_codes(t, body);`

**Reason**: Input validation. Helpers exist in `p12_sql_validate.sql`. These provide more precise error codes (400 vs generic 404) and format validation.

---

## Patch J: Wire validation helpers into api_draft_update and api_drafts_list

**File**: `native/admin/edits/20_drafts.sql`
**Anchor 1**: Line 571-573 (update body validation in `shop.api_draft_update`)
**Replace** with: `PERFORM shop.p12_validate_update_body(body);`

**Anchor 2**: Lines 436-444 (pagination validation in `shop.api_drafts_list`)
**Replace** with:
```sql
    PERFORM shop.p12_validate_list_filters(body);
    DECLARE pagination jsonb := shop.p12_validate_pagination(body);
    page_limit := (pagination->>'limit')::integer;
    page_offset := (pagination->>'offset')::integer;
```

**Reason**: Centralized validation with status enum checking and format validation. Helpers exist in `p12_sql_validate.sql`.

---

## Patch K: Wire validation into api_drafts_get, api_draft_begin, api_draft_convert

**File**: `native/admin/edits/20_drafts.sql`
**Anchor 1**: Lines 476-479 (draft lookup in `shop.api_drafts_get`)
**Replace** with: `placed := shop.p12_validate_draft_id(t, rid);`

**Anchor 2**: Line 612 (edit eligibility in `shop.api_draft_begin`)
**Replace** with: `PERFORM shop.p12_validate_editable(placed);`

**Anchor 3**: Line 684 (convert eligibility in `shop.api_draft_convert`)
**Replace** with: `PERFORM shop.p12_validate_convertible(placed);`

**Reason**: Centralized validation with precise error codes. Helpers exist in `p12_sql_validate.sql`.

---

## Application order

Apply A first (GRANT), then B-H (feature patches), then I-K (validation patches).
Each patch is independent within its group.
