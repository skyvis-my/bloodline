# P07 Promotion - Checks Index

## Entry Functions

- `p07_smoke()` - Basic smoke test for lane connectivity
- `p07_sql_policy_wire()` - SQL policy enforcement verification
- `p07_validate_smoke()` - Validation layer smoke test
- `p07_deny_checks()` - Denial matrix: anonymous access, wrong tenant, invalid payloads, nonexistent resources, rule validation and limit denials
- `p07_write_checks()` - Write path checks for promotion/campaign CRUD, rule batch operations, lifecycle transitions, replay behavior and denial cases

## Coverage Summary

The denial matrix covers 28 upstream declarations from:
- promotions/admin/promotions.spec.ts (anonymous, invalid payloads, nonexistent IDs)
- promotions/admin/promotion-limit.spec.ts (automatic + limit, limit below usage)
- promotions/admin/rbac.spec.ts (not applicable - native uses flat admin flag)
- campaigns/admin/campaigns.spec.ts (invalid payloads, nonexistent IDs)

All functions are prefixed with `p07_` per lane convention and reside in namespace `storefront.verify`.
