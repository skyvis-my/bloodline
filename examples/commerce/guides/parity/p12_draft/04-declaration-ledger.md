# p12 Draft Orders - Declaration Ledger

Total upstream declarations: 39 (31 from draft-order.spec.ts, 8 from draft-order-calculated-shipping.spec.ts)
Covered: 22 | Partial: 8 | Missing: 9

## Cluster A: Draft order CRUD

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 1 | draft-order.spec.ts:181 | should get a list of draft orders | GET /admin/draft-orders | COVERED | native/admin/edits/20_drafts.sql:429 shop.api_drafts_list; tested in native/admin/edits/drafts.blood:25 | -- |
| 2 | draft-order.spec.ts:198 | should create a draft order | POST /admin/draft-orders | COVERED | native/admin/edits/20_drafts.sql:483 shop.api_drafts_create; tested in drafts.blood:13 | -- |
| 3 | draft-order.spec.ts:213 | should create without email or customer_id | POST /admin/draft-orders | COVERED | native/admin/edits/20_drafts.sql:483 email and customer_id optional; tested in storefront/admin/admin_drafts.blood:19 | -- |
| 4 | draft-order.spec.ts:231 | should get a draft order | GET /admin/draft-orders/:id | COVERED | native/admin/edits/20_drafts.sql:472 shop.api_drafts_get; tested in drafts.blood:25 | -- |
| 5 | draft-order.spec.ts:244 | should update a draft order | POST /admin/draft-orders/:id | COVERED | native/admin/edits/20_drafts.sql:565 shop.api_draft_update; tested in drafts.blood:35 | -- |
| 6 | draft-order.spec.ts:256 | should use secret key linked user to set created_by | POST /admin/draft-orders/:id (Basic auth) | MISSING | -- | Native uses bearer tokens only; no secret API key authentication context exists. Requires auth middleware change to resolve secret_key_context.created_by. |
| 7 | draft-order.spec.ts:301 | should delete a draft order | DELETE /admin/draft-orders/:id | COVERED | native/admin/edits/20_drafts.sql:595 shop.api_draft_delete; tested in drafts.blood:73 | -- |

## Cluster B: Draft order edit lifecycle

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 8 | draft-order.spec.ts:319 | should not treat pending transfer as draft order edit | POST edit/items, POST edit/confirm | PARTIAL | native/admin/p12_draft/p12_sql_policy.sql:10 shop.p12_has_pending_transfer detects transfers; native/admin/edits/20_drafts.sql:606 shop.api_draft_begin does not call it | Wire p12_check_no_pending_transfer into shop.api_draft_begin and shop.draft_edit so pending transfers block edit/items and edit/confirm with 400. PATCHES.md Patch 5. |
| 9 | draft-order.spec.ts:861 | should not create reservations on edit confirmation | POST edit, POST edit/items, POST edit/confirm, GET /admin/reservations | COVERED | native/admin/edits/20_drafts.sql:649 shop.api_draft_confirm calls draft_commit_snapshot which writes order_line_item rows but does NOT call shop.allocate_stock; reservations only at conversion | -- |
| 10 | draft-order.spec.ts:973 | should update item metadata | POST edit/items with metadata, POST edit/confirm, GET | COVERED | native/admin/edits/21_draft_actions.sql:160 metadata merge via coalesce/|| operator; native/admin/edits/20_drafts.sql:368 draft_commit_snapshot persists metadata on order_line_item | -- |
| 11 | draft-order.spec.ts:2310 | should apply price from price list for customer group on edit | POST edit/items | MISSING | native/admin/edits/20_drafts.sql:139 draft_line filters price.price_list_id IS NULL | Modify draft_line to call shop.p12_get_price_list_amount when customer belongs to a group with active price list. PATCHES.md Patch 6. Also need compare_at_unit_price from original base price. |
| 12 | draft-order.spec.ts:2345 | should apply price from price list for customer group at creation | POST /admin/draft-orders with items | MISSING | Same as #11; creation uses same draft_line function | Same as #11. |

## Cluster C: Draft order edit items

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 13 | draft-order.spec.ts:2448 | should not allow adding out-of-stock variant without allow_backorder | POST edit/items | PARTIAL | native/admin/edits/20_drafts.sql:118 draft_line accepts allow_backorder; native/admin/edits/18_variant_stock.sql:94 shop.order_stock_demand respects it at conversion | Move stock check from conversion time to item-add time. Wire shop.p12_validate_item_stock or shop.p12_check_stock_available into shop.draft_item_action (21_draft_actions.sql:70). PATCHES.md Patch 2. |
| 14 | draft-order.spec.ts:2465 | should allow adding out-of-stock variant when allow_backorder is true | POST edit/items | PARTIAL | Same as #13; field accepted and stored but check deferred | Same as #13. |
| 15 | draft-order.spec.ts:2489 | should convert with out-of-stock item added with allow_backorder | POST edit/items, POST edit/confirm, POST convert-to-order | COVERED | native/admin/edits/20_drafts.sql:688 shop.api_draft_convert calls shop.allocate_stock; native/admin/edits/18_variant_stock.sql:94 order_stock_demand with draft_conversion=true respects allow_backorder | -- |

## Cluster D: Draft order conversion to order

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 16 | draft-order.spec.ts:461 | should convert a draft order to an order | POST convert-to-order | COVERED | native/admin/edits/20_drafts.sql:666 shop.api_draft_convert sets status=pending, is_draft_order=false; tested in drafts.blood:61 | -- |
| 17 | draft-order.spec.ts:472 | should recompute tax lines when shipping address changes | POST update (shipping_address), POST convert-to-order | PARTIAL | native/admin/edits/20_drafts.sql:712 tax := round((subtotal - discount) * 0.05) uses flat 5% rate | Replace flat 0.05 with jurisdiction-based tax rate lookup using shipping_address province. The preview's draft_display uses shop.pricing_tax_line_rate but convert does not. PATCHES.md Patch 1. |
| 18 | draft-order.spec.ts:562 | should create reservations on conversion | POST convert-to-order, GET /admin/reservations | COVERED | native/admin/edits/20_drafts.sql:688-689 shop.allocate_stock with reserve_for => placed.id | -- |
| 19 | draft-order.spec.ts:639 | should convert with custom item (no variant_id) | POST edit/items, POST edit/confirm, POST convert-to-order | COVERED | native/admin/edits/20_drafts.sql:124-127 draft_line handles custom items when product_key and variant_key are NULL; tested in draft_actions.blood:24 | -- |
| 20 | draft-order.spec.ts:676 | should convert with both variant and custom items | POST edit/items, POST edit/confirm, POST convert-to-order | COVERED | Same path as #19; mixed items supported, reservations only for variant items | -- |

## Cluster E: Draft order promotions

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 21 | draft-order.spec.ts:1133 | should recompute adjustments when adding items after promotions | POST edit/promotions, POST edit/items | MISSING | native/admin/edits/21_draft_actions.sql:332 shop.api_draft_add_promo stores codes but draft_document and draft_edit_document do not compute per-item adjustments | Wire shop.p12_item_adjustments into shop.draft_document (20_drafts.sql:301) and shop.draft_edit_document (20_drafts.sql:323) to emit adjustments array per item. PATCHES.md Patch 3. |
| 22 | draft-order.spec.ts:1270 | should apply and remove shipping method adjustments for shipping promotion | POST edit/promotions, POST edit/confirm, GET | MISSING | -- | Wire shop.p12_shipping_adjustments into draft_document to emit shipping_methods[].adjustments. PATCHES.md Patch 3. |
| 23 | draft-order.spec.ts:1385 | should apply eligible automatic item promotion without linked promo | POST edit/items, POST edit/confirm | MISSING | -- | Native only handles explicit promo_codes via shop.draft_promo_codes. Requires scanning for is_automatic=true promotions and evaluating their rules. No p12 helper exists yet for automatic promotion discovery. |
| 24 | draft-order.spec.ts:1487 | should apply eligible automatic shipping promotion without linked promo | POST edit/shipping-methods | MISSING | -- | Same as #23 but targeting shipping methods. |
| 25 | draft-order.spec.ts:1580 | should keep linked promo when re-added and edit cancelled | POST edit/promotions, DELETE edit, GET | PARTIAL | native/admin/edits/20_drafts.sql:203 shop.draft_snapshot reads committed promo_codes; cancel restores snapshot | Native stores promo_codes in change metadata which replaces committed codes on confirm. Cancel restores the snapshot correctly, but re-adding the same code during a new edit may duplicate. Verify merge semantics. |
| 26 | draft-order.spec.ts:1608 | should not return null promotions when linked promotion deleted | DELETE /admin/promotions/:id, GET | PARTIAL | native/admin/edits/21_draft_actions.sql:7 shop.draft_promotion_id returns NULL for deleted promo causing 404 | Wire shop.p12_filter_valid_promo_codes (p12_sql_policy.sql:43) into promo resolution so deleted promotions are silently dropped instead of raising 404. |
| 27 | draft-order.spec.ts:1721 | should apply promotion only to items matching product tag rule | POST edit/promotions, POST edit/confirm, GET | MISSING | -- | Native does not implement promotion rule evaluation. shop.p12_item_adjustments applies to all items without filtering by target rules. Requires promotion_rule and promotion_rule_value lookup and matching. |

## Cluster F: Draft order shipping methods

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 28 | draft-order.spec.ts:1921 | should delete a shipping method from the draft order | DELETE edit/shipping-methods/method/:id | COVERED | native/admin/edits/21_draft_actions.sql:362 shop.api_draft_drop_ship -> draft_action(... 'ship', 'drop'); tested in draft_actions.blood:93 | -- |
| 29 | draft-order.spec.ts:1956 | should update tax lines with multiple shipping methods after deletion | DELETE edit/shipping-methods/method/:id, POST edit/confirm, GET | PARTIAL | native/admin/edits/20_drafts.sql:712 flat 5% rate applied to total | Same root cause as #17. Tax is computed as flat 5% on (subtotal - discount), not distributed per shipping method by jurisdiction. |
| 30 | draft-order.spec.ts:2102 | should mark shipping method as custom amount when updated | POST edit/shipping-methods/method/:id | COVERED | native/admin/edits/20_drafts.sql:199 draft_shipping sets is_custom_amount when custom_amount provided; tested in draft_actions.blood:89 | -- |
| 31 | draft-order.spec.ts:2141 | should save metadata and description when adding shipping method | POST edit/shipping-methods | COVERED | native/admin/edits/20_drafts.sql:166-180 draft_shipping accepts description and metadata; 20_drafts.sql:388-393 draft_commit_snapshot persists them | -- |

## Cluster G: Calculated shipping

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 32 | calc-shipping.spec.ts:247 | adds calculated shipping option using provider-calculated price | POST edit/shipping-methods | COVERED | native/admin/edits/20_drafts.sql:182 draft_shipping calls shop.delivery_unit_amount for calculated options; tested in draft_actions.blood:73-76 | -- |
| 33 | calc-shipping.spec.ts:267 | uses custom amount when provided for calculated option | POST edit/shipping-methods with custom_amount | COVERED | native/admin/edits/20_drafts.sql:199 custom_amount overrides calculated price; tested in draft_actions.blood:79-82 | -- |
| 34 | calc-shipping.spec.ts:283 | adds a flat-rate shipping option | POST edit/shipping-methods | COVERED | native/admin/edits/20_drafts.sql:184 draft_shipping uses price_set amount for flat-rate; tested in draft_actions.blood:73 | -- |
| 35 | calc-shipping.spec.ts:298 | refreshes calculated shipping price when items added | POST edit/items after shipping | COVERED | native/admin/edits/21_draft_actions.sql:271-285 shop.draft_action refresh loop iterates calculated shipping methods and recomputes amount | -- |
| 36 | calc-shipping.spec.ts:318 | recalculates when custom amount reset to null | POST edit/shipping-methods/:action_id with custom_amount: null | COVERED | native/admin/edits/21_draft_actions.sql:230 draft_ship_action accepts custom_amount: null; falls through to calculated price | -- |
| 37 | calc-shipping.spec.ts:354 | refreshes already-applied calculated method in later edit | POST edit (second), POST edit/items, POST edit/confirm, GET | PARTIAL | native/admin/edits/21_draft_actions.sql:271-285 refresh loop runs in active edit; draft_snapshot (20_drafts.sql:217-224) reads committed shipping data including price_type | Mechanism should work across confirmed edits but is untested in the native suite. Add an integration test that confirms an edit with calculated shipping, begins a new edit, adds items, and verifies the refreshed amount. |
| 38 | calc-shipping.spec.ts:380 | refreshes pending shipping method amount in preview before confirm | POST edit/items in same edit | COVERED | Same mechanism as #35; refresh loop runs before response is returned in draft_action | -- |
| 39 | calc-shipping.spec.ts:399 | prices calculated method using only items in its shipping profile | POST edit/shipping-methods with mixed profiles | MISSING | native/admin/edits/20_drafts.sql:183 draft_shipping passes ALL items to delivery_unit_amount without filtering by shipping_profile | Wire shop.p12_filter_items_by_shipping_profile (p12_sql_writes.sql:47) into draft_shipping to count only profile-matching items. PATCHES.md Patch 4. |

## Summary

| Status | Count | Declarations |
|---|---:|---|
| COVERED | 22 | 1-5, 7, 9-10, 15-16, 18-20, 28, 30-36, 38 |
| PARTIAL | 8 | 8, 13-14, 17, 25-26, 29, 37 |
| MISSING | 9 | 6, 11-12, 21-24, 27, 39 |

Note: The original native audit (02-native-audit.md) classified #8, #25, #26 as MISSING (23/5/11). This ledger upgrades them to PARTIAL because the p12 lane has created SQL helper functions (p12_sql_policy.sql:10 p12_has_pending_transfer, p12_sql_policy.sql:43 p12_filter_valid_promo_codes) that implement the required logic but are not yet wired into the route handlers. Declarations #21-24, #27, #39 remain MISSING because they require either promotion engine infrastructure (automatic promotions, target rules) or edits to existing shared SQL functions. The p12 lane has created helper functions for most gaps; a serial integrator must wire them per PATCHES.md.
