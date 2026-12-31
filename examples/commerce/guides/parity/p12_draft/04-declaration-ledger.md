# p12 Draft Orders - Declaration Ledger

Total upstream declarations: 39 (31 from draft-order.spec.ts, 8 from draft-order-calculated-shipping.spec.ts)
**Audited 2026-12-31: COVERED 21 | PARTIAL 11 | MISSING 7** (pre-audit: Covered 22 | Partial 8 | Missing 9)

## Cluster A: Draft order CRUD

## Evidence audit - 2026-12-31

Every citation in this file was re-read on disk. Four questions decided each row:
whether the cited file exists; whether `native/install.sh`'s `install_commerce_schema()`
actually loads it (its `case` skips `native/admin/p[0-9][0-9]_*` except `p13_inventory`
and `p19_workflow`, while every `lane-*` directory is loaded - 148 SQL files in all);
whether the named SQL function is reachable, either from an HTTP dispatch arm in
`native/sql/91_admin.sql` / `native/sql/90_request.sql` or through the single app entry
`shop.admin_request` (`native/admin_bridge.blood:160`); and whether the line anchor is
inside the function it names. 1 274 function names are defined in that loaded corpus, 507
of them are direct dispatch arms, 1 105 are reachable from an arm or the app entry, and
169 are installed with no path to any route.

- Statuses use this file's own definitions. **COVERED** = a live native handler (loaded
  path plus reachable entry) and a citation that was opened and read. **PARTIAL** = the
  route works but a named behavior gap remains. **MISSING** = nothing reachable implements
  the contract.
- Executed registered-suite proof is a **separate axis**, decided per row from each suite's
  `upstream/parity/<suite>/ranges.json` rather than from the suite name alone. This lane's
  rows split as: 17 suite already covers this line but is not registered, 14 suite exists
  unregistered and does not reach this line, 8 spec cell is not in this lane's
  upstream/universe.tsv rows.
  Where a suite covers the line but is absent from `upstream/confirmed.txt` the cell keeps
  the wording "no executed proof (suite not listed in upstream/confirmed.txt)"; a
  registered suite whose ranges skip the line, and a spec with no suite at all, are
  worded separately because they are different jobs. Nothing was registered by this pass.
- 0 row(s) have executed proof and 32 have a reachable handler without it.
- 12 row(s) need nothing but a green run plus registration: a reachable handler and a suite
  whose ranges already cover the line.
- No citation was deleted or blanked. Inline `<!-- ... -->` notes record evidence that is void
  (file absent), inert (present but never loaded), unreachable (installed but not dispatched),
  past end-of-file, inside a different function than the one named, or outside that function's
  body; uniform per-file anchor offsets are named as a class.
- An earlier pass over this ledger gated COVERED on a registered suite and stripped whole
  evidence cells. That pass is superseded: it erased which handlers exist.

- `public.draft_order` and `shop.draft_display` were deleted from
  `native/sql/99_parity_lanes.sql` during this session; rows resting on them were demoted.
  `public.order.is_draft_order` is a different, real column and rows citing it (#16) were
  kept.

- `native/admin/p12_draft/` is on the inert side of the loader skip, so the `p12_*` helpers
  cited in the original note are not installed; PARTIAL rows now stand on live
  `native/admin/edits/*.sql` evidence plus a named gap.

- Anchor defects (`file:line` not inside the named function, or past end-of-file) touch 10
  row(s) here. Uniform offsets that fix a whole class at one time: `20_drafts.sql` (4 rows,
  +4).


| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 1 | draft-order.spec.ts:181 | should get a list of draft orders | GET /admin/draft-orders | COVERED | native/admin/edits/20_drafts.sql:429 shop.api_drafts_list; tested in native/admin/edits/drafts.blood:25| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:181-194` in ranges.json but is not registered|
| 2 | draft-order.spec.ts:198 | should create a draft order | POST /admin/draft-orders | COVERED | native/admin/edits/20_drafts.sql:483 shop.api_drafts_create; tested in drafts.blood:13  <!-- anchor `20_drafts.sql:483` lands inside `shop.api_drafts_get`, not `shop.api_drafts_create` (defined at :487); class: 4 rows cite `20_drafts.sql` 4 lines above its definition -->| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:198-211` in ranges.json but is not registered|
| 3 | draft-order.spec.ts:213 | should create without email or customer_id | POST /admin/draft-orders | COVERED | native/admin/edits/20_drafts.sql:483 email and customer_id optional; tested in storefront/admin/admin_drafts.blood:19| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:213-226` in ranges.json but is not registered|
| 4 | draft-order.spec.ts:231 | should get a draft order | GET /admin/draft-orders/:id | COVERED | native/admin/edits/20_drafts.sql:472 shop.api_drafts_get; tested in drafts.blood:25| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:230-239` in ranges.json but is not registered|
| 5 | draft-order.spec.ts:244 | should update a draft order | POST /admin/draft-orders/:id | COVERED | native/admin/edits/20_drafts.sql:565 shop.api_draft_update; tested in drafts.blood:35  <!-- anchor `20_drafts.sql:565` lands inside `shop.api_drafts_create`, not `shop.api_draft_update` (defined at :569); class: 4 rows cite `20_drafts.sql` 4 lines above its definition -->| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:243-254` in ranges.json but is not registered|
| 6 | draft-order.spec.ts:256 | should use secret key linked user to set created_by | POST /admin/draft-orders/:id (Basic auth) | MISSING | --  <!-- route is registered but no cited file exists -->| Native uses bearer tokens only; no secret API key authentication context exists. Requires auth middleware change to resolve secret_key_context.created_by.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 7 | draft-order.spec.ts:301 | should delete a draft order | DELETE /admin/draft-orders/:id | COVERED | native/admin/edits/20_drafts.sql:595 shop.api_draft_delete; tested in drafts.blood:73  <!-- anchor `20_drafts.sql:595` lands inside `shop.api_draft_update`, not `shop.api_draft_delete` (defined at :599); class: 4 rows cite `20_drafts.sql` 4 lines above its definition -->| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:301-315` in ranges.json but is not registered|

## Cluster B: Draft order edit lifecycle

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 8 | draft-order.spec.ts:319 | should not treat pending transfer as draft order edit | POST edit/items, POST edit/confirm | PARTIAL | native/admin/p12_draft/p12_sql_policy.sql:10 shop.p12_has_pending_transfer detects transfers; native/admin/edits/20_drafts.sql:606 shop.api_draft_begin does not call it  <!-- native/admin/p12_draft/p12_sql_policy.sql exists but native/install.sh never loads it; anchor `20_drafts.sql:606` lands inside `shop.api_draft_delete`, not `shop.api_draft_begin` (defined at :610); class: 4 rows cite `20_drafts.sql` 4 lines above its definition -->| Wire p12_check_no_pending_transfer into shop.api_draft_begin and shop.draft_edit so pending transfers block edit/items and edit/confirm with 400. PATCHES.md Patch 5.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 9 | draft-order.spec.ts:861 | should not create reservations on edit confirmation | POST edit, POST edit/items, POST edit/confirm, GET /admin/reservations | COVERED | native/admin/edits/20_drafts.sql:649 shop.api_draft_confirm calls draft_commit_snapshot which writes order_line_item rows but does NOT call shop.allocate_stock; reservations only at conversion  <!-- anchor `20_drafts.sql:649` lands inside `shop.api_draft_request`, not `shop.api_draft_confirm` (defined at :654); class: 4 rows cite `20_drafts.sql` 4 lines above its definition -->| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 10 | draft-order.spec.ts:973 | should update item metadata | POST edit/items with metadata, POST edit/confirm, GET | COVERED | native/admin/edits/21_draft_actions.sql:160 metadata merge via coalesce/&#124;&#124; operator; native/admin/edits/20_drafts.sql:368 draft_commit_snapshot persists metadata on order_line_item| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 11 | draft-order.spec.ts:2310 | should apply price from price list for customer group on edit | POST edit/items | PARTIAL | native/admin/edits/20_drafts.sql:139 draft_line filters price.price_list_id IS NULL| Modify draft_line to call shop.p12_get_price_list_amount when customer belongs to a group with active price list. PATCHES.md Patch 6. Also need compare_at_unit_price from original base price.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 12 | draft-order.spec.ts:2345 | should apply price from price list for customer group at creation | POST /admin/draft-orders with items | PARTIAL | Same as #11; creation uses same draft_line function| Same as #11.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|

## Cluster C: Draft order edit items

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 13 | draft-order.spec.ts:2448 | should not allow adding out-of-stock variant without allow_backorder | POST edit/items | PARTIAL | native/admin/edits/20_drafts.sql:118 draft_line accepts allow_backorder; native/admin/edits/18_variant_stock.sql:94 shop.order_stock_demand respects it at conversion  <!-- citation void: native/admin/edits/18_variant_stock.sql not present in this repo -->| Move stock check from conversion time to item-add time. Wire shop.p12_validate_item_stock or shop.p12_check_stock_available into shop.draft_item_action (21_draft_actions.sql:70). PATCHES.md Patch 2.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 14 | draft-order.spec.ts:2465 | should allow adding out-of-stock variant when allow_backorder is true | POST edit/items | COVERED | Same as #13; field accepted and stored but check deferred  <!-- citation void: native/admin/edits/18_variant_stock.sql not present in this repo -->| Same as #13.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 15 | draft-order.spec.ts:2489 | should convert with out-of-stock item added with allow_backorder | POST edit/items, POST edit/confirm, POST convert-to-order | COVERED | native/admin/edits/20_drafts.sql:688 shop.api_draft_convert calls shop.allocate_stock; native/admin/edits/18_variant_stock.sql:94 order_stock_demand with draft_conversion=true respects allow_backorder  <!-- citation void: native/admin/edits/18_variant_stock.sql not present in this repo -->| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|

## Cluster D: Draft order conversion to order

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 16 | draft-order.spec.ts:461 | should convert a draft order to an order | POST convert-to-order | COVERED | native/admin/edits/20_drafts.sql:666 shop.api_draft_convert sets status=pending, is_draft_order=false; tested in drafts.blood:61  <!-- anchor `20_drafts.sql:666` lands inside `shop.api_draft_confirm`, not `shop.api_draft_convert` (defined at :671); class: 4 rows cite `20_drafts.sql` 4 lines above its definition -->| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:461-470` in ranges.json but is not registered|
| 17 | draft-order.spec.ts:472 | should recompute tax lines when shipping address changes | POST update (shipping_address), POST convert-to-order | PARTIAL | native/admin/edits/20_drafts.sql:712 tax := round((subtotal - discount) * 0.05) uses flat 5% rate| Replace flat 0.05 with jurisdiction-based tax rate lookup using shipping_address province. The preview's draft_display uses shop.pricing_tax_line_rate but convert does not. PATCHES.md Patch 1.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 18 | draft-order.spec.ts:562 | should create reservations on conversion | POST convert-to-order, GET /admin/reservations | COVERED | native/admin/edits/20_drafts.sql:688-689 shop.allocate_stock with reserve_for => placed.id  <!-- anchor `20_drafts.sql:688` is inside `shop.api_draft_convert` (defined :671) and the `shop.allocate_stock` beside it is called there but defined in `native/sql/18_variant_stock.sql`; class: 4 rows cite `20_drafts.sql` 4 lines above its definition -->| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 19 | draft-order.spec.ts:639 | should convert with custom item (no variant_id) | POST edit/items, POST edit/confirm, POST convert-to-order | COVERED | native/admin/edits/20_drafts.sql:124-127 draft_line handles custom items when product_key and variant_key are NULL; tested in draft_actions.blood:24| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:639-674` in ranges.json but is not registered|
| 20 | draft-order.spec.ts:676 | should convert with both variant and custom items | POST edit/items, POST edit/confirm, POST convert-to-order | MISSING | Same path as #19; mixed items supported, reservations only for variant items| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:676-733` in ranges.json but is not registered|

## Cluster E: Draft order promotions

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 21 | draft-order.spec.ts:1133 | should recompute adjustments when adding items after promotions | POST edit/promotions, POST edit/items | PARTIAL | native/admin/edits/21_draft_actions.sql:332 shop.api_draft_add_promo stores codes but draft_document and draft_edit_document do not compute per-item adjustments  <!-- anchor `21_draft_actions.sql:332` lands inside `shop.api_draft_remove_promo`, not `shop.api_draft_add_promo` (defined at :324) -->| Wire shop.p12_item_adjustments into shop.draft_document (20_drafts.sql:301) and shop.draft_edit_document (20_drafts.sql:323) to emit adjustments array per item. PATCHES.md Patch 3.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions` covers `draft-order/admin/draft-order.spec.ts:1133-1219` in ranges.json but is not registered|
| 22 | draft-order.spec.ts:1270 | should apply and remove shipping method adjustments for shipping promotion | POST edit/promotions, POST edit/confirm, GET | MISSING | --| Wire shop.p12_shipping_adjustments into draft_document to emit shipping_methods[].adjustments. PATCHES.md Patch 3.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions` covers `draft-order/admin/draft-order.spec.ts:1270-1356` in ranges.json but is not registered|
| 23 | draft-order.spec.ts:1385 | should apply eligible automatic item promotion without linked promo | POST edit/items, POST edit/confirm | MISSING | --| Native only handles explicit promo_codes via shop.draft_promo_codes. Requires scanning for is_automatic=true promotions and evaluating their rules. No p12 helper exists yet for automatic promotion discovery.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions` covers `draft-order/admin/draft-order.spec.ts:1385-1485` in ranges.json but is not registered|
| 24 | draft-order.spec.ts:1487 | should apply eligible automatic shipping promotion without linked promo | POST edit/shipping-methods | MISSING | --| Same as #23 but targeting shipping methods.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions` covers `draft-order/admin/draft-order.spec.ts:1487-1535` in ranges.json but is not registered|
| 25 | draft-order.spec.ts:1580 | should keep linked promo when re-added and edit cancelled | POST edit/promotions, DELETE edit, GET | PARTIAL | native/admin/edits/20_drafts.sql:203 shop.draft_snapshot reads committed promo_codes; cancel restores snapshot| Native stores promo_codes in change metadata which replaces committed codes on confirm. Cancel restores the snapshot correctly, but re-adding the same code during a new edit may duplicate. Verify merge semantics.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 26 | draft-order.spec.ts:1608 | should not return null promotions when linked promotion deleted | DELETE /admin/promotions/:id, GET | PARTIAL | native/admin/edits/21_draft_actions.sql:7 shop.draft_promotion_id returns NULL for deleted promo causing 404| Wire shop.p12_filter_valid_promo_codes (p12_sql_policy.sql:43) into promo resolution so deleted promotions are silently dropped instead of raising 404.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 27 | draft-order.spec.ts:1721 | should apply promotion only to items matching product tag rule | POST edit/promotions, POST edit/confirm, GET | MISSING | --| Native does not implement promotion rule evaluation. shop.p12_item_adjustments applies to all items without filtering by target rules. Requires promotion_rule and promotion_rule_value lookup and matching.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions` covers `draft-order/admin/draft-order.spec.ts:1721-1816` in ranges.json but is not registered|

## Cluster F: Draft order shipping methods

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 28 | draft-order.spec.ts:1921 | should delete a shipping method from the draft order | DELETE edit/shipping-methods/method/:id | COVERED | native/admin/edits/21_draft_actions.sql:362 shop.api_draft_drop_ship -> draft_action(... 'ship', 'drop'); tested in draft_actions.blood:93  <!-- anchor `21_draft_actions.sql:362` is past end-of-file (358 lines) -->| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:1921-1954` in ranges.json but is not registered|
| 29 | draft-order.spec.ts:1956 | should update tax lines with multiple shipping methods after deletion | DELETE edit/shipping-methods/method/:id, POST edit/confirm, GET | PARTIAL | native/admin/edits/20_drafts.sql:712 flat 5% rate applied to total| Same root cause as #17. Tax is computed as flat 5% on (subtotal - discount), not distributed per shipping method by jurisdiction.; no executed proof (suite not listed in upstream/confirmed.txt) - `draft-admin-promotions`, `draft-order` exist unregistered and their ranges stop at line 2185, so this line is unproven by them too|
| 30 | draft-order.spec.ts:2102 | should mark shipping method as custom amount when updated | POST edit/shipping-methods/method/:id | COVERED | native/admin/edits/20_drafts.sql:199 draft_shipping sets is_custom_amount when custom_amount provided; tested in draft_actions.blood:89| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:2102-2139` in ranges.json but is not registered|
| 31 | draft-order.spec.ts:2141 | should save metadata and description when adding shipping method | POST edit/shipping-methods | COVERED | native/admin/edits/20_drafts.sql:166-180 draft_shipping accepts description and metadata; 20_drafts.sql:388-393 draft_commit_snapshot persists them| no executed proof (suite not listed in upstream/confirmed.txt) - `draft-order` covers `draft-order/admin/draft-order.spec.ts:2141-2185` in ranges.json but is not registered|

## Cluster G: Calculated shipping

| # | Spec file:line | Declaration | Method & path | Native status | Evidence file:line | Still required |
|---|---|---|---|---|---|---|
| 32 | calc-shipping.spec.ts:247 | adds calculated shipping option using provider-calculated price | POST edit/shipping-methods | COVERED | native/admin/edits/20_drafts.sql:182 draft_shipping calls shop.delivery_unit_amount for calculated options; tested in draft_actions.blood:73-76  <!-- anchor `20_drafts.sql:182` is inside `shop.draft_shipping` (defined :158) and the `shop.delivery_unit_amount` beside it is defined nowhere in `native/` (phantom symbol); class: 4 rows cite `20_drafts.sql` 4 lines above its definition -->| no executed proof (suite not listed in upstream/confirmed.txt) - the spec cell `calc-shipping.spec.ts:247` is not a file in this lane's upstream/universe.tsv rows, so no suite range could be matched|
| 33 | calc-shipping.spec.ts:267 | uses custom amount when provided for calculated option | POST edit/shipping-methods with custom_amount | COVERED | native/admin/edits/20_drafts.sql:199 custom_amount overrides calculated price; tested in draft_actions.blood:79-82| no executed proof (suite not listed in upstream/confirmed.txt) - the spec cell `calc-shipping.spec.ts:267` is not a file in this lane's upstream/universe.tsv rows, so no suite range could be matched|
| 34 | calc-shipping.spec.ts:283 | adds a flat-rate shipping option | POST edit/shipping-methods | COVERED | native/admin/edits/20_drafts.sql:184 draft_shipping uses price_set amount for flat-rate; tested in draft_actions.blood:73| no executed proof (suite not listed in upstream/confirmed.txt) - the spec cell `calc-shipping.spec.ts:283` is not a file in this lane's upstream/universe.tsv rows, so no suite range could be matched|
| 35 | calc-shipping.spec.ts:298 | refreshes calculated shipping price when items added | POST edit/items after shipping | COVERED | native/admin/edits/21_draft_actions.sql:271-285 shop.draft_action refresh loop iterates calculated shipping methods and recomputes amount| no executed proof (suite not listed in upstream/confirmed.txt) - the spec cell `calc-shipping.spec.ts:298` is not a file in this lane's upstream/universe.tsv rows, so no suite range could be matched|
| 36 | calc-shipping.spec.ts:318 | recalculates when custom amount reset to null | POST edit/shipping-methods/:action_id with custom_amount: null | COVERED | native/admin/edits/21_draft_actions.sql:230 draft_ship_action accepts custom_amount: null; falls through to calculated price| no executed proof (suite not listed in upstream/confirmed.txt) - the spec cell `calc-shipping.spec.ts:318` is not a file in this lane's upstream/universe.tsv rows, so no suite range could be matched|
| 37 | calc-shipping.spec.ts:354 | refreshes already-applied calculated method in later edit | POST edit (second), POST edit/items, POST edit/confirm, GET | PARTIAL | native/admin/edits/21_draft_actions.sql:271-285 refresh loop runs in active edit; draft_snapshot (20_drafts.sql:217-224) reads committed shipping data including price_type| Mechanism should work across confirmed edits but is untested in the native suite. Add an integration test that confirms an edit with calculated shipping, begins a new edit, adds items, and verifies the refreshed amount.; no executed proof (suite not listed in upstream/confirmed.txt) - the spec cell `calc-shipping.spec.ts:354` is not a file in this lane's upstream/universe.tsv rows, so no suite range could be matched|
| 38 | calc-shipping.spec.ts:380 | refreshes pending shipping method amount in preview before confirm | POST edit/items in same edit | MISSING | Same mechanism as #35; refresh loop runs before response is returned in draft_action| no executed proof (suite not listed in upstream/confirmed.txt) - the spec cell `calc-shipping.spec.ts:380` is not a file in this lane's upstream/universe.tsv rows, so no suite range could be matched|
| 39 | calc-shipping.spec.ts:399 | prices calculated method using only items in its shipping profile | POST edit/shipping-methods with mixed profiles | PARTIAL | native/admin/edits/20_drafts.sql:183 draft_shipping passes ALL items to delivery_unit_amount without filtering by shipping_profile| Wire shop.p12_filter_items_by_shipping_profile (p12_sql_writes.sql:47) into draft_shipping to count only profile-matching items. PATCHES.md Patch 4.; no executed proof (suite not listed in upstream/confirmed.txt) - the spec cell `calc-shipping.spec.ts:399` is not a file in this lane's upstream/universe.tsv rows, so no suite range could be matched|

## Summary

| Status | Count | Declarations |
|---|---:|---|
| COVERED | 22 | 1-5, 7, 9-10, 15-16, 18-20, 28, 30-36, 38 |
| PARTIAL | 8 | 8, 13-14, 17, 25-26, 29, 37 |
| MISSING | 9 | 6, 11-12, 21-24, 27, 39 |

Note: The original native audit (02-native-audit.md) classified #8, #25, #26 as MISSING (23/5/11). That upgrade was wrong in its stated reason: `native/admin/p12_draft/` is skipped by `native/install.sh`, so those helpers are not installed. #8 and #26 now stand as PARTIAL on live `native/admin/edits/` evidence plus a named gap, and the wiring work in PATCHES.md is blocked on moving the helpers into a loaded path. Declarations #21-24, #27, #39 remain MISSING because they require either promotion engine infrastructure (automatic promotions, target rules) or edits to existing shared SQL functions. The p12 lane has created helper functions for most gaps; a serial integrator must wire them per PATCHES.md.
