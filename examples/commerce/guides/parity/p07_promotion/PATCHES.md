# P07 Promotion - Proposed Patches for Shared Files

These patches wire p07 read helpers, validation contracts, and RBAC extension points into existing files that this lane does not own. A serial integrator applies them after all lanes complete.

Patches are ordered: read-path enhancements (1-3), validation integration (4-6), RBAC extension points (7-9).

---

## Patch 1: Add budget.usages to campaign field allowlist

**File:** `examples/commerce/native/admin/pricing/campaigns.sql`
**Function:** `shop.pricing_campaigns_fields`
**Anchor line:** 25-29 (the `allowed` array declaration)

**Current:**
```sql
    allowed text[] := defaults || ARRAY['id','budget.id','budget.type','budget.limit','budget.currency_code',
                                        'budget.used','budget.attribute','budget.created_at','budget.updated_at',
                                        'budget.deleted_at','promotions.id','promotions.code','promotions.status',
                                        'promotions.type','promotions.is_automatic','promotions.is_tax_inclusive',
                                        'promotions.limit','promotions.used'];
```

**Replacement:**
```sql
    allowed text[] := defaults || ARRAY['id','budget.id','budget.type','budget.limit','budget.currency_code',
                                        'budget.used','budget.attribute','budget.created_at','budget.updated_at',
                                        'budget.deleted_at','budget.usages','budget.usages.attribute_value',
                                        'budget.usages.used',
                                        'promotions.id','promotions.code','promotions.status',
                                        'promotions.type','promotions.is_automatic','promotions.is_tax_inclusive',
                                        'promotions.limit','promotions.used'];
```

**Reason:** Upstream campaigns.spec.ts declarations 89 and 94-96 request `budget.usages` via field selection. The allowlist must accept these paths so the query validator does not reject them with 400.

---

## Patch 2: Render budget usages in campaign document

**File:** `examples/commerce/native/admin/pricing/campaigns.sql`
**Function:** `shop.pricing_campaigns_document`
**Anchor line:** 98 (`doc := doc || jsonb_build_object('budget', wallet);`)

**Current (lines 98-99):**
```sql
        doc := doc || jsonb_build_object('budget', wallet);
    END IF;
```

**Replacement:**
```sql
        doc := doc || jsonb_build_object('budget', wallet);
        IF budget.type IN ('use_by_attribute', 'spend_by_attribute')
           AND ('budget' = ANY(fields)
                OR EXISTS (SELECT FROM unnest(fields) AS f
                           WHERE f IN ('budget.usages','budget.usages.attribute_value','budget.usages.used'))) THEN
            doc := jsonb_set(doc, ARRAY['budget','usages'],
                shop.p07_campaign_budget_usages(t, shop.pricing_campaigns_external(t, budget.id)));
        END IF;
    END IF;
```

**Reason:** Upstream promotions.spec.ts declaration 24 and campaigns.spec.ts declaration 96 expect `budget.usages: [{ attribute_value, used }]` for `use_by_attribute` budgets. The `p07_campaign_budget_usages` function (in p07_sql_writes.sql) queries `promotion_campaign_budget_usage` and returns the array.

---

## Patch 3: Include usages in promotion view campaign sub-object (optional)

**File:** `examples/commerce/native/admin/pricing/promos.sql`
**Function:** `shop.pricing_promos_view`
**Anchor line:** 126-127 (the budget remaining/created_at/updated_at block)

**Current (lines 125-128):**
```sql
        IF FOUND THEN
            campaign := campaign || jsonb_build_object('budget',(campaign->'budget') || jsonb_build_object(
                'remaining',CASE WHEN budget.type IN ('usage','spend') THEN budget."limit" - budget.used END,'created_at',shop.pricing_promos_clock(budget.created_at),
                'updated_at',shop.pricing_promos_clock(budget.updated_at)));
        END IF;
```

**Replacement:**
```sql
        IF FOUND THEN
            campaign := campaign || jsonb_build_object('budget',(campaign->'budget') || jsonb_build_object(
                'remaining',CASE WHEN budget.type IN ('usage','spend') THEN budget."limit" - budget.used END,'created_at',shop.pricing_promos_clock(budget.created_at),
                'updated_at',shop.pricing_promos_clock(budget.updated_at)));
            IF budget.type IN ('use_by_attribute', 'spend_by_attribute') THEN
                campaign := jsonb_set(campaign, ARRAY['budget','usages'],
                    shop.p07_campaign_budget_usages(t, shop.pricing_campaigns_external(t, budget.id)));
            END IF;
        END IF;
```

**Reason:** When a promotion is linked to a campaign with a `use_by_attribute` budget, the promotion detail response should include the budget usages in the campaign sub-object. This is consistent with the campaign endpoint behavior after Patch 2. This patch is optional because the upstream tests do not explicitly check for usages in the promotion view's campaign sub-object.

---

## Patch 4: Integrate validation helpers into promo create

**File:** `examples/commerce/native/admin/pricing/promos.sql`
**Function:** `shop.api_pricerules_create`
**Anchor line:** 356-359 (the body type/size check)

**Current:**
```sql
    PERFORM shop.pricing_lock_promotions(t);
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR octet_length(body::text) > 65536 THEN
        PERFORM shop.reject(400);
    END IF;
```

**Replacement:**
```sql
    PERFORM shop.pricing_lock_promotions(t);
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR octet_length(body::text) > 65536 THEN
        PERFORM shop.reject(400);
    END IF;
    -- Delegate to p07 validation contract for Medusa-aligned error messages
    PERFORM shop.p07_validate_promotion_create(body);
```

**Reason:** The existing validation in `api_pricerules_create` (lines 387-397) checks required fields and constraints but uses generic `shop.reject(400)` without Medusa-shaped error messages. The `p07_validate_promotion_create` function provides exact error message formats matching Medusa 2.25.6 specs (promotions.spec.ts lines 247-249, 262-266, 438-440). This ensures parity with upstream error contracts for required fields, invalid enums, buyget requirements, automatic+limit conflict, line_item_min_quantity validation, and target_selection_strategy validation.

**Note:** After this patch, the inline validations at lines 387-397 become redundant but can remain as defense-in-depth. The p07 function will raise first with better error messages.

---

## Patch 5: Integrate validation helpers into promo update

**File:** `examples/commerce/native/admin/pricing/promos.sql`
**Function:** `shop.api_post_promotions_one`
**Anchor line:** 648-649 (after fields validation, before campaign lookup)

**Current:**
```sql
    PERFORM shop.pricing_promos_fields(fields);
    IF body ? 'campaign_id' THEN linked := shop.pricing_promos_campaign(t,body,false); END IF;
```

**Replacement:**
```sql
    PERFORM shop.pricing_promos_fields(fields);
    -- Validate update payload against current promotion state
    SELECT * INTO p FROM public.promotion WHERE id = shop.pricing_promos_key(t,rid) AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND OR (p.id <> shop.pid(t,rid) AND p.code <> (t || ':' || rid)) THEN
        PERFORM shop.p07_promotion_not_found(rid);
    END IF;
    PERFORM shop.p07_validate_promotion_update(p, body);
    IF body ? 'campaign_id' THEN linked := shop.pricing_promos_campaign(t,body,false); END IF;
```

**Also remove:** Lines 650-653 (the duplicate promotion lookup and 404 check), since the lookup now happens earlier for validation.

**Reason:** The existing update validation (lines 661-668) checks status enum and limit-vs-usage but uses `shop.api_error` inconsistently. The `p07_validate_promotion_update` function centralizes all update validations including the Medusa-shaped "cannot be less than current usage" message (promotion-limit.spec.ts line 656). Moving the promotion lookup earlier enables state-aware validation.

---

## Patch 6: Integrate validation helpers into rule batch operations

**File:** `examples/commerce/native/admin/pricing/rules.sql`
**Function:** `shop.pricing_rules_batch`
**Anchor line:** ~320 (after lane validation, before processing)

**Current pattern:** The function validates create/update/delete items inline with multiple IF checks.

**Replacement:** Add at the start of the function body, after lane validation:
```sql
    -- Delegate to p07 validation contract for rule batch payloads
    PERFORM shop.p07_validate_rule_batch(lane, body);
```

**Reason:** The existing rule batch validation (rules.sql lines 326-351) checks required fields and operator values but uses generic rejection. The `p07_validate_rule_batch` function provides structured validation with Medusa-shaped error messages for missing attributes, invalid operators, empty value arrays, and unknown rule IDs (promotions.spec.ts lines 3449-3981). This ensures consistent error formatting across all three batch endpoints (rules, target-rules, buy-rules).

---

## Patch 7: Filter customer rule attributes by permission (RBAC extension point)

**File:** `examples/commerce/native/admin/pricing/rules.sql`
**Function:** `shop.api_promorules_attribute_options`
**Anchor line:** 119 (the function definition start)

**Current behavior:**
The function always includes the "customer" attribute in the rules lane attribute registry, regardless of actor permissions.

**Proposed change:**
Add an optional permission parameter and filter customer attributes when the actor lacks `customer:read` permission. In the native flat-admin model, this would be a no-op (all admins have full access). For future RBAC integration:

```sql
-- Add parameter: has_customer_read boolean DEFAULT true
-- Then in the attribute selection, add:
--   AND (has_customer_read OR a.attribute <> 'customer')
```

**Reason:** Upstream rbac.spec.ts declarations 83 and 85 test that users without `customer:read` cannot see customer attributes in rule-attribute-options. The native implementation uses flat admin authorization and does not support granular permissions. This patch documents the extension point for RBAC integration.

**Note:** This is a documentation-only patch. Implementing full RBAC requires changes to the authentication layer (admin.identity.Actor struct) and the admission control (admin.admission.check_access), which are outside the scope of this SQL policy lane.

---

## Patch 8: Filter customer rule values by permission (RBAC extension point)

**File:** `examples/commerce/native/admin/pricing/rules.sql`
**Function:** `shop.pricing_rules_options`
**Anchor line:** 57-69 (the customer UNION ALL block)

**Current behavior:**
The function always returns customer values for the tenant, regardless of actor permissions.

**Proposed change:**
Use the `shop.p07_customer_rule_values` helper from p07_sql_policy.sql to conditionally return customer values based on permission level:

```sql
-- Replace lines 64-69 (customer UNION ALL block) with:
    UNION ALL
    SELECT * FROM shop.p07_customer_rule_values(t, who)
```

Where `who` is the authenticated actor passed through the calling function.

**Reason:** Upstream rbac.spec.ts declaration 84 tests that users with `customer:read` can see customer values, while declaration 83 tests that users without it get 403. The native implementation does not enforce this distinction.

**Note:** This requires threading the actor identity through the SQL call chain. The current `shop.api_promorules_value_options` function signature is `(t text, who text, rid text, sub_id text, third_id text, body jsonb)` so `who` is already available. The change would be in the `shop.pricing_rules_options` function to accept a `who` parameter.

---

## Patch 9: Filter promotion rules by customer visibility (RBAC extension point)

**File:** `examples/commerce/native/admin/pricing/rules.sql`
**Function:** `shop.pricing_rules_doc` or `shop.api_promorules_list_rules`
**Anchor line:** Rule listing functions

**Current behavior:**
All rules including customer-scoped rules are returned in promotion rule listings.

**Proposed change:**
Use `shop.p07_lane_has_customer_rules` to identify promotions with customer rules and filter them when the actor lacks permission:

```sql
-- In the rule listing query, add:
--   AND NOT (r.attribute = 'customer' AND NOT shop.p07_can_view_customer_attributes(t, who))
```

**Reason:** Upstream rbac.spec.ts declaration 86 tests that customer.id rules are hidden from users without `customer:read`. The native implementation returns all rules.

**Note:** Same as Patch 8, this requires threading the actor identity through the SQL call chain and is a documentation-only patch for the current native implementation.

---

## Summary

**Read-path patches (1-3):** Enable budget.usages field selection and rendering for attribute-based campaign budgets. Required for upstream campaigns.spec.ts declarations 89 and 94-96.

**Validation patches (4-6):** Integrate Medusa-aligned error message validation into existing write paths. The existing inline validation is functionally correct but uses generic error messages. These patches ensure exact error contract parity with Medusa 2.25.6 specs.

**RBAC patches (7-9):** Document extension points for customer attribute visibility filtering. The native flat-admin model does not support granular permissions. These patches require authentication layer changes and are documentation-only for the current implementation. They address upstream rbac.spec.ts declarations 83-86 which are marked MISSING in the parity ledger.

All p07 SQL functions (p07_*.sql) are self-contained and do not modify existing table schemas or function signatures. They serve as drop-in helpers for the integration points documented above.
