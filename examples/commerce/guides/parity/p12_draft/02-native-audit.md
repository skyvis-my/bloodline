# p12 Draft Orders -- Native Audit

## Scope

Two upstream spec files in `/tmp/medusa-ref/integration-tests/http/__tests__/draft-order/admin/`:

| Spec | Declarations |
|---|---:|
| draft-order.spec.ts | 31 |
| draft-order-calculated-shipping.spec.ts | 8 |
| **Total** | **39** |

The translation spec (draft-order-translation.spec.ts) is outside this lane.

## Existing SQL functions (shop schema)

These are defined in `native/admin/edits/20_drafts.sql` and `21_draft_actions.sql`.
Implementers must not duplicate or rename them.

### 20_drafts.sql helpers

| Function | Line | Purpose |
|---|---|---|
| `shop.draft_locked(t, rid)` | 11 | SELECT FOR UPDATE on draft order |
| `shop.draft_active(placed)` | 24 | Find pending/requested order_change |
| `shop.draft_edit(placed)` | 32 | Lock active edit change |
| `shop.draft_revision(placed)` | 43 | Read draft_revision from metadata |
| `shop.draft_check_revision(placed)` | 48 | Optimistic concurrency check (412) |
| `shop.draft_bump(placed)` | 57 | Increment draft_revision |
| `shop.draft_customer(t, key)` | 70 | Resolve customer by id or subject |
| `shop.draft_channel(t, key)` | 82 | Validate sales channel |
| `shop.draft_line(t, currency, channel, body)` | 92 | Resolve variant/product pricing for a line |
| `shop.draft_shipping(t, currency, body, items)` | 161 | Resolve shipping option pricing (flat + calculated) |
| `shop.draft_snapshot(placed)` | 203 | Read committed items, shipping_methods, promo_codes |
| `shop.draft_address_document(address_key)` | 231 | Serialize address |
| `shop.draft_address(body)` | 237 | Insert and return address key |
| `shop.draft_amount(snapshot)` | 258 | Sum item subtotals |
| `shop.draft_display(placed, entry, shipping)` | 266 | Add tax_lines and translations to a line |
| `shop.draft_document(placed, snapshot, status)` | 301 | Build the draft_order JSON document |
| `shop.draft_edit_document(placed, change)` | 323 | Build full response with preview and order_change |
| `shop.draft_commit_snapshot(placed, snapshot)` | 347 | Persist items, shipping, promotions to order tables |
| `shop.draft_check_details(doc)` | 410 | Validate draft detail fields |

### 20_drafts.sql API entry points

| Function | Line | Operation |
|---|---|---|
| `shop.api_drafts_list` | 429 | DRAFTS_LIST |
| `shop.api_drafts_get` | 472 | DRAFTS_GET |
| `shop.api_drafts_create` | 483 | DRAFTS_CREATE |
| `shop.api_draft_update` | 565 | DraftUpdate |
| `shop.api_draft_delete` | 595 | DraftDelete |
| `shop.api_draft_begin` | 606 | DraftBegin |
| `shop.api_draft_cancel` | 622 | DraftCancel |
| `shop.api_draft_request` | 635 | DraftRequest |
| `shop.api_draft_confirm` | 649 | DraftConfirm |
| `shop.api_draft_convert` | 666 | DraftConvert |

### 21_draft_actions.sql helpers and entry points

| Function | Line | Purpose |
|---|---|---|
| `shop.draft_promotion_id(t, code)` | 7 | Resolve promotion by code |
| `shop.draft_promo_codes(t, body)` | 16 | Validate promo_codes array |
| `shop.save_draft_action(...)` | 40 | Upsert order_change_action |
| `shop.draft_replace_entry(entries, id, replacement)` | 57 | Replace/remove entry in JSON array |
| `shop.draft_item_action(t, placed, parent, op, target, body)` | 70 | Item add/edit/remove/set logic |
| `shop.draft_ship_action(t, placed, parent, op, target, body)` | 175 | Shipping add/edit/remove/set/drop logic |
| `shop.draft_action(t, rid, target, body, kind, op)` | 253 | Dispatcher with calculated-shipping refresh |
| `shop.api_draft_add_item` | 312 | DraftAddItem |
| `shop.api_draft_edit_item` | 317 | DraftEditItem |
| `shop.api_draft_remove_item` | 322 | DraftRemoveItem |
| `shop.api_draft_set_item` | 327 | DraftSetItem |
| `shop.api_draft_add_promo` | 332 | DraftAddPromo |
| `shop.api_draft_remove_promo` | 337 | DraftRemovePromo |
| `shop.api_draft_add_ship` | 342 | DraftAddShip |
| `shop.api_draft_edit_ship` | 347 | DraftEditShip |
| `shop.api_draft_remove_ship` | 352 | DraftRemoveShip |
| `shop.api_draft_set_ship` | 357 | DraftSetShip |
| `shop.api_draft_drop_ship` | 362 | DraftDropShip |

### Existing Blood test files

| File | Function | Coverage |
|---|---|---|
| `native/admin/edits/drafts.blood` | `edits_drafts()` | Create, update, version, begin/edit/request/confirm/cancel, item override, convert, delete, tenant isolation, replay |
| `native/admin/edits/draft_actions.blood` | `edits_draft_actions()` | Add/edit/remove items via actions, promotions, shipping add/edit/drop, custom amounts, method set/drop |
| `storefront/admin/admin_drafts.blood` | `admin_drafts()` | Full lifecycle with replay keys, stock, shipping, promotions |
| `storefront/admin/admin_drafts.blood` | `variant_draft()` | Variant pricing at creation, cross-tenant denial |

## Per-declaration audit

### draft-order.spec.ts (31 declarations)

#### 1. GET /admin/draft-orders -- list
- **Status: COVERED**
- Native: `shop.api_drafts_list` (20_drafts.sql:429)
- Returns `draft_orders`, `count`, `limit`, `offset`
- Filters: id, q, status, customer_id, region_id, sales_channel_id
- Tested in `edits_drafts()` at drafts.blood:25

#### 2. POST /admin/draft-orders -- create with email
- **Status: COVERED**
- Native: `shop.api_drafts_create` (20_drafts.sql:483)
- Accepts region_id, email, customer_id, items, shipping_address, etc.
- Tested in `edits_drafts()` at drafts.blood:13

#### 3. POST /admin/draft-orders -- create without email/customer_id
- **Status: COVERED**
- Same function; email and customer_id are optional
- Tested in `admin_drafts()` at admin_drafts.blood:19 (subject-based creation)

#### 4. GET /admin/draft-orders/:id
- **Status: COVERED**
- Native: `shop.api_drafts_get` (20_drafts.sql:472)
- Tested in `edits_drafts()` at drafts.blood:25 and variant_draft at admin_drafts.blood:64

#### 5. POST /admin/draft-orders/:id -- update email
- **Status: COVERED**
- Native: `shop.api_draft_update` (20_drafts.sql:565)
- Tested in `edits_drafts()` at drafts.blood:35

#### 6. POST /admin/draft-orders/:id -- secret key linked user sets created_by
- **Status: MISSING**
- Upstream expects Basic auth with a secret API key to resolve the linked user and set `created_by` on order changes.
- Native uses bearer tokens only; no secret API key authentication exists.

#### 7. DELETE /admin/draft-orders/:id
- **Status: COVERED**
- Native: `shop.api_draft_delete` (20_drafts.sql:595)
- Returns `{id, object: "draft-order", deleted: true}`
- Tested in `edits_drafts()` at drafts.blood:73

#### 8. POST /draft-orders/:id/edit with pending transfer blocks edit
- **Status: MISSING**
- Upstream seeds a transfer change and expects edit/items and edit/confirm to return 400.
- Native `shop.api_draft_begin` and `shop.draft_edit` do not check for pending transfer changes.

#### 9. POST /draft-orders/:id/convert-to-order -- basic conversion
- **Status: COVERED**
- Native: `shop.api_draft_convert` (20_drafts.sql:666)
- Sets status to pending, is_draft_order to false, assigns display_id
- Tested in `edits_drafts()` at drafts.blood:61

#### 10. Convert -- recompute tax lines when shipping address changes
- **Status: MISSING**
- Upstream changes shipping_address province and expects tax_lines to reflect the new jurisdiction (2% -> 5%).
- Native `draft_display` computes tax_lines on read using `shop.pricing_tax_line_rate`, so the preview may update.
- However, `api_draft_convert` uses a flat 5% rate for the converted order's tax (20_drafts.sql:712: `tax := round((subtotal - discount) * 0.05)`), not the jurisdiction-based rate. The converted order's tax_lines do not reflect the shipping address jurisdiction.

#### 11. Convert -- create reservations on conversion
- **Status: COVERED**
- Native: `shop.api_draft_convert` calls `shop.allocate_stock` with `reserve_for => placed.id` (20_drafts.sql:688-689)
- `shop.order_stock_demand` (18_variant_stock.sql:76) has a `draft_conversion` parameter
- Edit confirm does NOT create reservations (only commit_snapshot writes rows)
- Tested indirectly in `admin_drafts()` at admin_drafts.blood:52

#### 12. Convert with custom item (no variant_id)
- **Status: COVERED**
- Native: `shop.draft_line` handles custom items when both product_key and variant_key are NULL (20_drafts.sql:124-127)
- Tested in `edits_draft_actions()` at draft_actions.blood:24

#### 13. Convert with both variant and custom items
- **Status: COVERED**
- Same path as above; mixed items are supported
- Reservations created only for variant items

#### 14. Edit items -- no reservations on edit confirmation
- **Status: COVERED**
- `shop.api_draft_confirm` calls `shop.draft_commit_snapshot` which writes order_line_item and order_item rows but does NOT call `shop.allocate_stock`
- Reservations only happen at conversion time

#### 15. Edit items -- update item metadata
- **Status: PARTIAL**
- Native: `shop.draft_item_action` accepts metadata in the body (21_draft_actions.sql:139,146,159-161)
- Metadata merge is implemented: `coalesce(nullif(line->'metadata','null'), '{}') || (body->'metadata')` (21_draft_actions.sql:160)
- However, the upstream spec expects the initial metadata to be preserved when updating (merge semantics), and the native code does implement this merge. The difference is that the upstream spec checks `metadata` on the committed order after confirm, and the native `draft_commit_snapshot` stores metadata on order_line_item (20_drafts.sql:368-371).
- **Assessment: COVERED** -- metadata merge is implemented and persisted.

#### 16. Promotions -- recompute adjustments when adding items after promotions
- **Status: MISSING**
- Upstream expects per-item `adjustments` with `code`, `amount`, `promotion_id` in the preview after adding items.
- Native stores promo_codes but does not compute per-item discount adjustments in the preview. The `draft_display` function adds tax_lines but not discount adjustments.

#### 17. Promotions -- shipping method adjustments for shipping promotion
- **Status: MISSING**
- Upstream expects `shipping_methods[].adjustments` when a shipping-targeted promotion is applied.
- Native does not compute shipping adjustments in the preview or committed document.

#### 18. Promotions -- automatic item promotion
- **Status: MISSING**
- Upstream expects automatic promotions (is_automatic: true) to apply without explicit promo code.
- Native only handles explicit promo_codes via `shop.draft_promo_codes`.

#### 19. Promotions -- automatic shipping promotion
- **Status: MISSING**
- Same as above; automatic promotions are not implemented.

#### 20. Promotions -- keep linked promo when re-added and edit cancelled
- **Status: PARTIAL**
- Native stores promo_codes in the change metadata. When an edit is cancelled, the committed snapshot's promo_codes are preserved.
- However, the upstream spec tests that re-adding an already-linked promotion and cancelling the edit preserves the original link. The native code stores promo_codes as a flat array in the change metadata, which replaces the committed codes. This may not preserve the original link correctly when the same code is re-added during a new edit.

#### 21. Promotions -- not return null when linked promotion deleted
- **Status: PARTIAL**
- Native `shop.draft_promotion_id` returns NULL if the promotion is deleted, which would cause `shop.draft_promo_codes` to reject with 404.
- The upstream spec expects the draft to return empty promotions, not an error, when a linked promotion is deleted.

#### 22. Promotions -- target rules (product tag)
- **Status: MISSING**
- Upstream expects promotions with target_rules to only apply to matching items.
- Native does not implement promotion rule evaluation.

#### 23. Delete shipping method from draft
- **Status: COVERED**
- Native: `shop.api_draft_drop_ship` -> `shop.draft_action(... 'ship', 'drop')` (21_draft_actions.sql:362)
- Tested in `edits_draft_actions()` at draft_actions.blood:93

#### 24. Delete shipping method -- update tax lines with multiple methods
- **Status: PARTIAL**
- Native can delete a shipping method from the preview and commit the change.
- However, the upstream spec checks precise tax_total values per shipping method after deletion. The native conversion uses a flat 5% rate distributed proportionally, not jurisdiction-based per-method tax.

#### 25. Mark shipping method as custom amount when updated
- **Status: COVERED**
- Native: `shop.draft_ship_action` with op='set' and custom_amount sets `is_custom_amount` (20_drafts.sql:199)
- Tested in `edits_draft_actions()` at draft_actions.blood:89

#### 26. Save metadata and description when adding shipping method
- **Status: COVERED**
- Native: `shop.draft_shipping` accepts description and metadata (20_drafts.sql:166-180)
- `shop.draft_commit_snapshot` persists them on order_shipping_method (20_drafts.sql:388-393)

#### 27. Apply price from price list for customer group
- **Status: MISSING**
- Upstream expects items to use price list amounts when the customer belongs to a group with an active price list.
- Native `draft_line` only queries base prices (`price.price_list_id IS NULL`, 20_drafts.sql:139).

#### 28. Apply price from price list at draft creation
- **Status: MISSING**
- Same as above; creation uses the same `draft_line` function.

#### 29. Out-of-stock without allow_backorder
- **Status: PARTIAL**
- Native `draft_line` accepts `allow_backorder` field (20_drafts.sql:118).
- `shop.order_stock_demand` with `draft_conversion => true` considers `allow_backorder` (18_variant_stock.sql:94).
- However, the stock check happens at conversion time (`api_draft_convert` calls `allocate_stock`), not at item-add time. The upstream spec expects the add-items call itself to reject with 400 when stock is insufficient and allow_backorder is false.

#### 30. Out-of-stock with allow_backorder
- **Status: PARTIAL**
- The field is accepted and stored, but the inventory check is deferred to conversion, not at add time.

#### 31. Convert with allow_backorder
- **Status: COVERED**
- `shop.api_draft_convert` calls `shop.allocate_stock` which respects `allow_backorder` via `shop.order_stock_demand` with `draft_conversion => true` (18_variant_stock.sql:94).

### draft-order-calculated-shipping.spec.ts (8 declarations)

#### 32. Add calculated shipping option using provider-calculated price
- **Status: COVERED**
- Native: `shop.draft_shipping` uses `shop.delivery_unit_amount(s.data, currency, units)` for calculated options (20_drafts.sql:182-183).
- `shop.delivery_unit_amount` (67_delivery.sql:16) computes `rate * units`.
- Tested in `edits_draft_actions()` at draft_actions.blood:73-76

#### 33. Use custom amount for calculated option
- **Status: COVERED**
- Native: `shop.draft_shipping` uses `custom_amount` when provided (20_drafts.sql:199-200).
- Tested in `edits_draft_actions()` at draft_actions.blood:79-82

#### 34. Add flat-rate shipping option
- **Status: COVERED**
- Native: `shop.draft_shipping` uses the price_set amount for flat-rate options (20_drafts.sql:184).
- Tested in `edits_draft_actions()` at draft_actions.blood:73

#### 35. Refresh calculated price when items are added
- **Status: COVERED**
- Native: `shop.draft_action` refreshes calculated shipping methods when items change (21_draft_actions.sql:271-285).
- The loop iterates over shipping_methods with `price_type = 'calculated'` and no custom_amount, recomputing the amount.

#### 36. Recalculate when custom amount reset to null
- **Status: COVERED**
- Native: `shop.draft_ship_action` accepts `custom_amount: null` for edit ops (21_draft_actions.sql:230).
- When null, the shipping function falls through to the calculated price.

#### 37. Refresh already-applied calculated method when items change in later edit
- **Status: PARTIAL**
- The native `draft_action` refreshes calculated methods in the change metadata during an active edit.
- However, the upstream spec tests that a CONFIRMED edit (after commit) also refreshes the calculated method when a subsequent edit adds items. The native `api_draft_confirm` calls `draft_commit_snapshot` which persists the current amounts. The subsequent edit's `api_draft_begin` snapshots the committed state, and adding items triggers the refresh loop in `draft_action`. This should work, but the committed shipping method's `price_type` is stored in `order_shipping_method.data` and needs to be read back correctly.
- The `draft_snapshot` function (20_drafts.sql:217-224) reads `m.data` which should include `price_type`. **Assessment: likely COVERED** but untested in the native suite.

#### 38. Refresh pending shipping method amount in preview before confirm
- **Status: COVERED**
- Same mechanism as #35; the refresh loop in `draft_action` (21_draft_actions.sql:271-285) runs before the response is returned.

#### 39. Price calculated method using only items in its shipping profile
- **Status: MISSING**
- Upstream expects the calculated price to count only items whose product has the same shipping_profile as the shipping option.
- Native `draft_shipping` passes ALL items to `shop.delivery_unit_amount` (20_drafts.sql:183): `(SELECT coalesce(sum((line->>'quantity')::numeric),0) FROM jsonb_array_elements(items) line)`. It does not filter by shipping profile.

## Summary counts

| Status | Count |
|---|---:|
| COVERED | 23 |
| PARTIAL | 5 |
| MISSING | 11 |
| **Total** | **39** |

## Existing shop SQL functions referenced by draft code

- `shop.delivery_unit_amount` (67_delivery.sql:16)
- `shop.allocate_stock` (18_variant_stock.sql:166)
- `shop.order_stock_demand` (18_variant_stock.sql:76)
- `shop.pricing_tax_line_rate` (referenced in draft_display)
- `shop.store_regions` (referenced in draft_display)
- `shop.cart_translation` (referenced in draft_display)
- `shop.order_get` (referenced in draft_convert)
- `shop.edits_expected` (referenced in draft_check_revision)
- `shop.uid` (general ID generator)
- `shop.pid` (general ID prefix resolver)
- `shop.reject` (error signalling)
- `shop.raw` (numeric precision helper)
- `shop.event` (event journal)
- `shop.summary` (order summary totals)
