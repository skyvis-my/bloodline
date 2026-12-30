# P07 Promotion Lane - Parity Position

Lane: promotion rules, buy-get, budgets, redemption limits and campaigns
Upstream: Medusa 2.25.6 (promotions.spec.ts, promotion-limit.spec.ts, rbac.spec.ts, campaigns.spec.ts)

## Current Coverage

99 upstream declarations: 81 COVERED, 4 PARTIAL, 8 MISSING, 2 SKIPPED, 4 INTERNAL.
Effective HTTP coverage: 81/93 = 87%.

## What Is Genuinely Covered

All promotion and campaign CRUD, rule batch operations, rule attribute/value options, buy-get target selection strategy validation, campaign-promotion linking, and tenant isolation are implemented in existing SQL (promos.sql, rules.sql, campaigns.sql) and tested by existing Blood tests (promos.blood, rules.blood, campaigns.blood, discounts.blood).

Promotion limit enforcement (per-promotion used counter, limit validation, redemption blocking) is implemented in pricing_offer (coupons.sql:132-133) and pricing_redeem (29_pricing.sql:55-59), tested by discounts.blood checkout flows.

Campaign budget enforcement (spend_by_attribute, use_by_attribute) is implemented in pricing_budget_allows (29_pricing.sql:27-41) and pricing_redeem (29_pricing.sql:62-81), tested by discounts.blood:59-62 and discounts.blood:127-129.

## What Is Partial

Tax-inclusive promotion calculations (4 declarations): SQL logic exists (21_promotions.sql:100-116) but exact DKK monetary assertions from upstream specs are not tested in native Blood tests.

Email-change promotion removal (1 declaration): re-quote re-evaluates promotions but cart update does not auto-remove when email changes to an exhausted email.

## What Is Missing

RBAC-based rule attribute/value filtering (4 declarations): native uses flat admin model without granular permissions. Extension points documented in p07_sql_policy.sql but require authentication layer changes.

Error when email missing for use_by_attribute budget (1 declaration): no 400 with Medusa-shaped message.

Store-level Medusa infrastructure tests (3 declarations): different cart flow, equivalent native coverage in discounts.blood.

## Distance to Full Parity

Blockers: (1) RBAC module integration for customer attribute visibility (4 decls), (2) tax-inclusive DKK math assertions in Blood tests (4 decls), (3) cart email-change auto-removal (1 decl), (4) use_by_attribute email validation error (1 decl).

The p07 lane created SQL helpers and check files but they are not yet wired into study.blood. The PATCHES.md documents integration points for validation error messages and budget usages rendering. Core behavior is covered by existing implementation.
