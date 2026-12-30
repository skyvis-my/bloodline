# p07 Promotion -- Upstream Contracts (Medusa 2.25.6)

Source specs under `/tmp/medusa-ref/integration-tests/http/__tests__/`:
- `promotions/admin/promotions.spec.ts` (69 declarations, 2 skipped, 3 workflow-internal)
- `promotions/admin/promotion-limit.spec.ts` (13 declarations)
- `promotions/admin/rbac.spec.ts` (4 declarations)
- `campaigns/admin/campaigns.spec.ts` (12 declarations)

Total: 98 declarations (93 HTTP-relevant, 2 skipped, 3 internal workflow).

---

## Cluster 1: Promotion CRUD (Admin)

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 1 | promotions.spec.ts:121 | throw error if id does not exist | GET /admin/promotions/does-not-exist | -- | 404 | `{ message: "Promotion with id or code: does-not-exist was not found" }` |
| 2 | promotions.spec.ts:132 | get promotion by id or code | GET /admin/promotions/:id | -- | 200 | `{ promotion: { id } }` -- accepts both ID and code |
| 3 | promotions.spec.ts:158 | get promotion with filtered fields | GET /admin/promotions/:id?fields=id,code | -- | 200 | `{ promotion: { id, code } }` |
| 4 | promotions.spec.ts:173 | get all promotions and count | GET /admin/promotions | -- | 200 | `{ count: number, promotions: [{ id }] }` |
| 5 | promotions.spec.ts:185 | search promotions | GET /admin/promotions?q=fir | -- | 200 | `{ promotions: [{ code: "first" }] }` |
| 6 | promotions.spec.ts:215 | get all promotions filtered | GET /admin/promotions?fields=code,created_at,application_method.id | -- | 200 | `{ count, promotions: [{ id, code, created_at, application_method: { id } }] }` |
| 7 | promotions.spec.ts:237 | error if required params missing | POST /admin/promotions | `{ type: "standard" }` | 400 | `{ message: "Invalid request: Field 'code' is required; Field 'application_method' is required" }` |
| 8 | promotions.spec.ts:252 | error on incorrect status | POST /admin/promotions | `{ ..., status: "does-not-exist" }` | 400 | `{ type: "invalid_data", message: "...Expected: 'draft, active, inactive' for field 'status'..." }` |
| 9 | promotions.spec.ts:269 | create standard promotion | POST /admin/promotions | `{ code, type, status, is_automatic, campaign: { name, campaign_identifier, budget: { type, limit } }, application_method: { target_type, type, allocation, currency_code, value, max_quantity, target_rules }, rules }` | 200 | `{ promotion: { id, code, type, is_automatic, campaign: { name, campaign_identifier, budget: { currency_code, type, limit } }, application_method: { value, max_quantity, type, target_type, allocation, target_rules: [{ operator, attribute, values: [{ value }] }] }, rules: [{ operator, attribute, values }] } }` |
| 10 | promotions.spec.ts:323 | create/update with line_item_min_quantity | POST /admin/promotions + POST /admin/promotions/:id | `{ application_method: { type: "percentage", value, line_item_min_quantity: 3 } }` then `{ application_method: { line_item_min_quantity: null } }` | 200 | `{ promotion: { application_method: { line_item_min_quantity } } }` |
| 11 | promotions.spec.ts:355 | error line_item_min_quantity for non-items | POST /admin/promotions | `{ application_method: { target_type: "order", line_item_min_quantity: 3 } }` | 400 | message contains "application_method.line_item_min_quantity is only allowed when application_method.target_type is 'items'" |
| 12 | promotions.spec.ts:379 | error line_item_min_quantity 0 or 1.5 | POST /admin/promotions (it.each [0, 1.5]) | `{ application_method: { line_item_min_quantity } }` | 400 | message contains "line_item_min_quantity" |
| 13 | promotions.spec.ts:401 | error buyget missing buy_rules | POST /admin/promotions | `{ type: "buyget", application_method: { target_rules } }` (no buy_rules) | 400 | `"Buyget promotions require at least one buy rule and quantities to be defined"` |
| 14 | promotions.spec.ts:443 | error buyget missing target_rules | POST /admin/promotions | `{ type: "buyget", application_method: { buy_rules } }` (no target_rules) | 400 | (assertion commented out in source) |
| 15 | promotions.spec.ts:485 | create buyget promotion | POST /admin/promotions | `{ code, type: "buyget", status, is_automatic, campaign, application_method: { target_type, type, allocation, value, max_quantity, apply_to_quantity, buy_rules_min_quantity, currency_code, target_rules, buy_rules }, rules }` | 200 | `{ promotion: { id, code, type: "buyget", is_automatic, campaign, application_method: { value, max_quantity, type, target_type, allocation, apply_to_quantity, buy_rules_min_quantity, target_rules, buy_rules }, rules } }` |
| 35 | promotions.spec.ts:3316 | delete promotion | DELETE /admin/promotions/:id | -- | 200 | Subsequent GET returns 404 |
| 36 | promotions.spec.ts:3336 | error update nonexistent | POST /admin/promotions/does-not-exist | `{ type: "standard" }` | 404 | `"Promotion id not found: does-not-exist"` |
| 37 | promotions.spec.ts:3351 | update promotion | POST /admin/promotions/:id | `{ code: "TEST_TWO", application_method: { value: 200 }, is_tax_inclusive: true }` | 200 | `{ promotion: { id, code, application_method: { value }, is_tax_inclusive } }` |
| 38 | promotions.spec.ts:3375 | update buyget promotion | POST /admin/promotions/:id | `{ code, application_method: { value, buy_rules_min_quantity } }` | 200 | `{ promotion: { id, code, application_method: { value, buy_rules_min_quantity } } }` |
| 39 | promotions.spec.ts:3401 | update buyget with type in payload | POST /admin/promotions/:id | `{ type: "buyget", status: "inactive" }` | 200 | `{ promotion: { id, type: "buyget", status: "inactive" } }` |

## Cluster 2: Promotion Rule Batch Operations

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 40 | promotions.spec.ts:3449 | error rules/batch missing params | POST /admin/promotions/:id/rules/batch | `{ create: [{ operator, values }] }` (missing attribute) | 400 | validation error |
| 41 | promotions.spec.ts:3473 | error rules/batch bad promo id | POST /admin/promotions/does-not-exist/rules/batch | `{ create: [...] }` | 404 | `{ type: "not_found", message: "Promotion with id: does-not-exist was not found" }` |
| 42 | promotions.spec.ts:3497 | add rules to promotion | POST /admin/promotions/:id/rules/batch | `{ create: [{ operator, attribute, values }] }` | 200 | Verified via GET: rules array contains old + new rule |
| 43 | promotions.spec.ts:3542 | error target-rules/batch missing params | POST /admin/promotions/:id/target-rules/batch | `{ create: [...] }` | 400 | validation error |
| 44 | promotions.spec.ts:3566 | error target-rules/batch bad id | POST /admin/promotions/does-not-exist/target-rules/batch | `{ create: [...] }` | 404 | `{ type: "not_found", ... }` |
| 45 | promotions.spec.ts:3590 | add target rules | POST /admin/promotions/:id/target-rules/batch | `{ create: [{ operator, attribute, values }] }` | 200 | Verified via GET: application_method.target_rules contains old + new |
| 46 | promotions.spec.ts:3637 | error buy-rules/batch missing params | POST /admin/promotions/:id/buy-rules/batch | `{ create: [...] }` | 400 | validation error |
| 47 | promotions.spec.ts:3661 | error buy-rules/batch bad id | POST /admin/promotions/does-not-exist/buy-rules/batch | `{ create: [...] }` | 404 | `{ type: "not_found", ... }` |
| 48 | promotions.spec.ts:3685 | error buy rules on standard | POST /admin/promotions/:id/buy-rules/batch | `{ create: [...] }` on standard promo | 400 | `{ type: "invalid_data", message: "Can't add buy rules to a standard promotion" }` |
| 49 | promotions.spec.ts:3709 | add buy rules to buyget | POST /admin/promotions/:id/buy-rules/batch | `{ create: [{ operator, attribute, values }] }` | 200 | Verified via GET: application_method.buy_rules contains old + new |
| 50 | promotions.spec.ts:3780 | error delete rules bad id | POST /admin/promotions/does-not-exist/rules/batch | `{ delete: ["test-rule-id"] }` | 404 | `{ type: "not_found", ... }` |
| 51 | promotions.spec.ts:3796 | remove rules | POST /admin/promotions/:id/rules/batch | `{ delete: [ruleId] }` | 200 | `{ deleted: { ids: [ruleId], object: "promotion-rule", deleted: true } }` |
| 52 | promotions.spec.ts:3820 | error delete target-rules bad id | POST /admin/promotions/does-not-exist/target-rules/batch | `{ delete: [...] }` | 404 | `{ type: "not_found", ... }` |
| 53 | promotions.spec.ts:3837 | remove target rules | POST /admin/promotions/:id/target-rules/batch | `{ delete: [ruleId] }` | 200 | `{ deleted: { ids, object: "promotion-rule", deleted: true } }` |
| 54 | promotions.spec.ts:3863 | error delete buy-rules bad id | POST /admin/promotions/does-not-exist/buy-rules/batch | `{ delete: [...] }` | 404 | `{ type: "not_found", ... }` |
| 55 | promotions.spec.ts:3880 | remove buy rules | POST /admin/promotions/:id/buy-rules/batch | `{ delete: [ruleId] }` | 200 | `{ deleted: { ids, object: "promotion-rule", deleted: true } }` |
| 56 | promotions.spec.ts:3931 | error update rules bad promo id | POST /admin/promotions/does-not-exist/rules/batch | `{ update: [{ id, attribute, operator, values }] }` | 404 | `{ type: "not_found", ... }` |
| 57 | promotions.spec.ts:3956 | error update rules bad rule id | POST /admin/promotions/:id/rules/batch | `{ update: [{ id: "does-not-exist", ... }] }` | 400 | `{ type: "invalid_data", message: "Promotion rules with id - does-not-exist not found" }` |
| 58 | promotions.spec.ts:3981 | update rules | POST /admin/promotions/:id/rules/batch | `{ update: [{ id, operator, attribute, values }] }` | 200 | Verified via GET: rule updated with new attribute/values |

## Cluster 3: Rule Attribute and Value Options

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 59 | promotions.spec.ts:4022 | error invalid ruleType | GET /admin/promotions/rule-attribute-options/does-not-exist | -- | 400 | `{ type: "invalid_data", message: "Invalid param rule_type (does-not-exist)" }` |
| 60 | promotions.spec.ts:4037 | rule attributes for rules type | GET /admin/promotions/rule-attribute-options/rules | -- | 200 | `{ attributes: [{ id, value, label, field_type, required, disguised?, hydrate? }] }` includes currency_code, customer_group, customer, region, country, sales_channel |
| 61 | promotions.spec.ts:4094 | target rule attributes default | GET /admin/promotions/rule-attribute-options/target-rules | -- | 200 | `{ attributes: [...] }` includes product, product_category, product_collection, product_type, product_tag |
| 62 | promotions.spec.ts:4147 | target rule attrs for shipping_methods | GET /admin/promotions/rule-attribute-options/target-rules?application_method_target_type=shipping_methods | -- | 200 | `{ attributes: [...] }` includes shipping_option_type |
| 63 | promotions.spec.ts:4171 | error invalid ruleType value options | GET /admin/promotions/rule-value-options/does-not-exist/region | -- | 400 | `{ type: "invalid_data", message: "Invalid param rule_type (does-not-exist)" }` |
| 64 | promotions.spec.ts:4186 | error invalid ruleAttributeId | GET /admin/promotions/rule-value-options/rules/does-not-exist | -- | 400 | `{ type: "invalid_data", message: "Invalid rule attribute - does-not-exist" }` |
| 65 | promotions.spec.ts:4201 | error invalid attr with value filter | GET /admin/promotions/rule-value-options/rules/does-not-exist?value=test | -- | 400 | same as above (400 not 500) |
| 66 | promotions.spec.ts:4216 | return all values by rule types | GET /admin/promotions/rule-value-options/{ruleType}/{attrId} | -- | 200 | `{ values: [{ label, value }] }` -- covers region, currency_code, customer_group, customer (with search q=), sales_channel, country, product, product_category, product_collection, product_type, product_tag, shipping_option_type |

## Cluster 4: Buy-Get Target Selection Strategy

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 16 | promotions.spec.ts:607 | create buyget cheapest_first | POST /admin/promotions | `{ ..., application_method: { target_selection_strategy: "cheapest_first" } }` | 200 | `{ promotion: { code, type: "buyget", application_method: { target_selection_strategy: "cheapest_first" } } }` |
| 17 | promotions.spec.ts:634 | default most_expensive_first | POST /admin/promotions | buyget without strategy | 200 | `application_method.target_selection_strategy == "most_expensive_first"` |
| 18 | promotions.spec.ts:653 | error cheapest_first on standard | POST /admin/promotions | `{ type: "standard", ..., target_selection_strategy: "cheapest_first" }` | 400 | `"application_method.target_selection_strategy 'cheapest_first' is only allowed for Promotion type of buyget"` |
| 19 | promotions.spec.ts:682 | error unknown strategy value | POST /admin/promotions | `{ ..., target_selection_strategy: "random_first" }` | 400 | validation error |
| 20 | promotions.spec.ts:702 | update target_selection_strategy | POST /admin/promotions/:id | `{ application_method: { target_selection_strategy: "cheapest_first" } }` | 200 | `application_method.target_selection_strategy == "cheapest_first"` |
| 21 | promotions.spec.ts:733 | error update standard to cheapest | POST /admin/promotions/:id | `{ application_method: { target_selection_strategy: "cheapest_first" } }` | 400 | same message as #18 |

## Cluster 5: Promotion-Cart Integration (Store)

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 22 | promotions.spec.ts:754 | add promo to cart only when gte rule matches | POST /admin/promotions + POST /store/carts/:id | `{ rules: [{ attribute: "subtotal", operator: "gte", values: "2000" }] }` then cart update | 200 | Cart items: adjustments empty when subtotal < 2000; adjustments + promotions populated when subtotal >= 2000 |
| 23 | promotions.spec.ts:904 | add/remove promo via DELETE | POST /admin/promotions + POST /store/carts/:id + DELETE /store/carts/:id/promotions | `{ promo_codes: [code] }` then DELETE `{ promo_codes: [code] }` | 200 | Cart promotions present after add, empty after delete |
| 27 | promotions.spec.ts:1586 | add/remove promo via update | POST /admin/promotions + POST /store/carts/:id | `{ promo_codes: [code] }` then `{ promo_codes: [] }` | 200 | Cart promotions present after add, empty after clear |
| 28 | promotions.spec.ts:1743 | automatic promotion applied and refreshed | POST /admin/promotions + POST /store/carts + POST /store/carts/:id | is_automatic: true, customer_id rule | 200 | Cart has 1 adjustment for automatic promo; not duplicated on address update |
| 29 | promotions.spec.ts:1875 | SKIPPED: two promos remove one via delete | -- | -- | -- | -- |
| 30 | promotions.spec.ts:2038 | SKIPPED: two promos remove one via update | -- | -- | -- | -- |

## Cluster 6: Campaign Budget and Email-Based Limits

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 24 | promotions.spec.ts:1050 | limit usage per email (use_by_attribute) | POST /admin/campaigns + POST /admin/promotions + store cart complete cycle | campaign budget: `{ type: "use_by_attribute", limit: 2, attribute: "customer_email" }` | 200 | Campaign budget.used increments after complete; usages array tracks attribute_value + used; promotion stops applying after limit reached for same email; different email still works |
| 25 | promotions.spec.ts:1316 | remove promo after email replaced by used email | POST /admin/campaigns + POST /admin/promotions + store cart | budget limit: 1, email changed to already-used email | 200 | cart.promotions.length == 0 after email swap |
| 26 | promotions.spec.ts:1485 | error if email missing for use_by_attribute | POST /admin/promotions + POST /store/carts/:id | cart without email, then add promo code | 400 | `{ type: "invalid_data", message: 'Attribute value for "customer_email" is required by promotion campaing budget' }` |

## Cluster 7: Tax-Inclusive Promotions

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 31 | promotions.spec.ts:2258 | tax inclusive promo in tax inclusive currency (across) | POST /admin/promotions + store cart + complete | `{ is_tax_inclusive: true, application_method: { type: "fixed", allocation: "across", value: 100, currency_code: "dkk" } }` | 200 | Cart and order: total=1200, subtotal=1040, tax_total=240, discount_total=100, discount_subtotal=80, discount_tax_total=20 |
| 32 | promotions.spec.ts:2505 | tax inclusive promo 2 items each allocation | POST /admin/promotions + store cart + complete | `{ is_tax_inclusive: true, allocation: "each", max_quantity: 2 }` | 200 | Cart and order: total=1300, discount_total=200 (2x100) |
| 33 | promotions.spec.ts:2842 | tax exclusive promo in tax inclusive currency | POST /admin/promotions + store cart + complete | `{ is_tax_inclusive: false, allocation: "across", value: 100 }` in dkk (tax incl region) | 200 | Cart and order: total=1175, discount_total=125, discount_subtotal=100, discount_tax_total=25 |
| 34 | promotions.spec.ts:3078 | tax exclusive promo in tax exclusive currency | POST /admin/promotions + store cart + complete | `{ is_tax_inclusive: false, allocation: "across", value: 100 }` in dkk (tax excl region) | 200 | Cart and order: total=1500, discount_total=125, discount_subtotal=100, discount_tax_total=25 |

## Cluster 8: Promotion Usage Limits (promotion-limit.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 70 | promotion-limit.spec.ts:147 | create promotion with usage limit | POST /admin/promotions | `{ code, type, status, limit: 5, application_method }` | 200 | `{ promotion: { code, limit: 5, used: 0 } }` |
| 71 | promotion-limit.spec.ts:175 | create unlimited promotion | POST /admin/promotions | `{ code, type, status, application_method }` (no limit) | 200 | `{ promotion: { code, limit: null, used: 0 } }` |
| 72 | promotion-limit.spec.ts:202 | prevent automatic + limit | POST /admin/promotions | `{ is_automatic: true, limit: 5, ... }` | 400 | message contains "Automatic promotions cannot have a usage limit" |
| 73 | promotion-limit.spec.ts:256 | increment used on order complete | POST /admin/promotions + store cart complete cycle | limit: 3, complete 1 order | 200 | promotion.used == 1 |
| 74 | promotion-limit.spec.ts:315 | no increment when only added to cart | POST /admin/promotions + store cart (no complete) | limit: 3 | 200 | promotion.used == 0 |
| 75 | promotion-limit.spec.ts:373 | allow completing 2 orders (limit 2) | POST /admin/promotions + 2x store cart complete | limit: 2 | 200 | promotion.used == 2 |
| 76 | promotion-limit.spec.ts:473 | third cart blocked when limit exceeded | POST /admin/promotions + 2x complete + 3rd cart | limit: 2 | 200 | cart3.promotions.length == 0 |
| 77 | promotion-limit.spec.ts:547 | fail third cart completion | POST /admin/promotions + 3x cart + 2x complete + 3rd complete | limit: 2 | 400 | message contains "Promotion usage exceeds the limit" |
| 78 | promotion-limit.spec.ts:644 | update limit to higher value | POST /admin/promotions/:id | `{ limit: 20 }` | 200 | `promotion.limit == 20` |
| 79 | promotion-limit.spec.ts:656 | prevent limit < current usage | POST /admin/promotions/:id | used=2, `{ limit: 1 }` | 400 | message contains "cannot be less than current usage" |
| 80 | promotion-limit.spec.ts:723 | update limit to 2 when used is 1 | POST /admin/promotions/:id | used=1, `{ limit: 2 }` | 200 | `promotion.limit == 2, used == 1` |
| 81 | promotion-limit.spec.ts:827 | hit promotion limit first (promo limit 2, campaign limit 3) | POST /admin/promotions + 2x complete + 3rd cart | promo limit: 2, campaign limit: 3 | 200 | cart3.promotions.length == 0 |
| 82 | promotion-limit.spec.ts:901 | hit campaign limit first (promo limit 5, campaign limit 3) | POST /admin/promotions + 3x complete + 4th cart | promo limit: 5, campaign limit: 3 | 200 | cart4.promotions.length == 0 |

## Cluster 9: RBAC on Promotion Rule Values (rbac.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 83 | rbac.spec.ts:93 | forbid customer rule values without customer:read | GET /admin/promotions/rule-value-options/rules/customer | -- (promotionReaderHeaders) | 403 | error |
| 84 | rbac.spec.ts:111 | list customer rule values with customer:read | GET /admin/promotions/rule-value-options/rules/customer | -- (customerReaderHeaders) | 200 | `{ values: [{ label: "jane@example.com (no account)", value: customerId }] }` |
| 85 | rbac.spec.ts:123 | only list customer attribute with customer:read | GET /admin/promotions/rule-attribute-options/rules | -- | 200 | Without customer:read: attributes do not contain "customer"; with: contains "customer" |
| 86 | rbac.spec.ts:143 | customer rules visible only with customer:read | GET /admin/promotions/:id/rules | -- | 200 | Without customer:read: customer.id rule is undefined; with: values contain `[{ label, value }]` |

Note: RBAC module is enabled via `process.env.ENABLE_RBAC_MODULE = "true"`. The native example uses admin flag authorization, not the RBAC module.

## Cluster 10: Campaign CRUD (campaigns.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Request Body | Status | Response Shape |
|---|-----------|-------------|---------------|--------------|--------|----------------|
| 87 | campaigns.spec.ts:131 | get all campaigns and count | GET /admin/campaigns | -- | 200 | `{ count: 2, campaigns: [{ id }, ...] }` |
| 88 | campaigns.spec.ts:148 | search campaigns | GET /admin/campaigns?q=ign%202 | -- | 200 | `{ campaigns: [{ name: "campaign 2" }] }` |
| 89 | campaigns.spec.ts:162 | get campaigns filtered | GET /admin/campaigns?fields=name,created_at,budget.id | -- | 200 | `{ count: 2, campaigns: [{ id, name, created_at, budget: { id } }] }` |
| 90 | campaigns.spec.ts:194 | error campaign not found | GET /admin/campaigns/does-not-exist | -- | 404 | `"Campaign with id: does-not-exist was not found"` |
| 91 | campaigns.spec.ts:205 | get campaign by id | GET /admin/campaigns/:id | -- | 200 | `{ campaign: { id } }` |
| 92 | campaigns.spec.ts:219 | get campaign filtered fields | GET /admin/campaigns/:id?fields=name | -- | 200 | `{ campaign: { id, name } }` |
| 93 | campaigns.spec.ts:234 | error campaign missing required params | POST /admin/campaigns | `{}` | 400 | validation error |
| 94 | campaigns.spec.ts:245 | create campaign | POST /admin/campaigns?fields=*promotions | `{ name, campaign_identifier, starts_at, ends_at, budget: { limit, type } }` | 200 | `{ campaign: { id, name, campaign_identifier, starts_at, ends_at, budget: { limit, type } } }` |
| 95 | campaigns.spec.ts:279 | error update nonexistent campaign | POST /admin/campaigns/does-not-exist | `{}` | 404 | `'Campaign with id "does-not-exist" not found'` |
| 96 | campaigns.spec.ts:290 | update campaign | POST /admin/campaigns/:id?fields=*promotions | `{ name, campaign_identifier, budget: { limit } }` | 200 | `{ campaign: { id, name, campaign_identifier, budget: { limit, type }, promotions: [{ id }] } }` |
| 97 | campaigns.spec.ts:330 | delete campaign | DELETE /admin/campaigns/:id | -- | 200 | Subsequent POST /admin/campaigns/:id returns 404 |
| 98 | campaigns.spec.ts:350 | add/remove promotions from campaign | POST /admin/campaigns/:id/promotions | `{ add: [promoId1, promoId2] }` then `{ remove: [promoId1] }` | 200 | `{ campaign: { id } }`; verified via GET /admin/promotions?campaign_id=:id |

## Cluster 11: Internal Workflow Tests (not HTTP)

| # | Spec:Line | Declaration | Notes |
|---|-----------|-------------|-------|
| 67 | promotions.spec.ts:4596 | updateCampaignsWorkflow empty | Internal service call, no HTTP route |
| 68 | promotions.spec.ts:4610 | updatePromotionRulesWorkflow empty | Internal service call, no HTTP route |
| 69 | promotions.spec.ts:4629 | updatePromotionsWorkflow empty | Internal service call, no HTTP route |

---

## Response Shape Notes

### Promotion object
```
{
  id: string,
  code: string,
  type: "standard" | "buyget",
  status: "draft" | "active" | "inactive",
  is_automatic: boolean,
  is_tax_inclusive: boolean,
  limit: number | null,
  used: number,
  campaign: { id, name, campaign_identifier, budget: { type, limit, currency_code?, used?, attribute?, usages? } } | null,
  application_method: {
    id: string,
    type: "fixed" | "percentage",
    target_type: "items" | "order" | "shipping_methods",
    allocation: "each" | "across",
    value: number,
    max_quantity: number | null,
    currency_code: string,
    apply_to_quantity: number | null,       // buyget only
    buy_rules_min_quantity: number | null,  // buyget only
    line_item_min_quantity: number | null,
    target_selection_strategy: "most_expensive_first" | "cheapest_first",  // buyget only
    target_rules: [{ id, operator, attribute, values: [{ value }] }],
    buy_rules: [{ id, operator, attribute, values: [{ value }] }],         // buyget only
  },
  rules: [{ id, operator, attribute, values: [{ value }] }],
}
```

### Campaign object
```
{
  id: string,
  name: string,
  campaign_identifier: string,
  description: string | null,
  starts_at: string | null,
  ends_at: string | null,
  budget: {
    id: string,
    type: "spend" | "usage" | "use_by_attribute",
    limit: number,
    currency_code: string | null,
    used: number,
    attribute: string | null,             // use_by_attribute only
    usages: [{ attribute_value, used }],  // use_by_attribute only
  },
  promotions: [{ id }],
}
```

### Rule batch response (create/update)
Status 200, promotion returned with updated rules array.

### Rule batch response (delete)
```
{ deleted: { ids: [string], object: "promotion-rule", deleted: true } }
```

### Rule attribute options
```
{ attributes: [{ id, value, label, field_type: "select" | "multiselect", required, disguised?, hydrate?, operators? }] }
```

### Rule value options
```
{ values: [{ label, value }] }
```

### Cart promotion integration
- Cart `promotions` array: `[{ code }]`
- Cart item `adjustments` array: `[{ code, amount, is_tax_inclusive, provider_id }]`
- DELETE /store/carts/:id/promotions with `{ promo_codes: [...] }` removes specific promotions
- POST /store/carts/:id with `{ promo_codes: [...] }` adds promotions
- POST /store/carts/:id with `{ promo_codes: [] }` clears all promotions

### Key invariants
- Promotion `limit` cannot be set on automatic promotions (400).
- Promotion `limit` cannot be reduced below current `used` (400).
- `used` increments only on cart completion, not on cart creation/update.
- When both campaign and promotion limits exist, the lower one takes effect first.
- Campaign budget type `use_by_attribute` requires the cart email to be set before applying the promotion (400 if missing).
- Buy-get promotions require at least one buy rule and target rule.
- `target_selection_strategy: "cheapest_first"` is only valid for buyget promotions.
- `line_item_min_quantity` is only valid when `target_type` is `items` and must be a positive integer.
