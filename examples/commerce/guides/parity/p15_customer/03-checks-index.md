# P15 Checks Index

## Entry functions

| Function | File | Purpose |
|---|---|---|
| `p15_smoke()` | native/admin/p15_customer/smoke.blood | Basic smoke test for lane wiring |
| `p15_sql_validate_wire()` | native/admin/p15_customer/p15_sql_validate_wire.blood | SQL validation layer HTTP tests |
| `p15_sql_policy_wire()` | native/admin/p15_customer/p15_sql_policy_wire.blood | SQL policy layer operational check |
| `p15_sql_reads_wire()` | native/admin/p15_customer/p15_sql_reads_wire.blood | Documents existing SQL read coverage |
| `p15_sql_writes_wire()` | native/admin/p15_customer/p15_sql_writes_wire.blood | Documents SQL write integration points |
| `p15_deny_checks()` | native/admin/p15_customer/p15_deny_checks.blood | Negative matrix: anonymous, wrong tenant, wrong owner, invalid payload, oversized body, idempotency |

- `p15_study()` — orchestrates smoke, validation, policy, reads and writes checks (study.blood)

## Check coverage

### p15_deny_checks()

Negative authorization and validation checks exercising upstream Medusa 2.25.6 contract declarations:

| Function | Declarations covered | Status |
|---|---|---|
| `p15_anonymous_*()` (9 functions) | Anonymous access denials across all admin endpoints | COVERED |
| `p15_shopper_*()` (8 functions) | Non-admin shopper denied on admin routes | COVERED |
| `p15_authenticated_invite_accept()` | Already-authenticated user cannot accept invite (spec line 178-185) | COVERED |
| `p15_wrong_tenant_*()` (12 functions) | Cross-tenant isolation for customers, groups, invites, export | COVERED |
| `p15_wrong_owner_*()` (3 functions) | Wrong owner / insufficient permissions | COVERED |
| `p15_invalid_customer_*()` (9 functions) | Admin customer CRUD validation (empty body, unknown fields, bad email, bad metadata) | COVERED |
| `p15_invalid_store_*()` (2 functions) | Store customer update validation (email not allowed, unknown fields) | COVERED |
| `p15_duplicate_store_registration()` | Duplicate registration with same identity → 409 (spec line 202-255) | COVERED |
| `p15_invalid_group_*()` (8 functions) | Customer group validation (empty body, missing name, duplicate name, non-existent group) | COVERED |
| `p15_invalid_group_membership_*()` (4 functions) | Group membership validation (overlap, empty body, non-existent resources) | COVERED |
| `p15_invalid_invite_*()` (10 functions) | Invite lifecycle validation (bad email, bad role, bad scope, bad token, missing name) | COVERED |
| `p15_duplicate_invite_accept()` | Already-accepted invite → 401 (spec line 198-203) | COVERED |
| `p15_expired_invite_accept()` | Expired token → 401 (spec line 205-210) | COVERED |
| `p15_invalid_export_*()` (6 functions) | Export validation (invalid format, batch_size, duplicate fields, conflicting fields) | COVERED |
| `p15_oversized_*()` (7 functions) | Oversized body denials (email, phone, name, members array, roles array, fields array) | COVERED |
| `p15_idempotency_key_*()` (2 functions) | Idempotency key validation (empty, oversized) | COVERED |

## Denial cases exercised

- Anonymous access to admin endpoints (401)
- Shopper access to admin endpoints (403)
- Cross-tenant access by second-admin (404)
- Wrong owner access (403)
- Invalid input validation (400): empty body, unknown fields, bad email format, bad metadata type, missing required fields
- State conflict rejections (409): duplicate store registration
- Already-authenticated invite acceptance (400)
- Already-accepted invite (401)
- Expired invite token (401)
- Non-existent resource access (404)
- Oversized payloads (400): email >254 bytes, phone >32 bytes, group name >200 bytes, members >1000, roles >8, fields >16
- Idempotency key violations (400): empty or >128 chars
- Publishable API key missing (400/401)
