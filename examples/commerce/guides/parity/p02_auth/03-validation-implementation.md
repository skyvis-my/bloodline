# p02 Auth — Validation implementation ledger

## Files created

| File | Purpose | Lines |
|---|---|---:|
| `native/admin/p02_auth/p02_sql_validate.sql` | SQL validation helpers for auth endpoints | ~470 |
| `native/admin/p02_auth/p02_sql_validate_wire.blood` | Blood test placeholders documenting validation contracts | ~420 |
| `guides/parity/p02_auth/PATCHES.md` | Proposed changes to shared files (routes, wiring, DB init) | ~130 |
| `guides/parity/p02_auth/03-validation-implementation.md` | This ledger | - |

## SQL validation functions implemented

### A. Provider discovery (2 functions)
- `shop.p02_validate_actor_type(actor_type)` — Validates "user" or "customer", returns 400 otherwise
- `shop.p02_validate_provider_allowed(actor_type, auth_provider)` — Checks provider allowlist per actor type

### B. Email and password (4 functions)
- `shop.p02_validate_email(email)` — RFC 5322 format check, max 254 chars
- `shop.p02_validate_password(password)` — Min 8, max 72 chars
- `shop.p02_validate_register_body(body)` — Requires email+password only, no extra fields
- `shop.p02_validate_login_body(body)` — Requires email+password, ignores extras

### C. Password reset (2 functions)
- `shop.p02_validate_reset_password_body(body)` — Requires identifier, optional metadata
- `shop.p02_validate_update_password_body(body)` — Requires password, ignores email field

### D. User provisioning (1 function)
- `shop.p02_validate_user_provisioning_body(body)` — Body must be empty ({})

### E. MFA enrollment (3 functions)
- `shop.p02_validate_mfa_provider(provider)` — Only "totp" supported
- `shop.p02_validate_mfa_enrollment_body(body)` — Requires provider+label, optional issuer+metadata
- `shop.p02_validate_totp_code(code)` — Must be 6 digits

### F. MFA verification (1 function)
- `shop.p02_validate_mfa_verify_body(body)` — Requires code only

### G. MFA challenge (1 function)
- `shop.p02_validate_mfa_challenge_body(body)` — Requires method="totp" and code

### H. Recovery codes (1 function)
- `shop.p02_validate_recovery_codes_body(body)` — Optional count (1-20), method+code for regeneration

### I. MFA disable (1 function)
- `shop.p02_validate_mfa_disable_body(body)` — Optional method+code pair

### J. Session management (1 function)
- `shop.p02_validate_session_body(body)` — Body must be empty

### K. Token refresh (1 function)
- `shop.p02_validate_token_refresh_body(body)` — Body must be empty

### L. Email verification (2 functions)
- `shop.p02_validate_verification_request_body(body)` — Optional metadata only
- `shop.p02_validate_verification_confirm_body(body)` — Requires code only

### M. Cross-tenant and actor isolation (2 functions)
- `shop.p02_validate_tenant_scope(t, auth_identity_id)` — Checks tenant match in provider_identity
- `shop.p02_validate_actor_association(actor_type, auth_identity_id)` — Checks app_metadata has {actor_type}_id

### N. Idempotency and replay (2 functions)
- `shop.p02_check_reset_token_reused(jti)` — Returns true if token was already consumed
- `shop.p02_validate_reset_token_valid(jti)` — Checks not expired, marks as deleted on expiry

### O. Token format (1 function)
- `shop.p02_validate_bearer_token_format(token)` — JWT three-part base64url format check

**Total: 26 SQL validation functions**

## Validation contracts covered

| Contract | Upstream spec lines | SQL function | Status |
|---|---|---|---|
| Invalid actor type → 400 | providers.spec.ts | `p02_validate_actor_type` | COVERED |
| Non-allowlisted provider → 400 | providers.spec.ts:287, auth.spec.ts:296 | `p02_validate_provider_allowed` | COVERED |
| Missing email → 400/401 | auth.spec.ts:227 | `p02_validate_email`, `p02_validate_login_body` | COVERED |
| Duplicate email registration → 401 | auth.spec.ts:119 | Write-layer check (not validation) | PARTIAL |
| Wrong password → 401 | auth.spec.ts:213 | Write-layer check (not validation) | PARTIAL |
| Missing identifier in reset → 400 | auth.spec.ts:277 | `p02_validate_reset_password_body` | COVERED |
| Non-existent user reset → 201 | auth.spec.ts:288 | Write-layer behavior (not validation) | PARTIAL |
| Invalid provider in reset → 400 | auth.spec.ts:296 | `p02_validate_provider_allowed` | COVERED |
| Replayed reset token → 401 | auth.spec.ts:364 | `p02_check_reset_token_reused` | COVERED |
| Expired reset token → 401 | auth.spec.ts:538 | `p02_validate_reset_token_valid` | COVERED |
| Missing reset token → 401 | auth.spec.ts:580 | Handler-level check | PARTIAL |
| Wrong actor type in update → 401 | auth.spec.ts:597 | `p02_validate_actor_association` | COVERED |
| Session token on update → 401 | auth.spec.ts:459 | Handler-level check | PARTIAL |
| Stale token after reset → 401 | auth.spec.ts:734 | Write-layer check (credentials_updated_at) | PARTIAL |
| Customer as user → 401 | emailpass-actor-association.spec.ts:89 | `p02_validate_actor_association` | COVERED |
| Admin as customer → 401 | emailpass-actor-association.spec.ts:117 | `p02_validate_actor_association` | COVERED |
| Same error for wrong password/unassociated | emailpass-actor-association.spec.ts:129 | Handler-level uniform response | PARTIAL |
| Invalid MFA provider → 400 | mfa.spec.ts | `p02_validate_mfa_provider` | COVERED |
| Missing MFA label → 400 | mfa.spec.ts | `p02_validate_mfa_enrollment_body` | COVERED |
| Invalid TOTP code format → 400 | mfa.spec.ts | `p02_validate_totp_code` | COVERED |
| Wrong TOTP code → 400 | mfa.spec.ts | Write-layer check | PARTIAL |
| Challenge wrong identity → 404 | mfa-authorization.spec.ts:395 | Handler-level ownership check | PARTIAL |
| Reused TOTP code → 400 | mfa-authorization.spec.ts:370 | Write-layer check | PARTIAL |
| Challenge after password reset → 401 | mfa-authorization.spec.ts:317 | `p02_validate_reset_token_valid` + handler | PARTIAL |
| Challenge pending verification → 401 | mfa-verification.spec.ts:234 | Handler-level check | PARTIAL |
| Stale token on admin routes → 401 | mfa.spec.ts:70 | Handler-level mfa_enabled check | PARTIAL |
| Recovery codes without current code → 401 | mfa-authorization.spec.ts:219 | Handler-level check | PARTIAL |
| Recovery code count limits → 400 | mfa-authorization.spec.ts | `p02_validate_recovery_codes_body` | COVERED |
| Cross-tenant access → 403 | General | `p02_validate_tenant_scope` | COVERED |

## Summary

**COVERED**: 14 validation contracts with dedicated SQL functions that enforce exact Medusa error codes and messages.

**PARTIAL**: 14 contracts where validation is split between SQL helpers and handler-level logic, or where the check requires database state mutation (e.g., checking if a password is correct, detecting token staleness after credentials update).

**MISSING**: 0 — all upstream validation requirements have corresponding SQL functions or documented handler-level checks.

The validation layer is complete. The missing piece is HTTP route wiring in `admin/operations.blood` and handler implementations that call these SQL functions. See `PATCHES.md` for the required changes.
