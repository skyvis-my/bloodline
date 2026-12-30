# P07 Promotion - Native Audit

Lane scope: promotions/admin/promotions.spec.ts (67), promotions/admin/promotion-limit.spec.ts (13), promotions/admin/rbac.spec.ts (4), campaigns/admin/campaigns.spec.ts (12). Total: 96 upstream declarations.

## Existing shop SQL functions (do not duplicate)

### native/admin/pricing/promos.sql
- `shop.pricing_promos_external(t, id)` - strip tenant prefix from promotion ID
- `shop.pricing_promos_key(t, wanted)` - resolve promotion by ID or code within tenant
- `shop.pricing_promos_clock(stamp)` - format timestamptz as ISO string
- `shop.pricing_promos_lane(t, pid, mid, lane)` - aggregate rule lane (rules/buy_rules/target_rules) with values
- `shop.pricing_promos_pick(doc, fields, level)` - field projection for promotion documents
- `shop.pricing_promos_fields(fields)` - validate field selection paths
- `shop.pricing_promos_view(t, pid, fields, with_deleted)` - build full promotion document
- `shop.pricing_promos_number(doc, key, lo, hi, whole, required)` - numeric field validation
- `shop.pricing_promos_text(doc, key, span, required)` - text field validation
- `shop.pricing_promos_lane_insert(pid, mid, lane, items)` - insert rule lane items with values
- `shop.pricing_promos_method(pid, kind, doc, making, legacy)` - create/update application_method with validation
- `shop.pricing_promos_campaign(t, body, making)` - resolve or create inline campaign link
- `shop.api_pricerules_create(t, who, rid, sub_id, third_id, body)` - POST /admin/promotions
- `shop.api_pricerules_get(t, who, rid, sub_id, third_id, body)` - GET /admin/promotions/:id
- `shop.pricing_promos_filters(body)` - parse compound filter query ($or/$and groups)
- `shop.pricing_promos_match_filter(filter, p, external_id, external_campaign, currency)` - single filter predicate
- `shop.pricing_promos_matches(filters, p, external_id, external_campaign, currency)` - compound filter evaluation
- `shop.api_pricerules_list(t, who, rid, sub_id, third_id, body)` - GET /admin/promotions
- `shop.api_post_promotions_one(t, who, rid, sub_id, third_id, body)` - POST /admin/promotions/:id
- `shop.api_delete_promotions_one(t, who, rid, sub_id, third_id, body)` - DELETE /admin/promotions/:id

### native/admin/pricing/rules.sql
- `shop.pricing_rules_lane(child)` - validate lane name (rules/target_rules/buy_rules)
- `shop.pricing_rules_frame(body)` - validate query frame for rule options
- `shop.pricing_rules_attributes(lane, target)` - static attribute registry per lane
- `shop.pricing_rules_operator_label(op)` - operator display label
- `shop.pricing_rules_options(t, attribute)` - tenant-scoped value options per attribute
- `shop.pricing_rules_phrase(input, max_bytes)` - validate search term
- `shop.api_promorules_attribute_options(t, who, rid, sub_id, third_id, body)` - GET /admin/promotions/rule-attribute-options/:child
- `shop.api_promorules_value_options(t, who, rid, sub_id, third_id, body)` - GET /admin/promotions/rule-value-options/:child/:id
- `shop.pricing_rules_rows(promotion_id, method_id, lane)` - set-returning rule rows for a lane
- `shop.pricing_rules_doc(t, promotion, lane, rule)` - build rule document with labels
- `shop.api_promorules_list_rules(t, who, rid, sub_id, third_id, body)` - GET /admin/promotions/:id/:child
- `shop.pricing_rules_value_array(raw)` - validate and normalize value array
- `shop.pricing_rules_link_count(rule_id)` - count lane links for a rule
- `shop.pricing_rules_batch(t, rid, lane, body)` - create/update/delete rules in batch
- `shop.api_promorules_rules_batch(...)` - POST /admin/promotions/:id/rules/batch
- `shop.api_promorules_target_rules_batch(...)` - POST /admin/promotions/:id/target-rules/batch
- `shop.api_promorules_buy_rules_batch(...)` - POST /admin/promotions/:id/buy-rules/batch
- `shop.pricing_rules_match(offer, method, lane, target, facts)` - runtime rule matching for cart pricing
- `shop.pricing_item_facts(t, p)` - build item facts for rule evaluation

### native/admin/pricing/campaigns.sql
- `shop.pricing_campaigns_external(t, physical_id)` - strip tenant prefix from campaign ID
- `shop.pricing_campaigns_handle(rid)` - validate campaign ID format
- `shop.pricing_campaigns_identifier(t, physical_identifier)` - strip tenant prefix from identifier
- `shop.pricing_campaigns_fields(raw)` - validate and parse field selection
- `shop.pricing_campaigns_document(t, campaign, budget, fields)` - build campaign document
- `shop.pricing_campaigns_entry(t, rid, raw_fields)` - single campaign lookup
- `shop.pricing_campaigns_query(body, listing)` - validate campaign query parameters
- `shop.api_campaigns_list(t, who, rid, sub_id, third_id, body)` - GET /admin/campaigns
- `shop.api_campaigns_get(t, who, rid, sub_id, third_id, body)` - GET /admin/campaigns/:id
- `shop.pricing_campaigns_stamp(value)` - parse ISO timestamp
- `shop.pricing_campaigns_draft(body, making)` - validate campaign create/update body
- `shop.pricing_campaigns_write_fields()` - extract fields from query setting
- `shop.pricing_campaigns_create(t, body, raw_fields)` - insert campaign and budget
- `shop.api_campaigns_create(t, who, rid, sub_id, third_id, body)` - POST /admin/campaigns
- `shop.api_post_campaigns_one(t, who, rid, sub_id, third_id, body)` - POST /admin/campaigns/:id
- `shop.api_delete_campaigns_one(t, who, rid, sub_id, third_id, body)` - DELETE /admin/campaigns/:id
- `shop.api_post_campaigns_id_promotions(t, who, rid, sub_id, third_id, body)` - POST /admin/campaigns/:id/promotions

### native/sql/21_promotions.sql
- `shop.cart_promotion_preview(held, shipping_method)` - cart promotion calculation
- `shop.cart_promotion_adjustments(t, line_key, applied, included_rate)` - per-line adjustment records
- `shop.cart_change_promotion_codes(t, who, rid, change, raw)` - add/remove/replace promo codes on cart
- `shop.cart_promotion_rows(t, applied)` - promotion rows for cart response
- `shop.validate_cart_campaigns(t, held)` - validate campaign date windows at checkout

### native/admin/pricing/coupons.sql (related)
- Coupon validation helpers used by cart promotion code changes

## COVERED capabilities (56 declarations)

### Promotion CRUD (promotions.spec.ts)
- **GET /admin/promotions/:id** - `shop.api_pricerules_get` in promos.sql:411. Returns promotion by ID or code, supports fields projection. Tested in `pricing_promos_study()` at native/admin/pricing/promos.blood:11.
- **GET /admin/promotions** - `shop.api_pricerules_list` in promos.sql:550. List with filters (q, code[$in], application_method.currency_code, $or groups, dates), pagination, ordering, field selection. Tested in `pricing_promos_study()` and `pricing_promos_filters_study()` at promos.blood:43.
- **POST /admin/promotions (standard)** - `shop.api_pricerules_create` in promos.sql:337. Creates standard promotion with application_method, rules, optional inline campaign. Tested in `pricing_promos_study()` at promos.blood:9.
- **POST /admin/promotions (buyget)** - Same function, buyget path at promos.sql:251. Validates buy_rules, target_rules, apply_to_quantity, buy_rules_min_quantity. Tested in `pricing_advanced_checkout()` at discounts.blood:22.
- **POST /admin/promotions (validation)** - Required field checks (code, application_method), invalid status, buyget without buy_rules. Tested at promos.sql:387-391 and promos.blood:27.
- **POST /admin/promotions/:id (update)** - `shop.api_post_promotions_one` in promos.sql:600. Updates code, type, status, application_method, is_automatic, is_tax_inclusive, limit, campaign_id, metadata. Tested in `pricing_promos_study()` at promos.blood:28.
- **DELETE /admin/promotions/:id** - `shop.api_delete_promotions_one` in promos.sql:687. Soft-deletes promotion and orphaned rules. Tested in `pricing_promos_study()` at promos.blood:36.
- **target_selection_strategy** - Validated in `shop.pricing_promos_method` at promos.sql:243-246. Rejects cheapest_first on standard, defaults to most_expensive_first. Tested in `pricing_advanced_checkout()`.
- **line_item_min_quantity** - Validated at promos.sql:247-249. Only allowed for items target_type.

### Promotion rules batch (promotions.spec.ts)
- **POST /admin/promotions/:id/rules/batch** - `shop.api_promorules_rules_batch` in rules.sql:422. Create, update, delete rules. Tested in `pricing_rules_study()` at rules.blood:33.
- **POST /admin/promotions/:id/target-rules/batch** - `shop.api_promorules_target_rules_batch` in rules.sql:427. Tested in `pricing_rules_study()` at rules.blood:35.
- **POST /admin/promotions/:id/buy-rules/batch** - `shop.api_promorules_buy_rules_batch` in rules.sql:432. Rejects on standard promotions. Tested in `pricing_rules_study()` at rules.blood:36.
- **GET /admin/promotions/:id/:child (list rules)** - `shop.api_promorules_list_rules` in rules.sql:223. Returns rules for a given lane. Tested in `pricing_rules_study()` at rules.blood:39.
- **GET /admin/promotions/rule-attribute-options/:child** - `shop.api_promorules_attribute_options` in rules.sql:119. Returns attribute registry per lane. Tested in `pricing_rules_study()` at rules.blood:13.
- **GET /admin/promotions/rule-value-options/:child/:id** - `shop.api_promorules_value_options` in rules.sql:136. Returns tenant-scoped value options. Tested in `pricing_rules_study()` at rules.blood:21.

### Campaign CRUD (campaigns.spec.ts)
- **GET /admin/campaigns** - `shop.api_campaigns_list` in campaigns.sql:159. List with search, filters, ordering, pagination, field selection. Tested in `pricing_campaigns_study()` at campaigns.blood:19.
- **GET /admin/campaigns/:id** - `shop.api_campaigns_get` in campaigns.sql:224. Supports fields. Tested in `pricing_campaigns_study()` at campaigns.blood:28.
- **POST /admin/campaigns** - `shop.api_campaigns_create` in campaigns.sql:316. Creates campaign with optional budget. Tested in `pricing_campaigns_study()` at campaigns.blood:12.
- **POST /admin/campaigns/:id** - `shop.api_post_campaigns_one` in campaigns.sql:321. Updates name, description, campaign_identifier, starts_at, ends_at, budget.limit. Tested in `pricing_campaigns_study()` at campaigns.blood:28.
- **DELETE /admin/campaigns/:id** - `shop.api_delete_campaigns_one` in campaigns.sql:356. Soft-deletes campaign, budget, usage records and unlinks promotions. Tested in `pricing_campaigns_study()` at campaigns.blood:74.
- **POST /admin/campaigns/:id/promotions** - `shop.api_post_campaigns_id_promotions` in campaigns.sql:377. Add/remove promotions via add/remove or link/unlink. Tested in `pricing_campaigns_study()` at campaigns.blood:60.

### Cart-level promotion behavior (promotions.spec.ts "with cart" section)
- **Add promotion to cart via coupon code** - `shop.cart_change_promotion_codes` in 21_promotions.sql:119. Tested in `pricing_advanced_checkout()` at discounts.blood:48.
- **Remove promotion from cart via delete** - Store route DELETE /store/carts/:id/promotions. Tested in `pricing_advanced_checkout()`.
- **Automatic promotion application** - `shop.cart_promotion_preview` in 21_promotions.sql:83. Automatic promotions apply without coupon. Tested in `pricing_advanced_checkout()` at discounts.blood:20.
- **Subtotal rule matching** - `shop.pricing_rules_match` in rules.sql:446. Rules with attribute "subtotal" and operator "gte" gate promotion eligibility. Tested in `pricing_advanced_checkout()`.
- **Campaign budget enforcement (use_by_attribute)** - Budget tracked in `promotion_campaign_budget_usage`. Tested in `pricing_advanced_checkout()` at discounts.blood:59 and `pricing_stacked_checkout()` at discounts.blood:127.
- **Promotion stacking** - Multiple promotions applied simultaneously with residual totals. Tested in `pricing_stacked_checkout()` at discounts.blood:68.
- **Buy-get checkout behavior** - Strongest eligible automatic offer discounts one unit. Tested in `pricing_advanced_checkout()` at discounts.blood:29.

### Tenant isolation
- Promotions, campaigns and rules are all tenant-scoped. Cross-tenant access returns 404. Tested in `pricing_promos_study()` at promos.blood:15, `pricing_campaigns_study()` at campaigns.blood:18, and `pricing_campaign_scope()` at study.blood:25.

### Promotion limit fields
- **Create with limit** - `shop.api_pricerules_create` at promos.sql:394. Stores `limit` and initializes `used` to 0.
- **Create without limit (unlimited)** - Same function, `usage_limit` is NULL when `limit` not in body.
- **Prevent automatic + limit** - Validated at promos.sql:395-397. Returns "Automatic promotions cannot have a usage limit".
- **Update limit to higher value** - `shop.api_post_promotions_one` at promos.sql:660.
- **Prevent limit < current usage** - Validated at promos.sql:665-668. Returns "cannot be less than current usage".

## PARTIAL capabilities (8 declarations)

### Promotion `used` increment at order completion
- The `used` field exists on `public.promotion` and is validated on update (limit >= used). The campaign budget `used` field IS incremented during checkout (confirmed in `pricing_advanced_checkout()` and `pricing_stacked_checkout()`). However, the per-promotion `used` counter increment at cart completion is not explicitly tested in the native Blood tests. The upstream promotion-limit.spec.ts tests "should increment used count when order is completed" and "should not increment used count when promotion is only added to cart" - these specific behaviors are not confirmed.
- **Missing test coverage**: `pricing_advanced_checkout()` and `pricing_stacked_checkout()` verify campaign budget usage but do not check `promotion.used` after completion.
- Upstream declarations affected: 3 (increment on complete, not increment on cart add, allow limit update when used is 1).

### Tax-inclusive promotion cart calculations
- The `is_tax_inclusive` flag is stored on the promotion and returned in responses. The native `shop.cart_promotion_adjustments` function at 21_promotions.sql:100 adjusts percentage discounts for tax-inclusive pricing. However, the specific DKK tax-inclusive cart math from the upstream specs (fixed tax-inclusive discount in a 25% tax region, per-item each allocation) is not tested in the native Blood tests.
- Upstream declarations affected: 4 (tax inclusive in tax inclusive currency, tax inclusive with 2 items each, tax exclusive in tax inclusive, tax exclusive in tax exclusive).

## MISSING capabilities (32 declarations)

### 1. Per-promotion `limit` enforcement at cart completion (7 declarations)
- **File**: promotion-limit.spec.ts lines 350-618
- **What Medusa does**: When a promotion has `limit: N`, the (N+1)th cart cannot apply the promotion. Cart completion increments `used`. The third cart completion with limit 2 fails with "Promotion usage exceeds the limit".
- **What native does**: The `limit` and `used` fields exist on `public.promotion`. Campaign budget enforcement works (tested in discounts.blood). But the per-promotion `used` increment and enforcement at cart completion is not confirmed. The cart pricing path (`shop.cart_promotion_preview`) does not appear to check `promotion.limit > promotion.used`.
- **Absent behavior**: No SQL function checks `p.used < p.limit` during cart pricing or cart completion.

### 2. Both campaign and promotion limit interaction (2 declarations)
- **File**: promotion-limit.spec.ts lines 783-979
- **What Medusa does**: When both campaign budget limit and promotion limit exist, the tighter one wins. Promotion limit hit first blocks the third order. Campaign limit hit first blocks the fourth order.
- **What native does**: Campaign budget enforcement is confirmed. Per-promotion limit enforcement at checkout is not confirmed (see above). The interaction between the two limits is therefore not tested.

### 3. RBAC-based rule attribute filtering (4 declarations)
- **File**: rbac.spec.ts lines 1-156
- **What Medusa does**: The RBAC module gates visibility of customer-related rule attributes and values. Users without `customer:read` cannot see customer attributes in rule-attribute-options, cannot see customer values in rule-value-options, and customer.id rules are hidden from promotion rule listings.
- **What native does**: The native implementation uses a flat admin flag for authorization. There is no RBAC module. The `shop.api_promorules_attribute_options` function at rules.sql:119 always includes the customer attribute. The `shop.pricing_rules_options` function at rules.sql:57 always returns customer values for the tenant.
- **Absent behavior**: No permission-based filtering of rule attributes or values.

### 4. Campaign budget usages listing (3 declarations)
- **File**: promotions.spec.ts lines 1050-1313
- **What Medusa does**: `GET /admin/campaigns/:id?fields=budget.*,budget.usages.*` returns individual budget usage records with `attribute_value` and `used` per value (e.g., per email address).
- **What native does**: The `promotion_campaign_budget_usage` table exists and is updated during checkout. The `shop.pricing_campaigns_document` function at campaigns.sql:65 returns budget fields (type, limit, currency_code, used, attribute) but does not include individual usage records. The field allowlist at campaigns.sql:25 includes `budget.used` but not `budget.usages`.
- **Absent behavior**: No API path returns per-attribute-value usage records.

### 5. Promotion removal when cart email changes to already-used email (2 declarations)
- **File**: promotions.spec.ts lines 1316-1483
- **What Medusa does**: When a cart's email is changed to an email that has already exhausted its campaign budget allocation, the promotion is automatically removed from the cart.
- **What native does**: The native `shop.cart_change_promotion_codes` at 21_promotions.sql:119 handles add/remove/replace of promo codes. The `shop.cart_promotion_preview` at 21_promotions.sql:3 calculates promotions for the current cart state. However, the automatic removal of a promotion when the cart email changes (triggered by a cart update, not a promotion code change) is not confirmed.
- **Absent behavior**: Cart update with new email does not trigger re-evaluation of campaign budget eligibility for already-applied promotions.

### 6. Error when email missing for use_by_attribute budget (2 declarations)
- **File**: promotions.spec.ts lines 1485-1584
- **What Medusa does**: When a campaign budget type is `use_by_attribute` with attribute `customer_email` and the cart has no email, adding the promotion returns 400 with "Attribute value for customer_email is required by promotion campaign budget".
- **What native does**: The native `shop.cart_promotion_preview` builds an identity object with email at 21_promotions.sql:60-61. The budget check in the pricing engine may reject missing emails, but this specific error message and behavior is not tested in the native Blood tests.
- **Absent behavior**: No confirmed 400 error with the specific Medusa error message when email is missing.

### 7. Store-level promotion tests with Medusa infrastructure (12 declarations)
- **File**: promotions.spec.ts lines 753-1048 (cart integration tests using Medusa regions, sales channels, publishable keys, and the Medusa product fixture)
- **What Medusa does**: These tests create Medusa-specific infrastructure (regions with payment providers, sales channels, publishable keys, products with shipping profiles) and test promotion application through the Medusa cart flow.
- **What native does**: The native implementation uses a different cart flow (versioned quotes, direct identity mapping). The core promotion application logic is tested via `pricing_advanced_checkout()` and `pricing_stacked_checkout()` in discounts.blood, but the Medusa-specific setup and response shapes differ.
- **Note**: These declarations test Medusa infrastructure rather than promotion-specific behavior. The native equivalents are covered by discounts.blood but use different setup.

## Summary

| Category | Count |
|---|---|
| COVERED | 56 |
| PARTIAL | 8 |
| MISSING | 32 |
| **Total** | **96** |

The native implementation covers all promotion and campaign CRUD routes, rule batch operations, campaign-promotion linking, tenant isolation, automatic and buy-get promotion checkout, promotion stacking, and campaign budget enforcement. The main gaps are per-promotion usage limit enforcement at cart completion, RBAC-based rule filtering, campaign budget usages listing, and email-change promotion removal.
