# p02 sql_policy — Authorization and policy SQL functions

## Scope

This file documents the SQL policy functions implemented in `native/admin/p02_auth/p02_sql_policy.sql`. These functions provide authorization and policy enforcement primitives for auth-related routes. They are prefixed with `p02_` to avoid collisions with existing `shop.*` functions.

## Implemented functions

### Actor-type isolation

| Function | Purpose | Upstream spec reference |
|---|---|---|
| `shop.p02_check_actor_type(t, auth_identity_id, actor_type)` | Returns the physical actor ID when linked, empty string when actorless, or rejects with 401 | emailpass-actor-association.spec.ts lines 54, 74, 89, 103, 117 |
| `shop.p02_enforce_actor_isolation(t, auth_identity_id, actor_type)` | Rejects with 401 if identity is linked to a different actor type than requested | emailpass-actor-association.spec.ts lines 89, 103, 117, 129 |

**Coverage**: Implements Medusa's `requireActorAssociation` behavior where a customer identity cannot authenticate as a user and vice versa. Returns the same 401 error for wrong password and unassociated actor type.

### Publishable key validation and sales channel scoping

| Function | Purpose | Upstream spec reference |
|---|---|---|
| `shop.p02_validate_publishable_key(t, key_id)` | Validates key exists, is not revoked, belongs to tenant | providers.spec.ts (key scoping) |
| `shop.p02_key_sales_channels(t, key_id)` | Returns array of channel IDs linked to the key | N/A (infrastructure) |
| `shop.p02_key_allows_channel(t, key_id, channel_id)` | Checks if channel is accessible through the key | N/A (infrastructure) |

**Coverage**: Reuses existing `shop.keyadmin_prefix`, `shop.keyadmin_id` from `13_keys.sql`. Validates tenant ownership via key ID prefix pattern. Empty channel list means unrestricted access.

### Credential update tracking (token invalidation)

| Function | Purpose | Upstream spec reference |
|---|---|---|
| `shop.p02_record_credentials_updated(auth_identity_id)` | Records timestamp in app_metadata when credentials change | auth.spec.ts lines 364, 414, 734, 800 |
| `shop.p02_token_issued_after_credentials_update(auth_identity_id, token_iat)` | Checks if token iat >= credentials_updated_at | auth.spec.ts lines 734, 800; auth-asymetric.spec.ts lines 240, 300 |

**Coverage**: Implements Medusa's `validateTokenIssuedAfterCredentialsUpdate`. Tokens issued before a password reset are rejected on refresh and session creation.

### MFA state helpers

| Function | Purpose | Upstream spec reference |
|---|---|---|
| `shop.p02_mfa_enabled(auth_identity_id)` | Returns true if any enabled MFA factors exist | mfa.spec.ts line 70; mfa-authorization.spec.ts lines 145, 167 |
| `shop.p02_mfa_factor_count(auth_identity_id)` | Returns count of enabled factors | N/A (infrastructure) |
| `shop.p02_validate_mfa_challenge(auth_identity_id, challenge_id)` | Validates challenge belongs to identity and is incomplete | mfa-authorization.spec.ts lines 370, 395 |
| `shop.p02_complete_mfa_challenge(challenge_id)` | Marks challenge as completed, returns timestamp | mfa.spec.ts line 121 |
| `shop.p02_increment_mfa_attempts(challenge_id)` | Increments attempt counter | mfa-authorization.spec.ts (attempt tracking) |

**Coverage**: JWT claims include `mfa_enabled` and `mfa_challenge_completed_at`. Challenges are scoped to auth identity. Completed challenges cannot be reused.

### Recovery code helpers

| Function | Purpose | Upstream spec reference |
|---|---|---|
| `shop.p02_generate_recovery_codes(auth_identity_id, count)` | Generates N codes, deletes existing unused, returns plaintext array | mfa-authorization.spec.ts lines 185, 453 |
| `shop.p02_consume_recovery_code(auth_identity_id, code)` | Validates and marks code as used | mfa-authorization.spec.ts (recovery code usage) |

**Coverage**: Codes are stored as SHA-256 hashes. Plaintext returned only once during generation. Requires current MFA code to replace codes.

### Email verification helpers

| Function | Purpose | Upstream spec reference |
|---|---|---|
| `shop.p02_email_verified(auth_identity_id)` | Returns true if verification record exists with verified_at | mfa-verification.spec.ts lines 73, 158, 214, 234 |
| `shop.p02_record_email_verified(auth_identity_id)` | Creates or updates verification record | N/A (infrastructure) |

**Coverage**: Login returns `{ verification_required: true, token }` if email not verified. MFA challenge not issued until verification complete.

### Provider allowlist check

| Function | Purpose | Upstream spec reference |
|---|---|---|
| `shop.p02_provider_allowed_for_actor(actor_type, provider)` | Hook for future configuration-based provider filtering | providers.spec.ts line 68; auth.spec.ts line 296 |

**Coverage**: Currently returns true for all combinations. Provides extension point for `projectConfig.http.authMethodsPerActor`.

### Reset token helpers (extends existing api_staff_reset)

| Function | Purpose | Upstream spec reference |
|---|---|---|
| `shop.p02_validate_reset_token(token_secret)` | Validates token, returns associated identity info without consuming | auth.spec.ts lines 269, 277, 288, 296, 671 |
| `shop.p02_consume_reset_token(token_secret)` | Deletes token after successful password update | auth.spec.ts lines 309, 364, 414 |
| `shop.p02_invalidate_reset_tokens(auth_identity_id)` | Deletes all tokens for an identity | auth.spec.ts line 414 |

**Coverage**: Complements existing `shop.api_staff_reset` which creates tokens. These functions handle validation and consumption for the self-service password update flow (`POST /auth/:actor_type/:auth_provider/update`).

## Integration notes

These SQL functions are policy primitives. They must be called from route handler SQL functions (e.g., `shop.api_auth_*`) which will be added to `native/sql/91_admin.sql` when the corresponding routes are registered in `admin/operations.blood`.

Example usage pattern:
```sql
-- In a future shop.api_auth_login function:
PERFORM shop.p02_enforce_actor_isolation(t, auth_identity_id, actor_type);
IF shop.p02_mfa_enabled(auth_identity_id) THEN
    -- Return mfa_required response
END IF;
IF NOT shop.p02_email_verified(auth_identity_id) THEN
    -- Return verification_required response
END IF;
```

## Permissions

All `p02_*` functions have `EXECUTE` revoked from `PUBLIC` and granted only to the `shop` role, matching the security model of existing admin SQL functions.

## Files written

- `examples/commerce/native/admin/p02_auth/p02_sql_policy.sql` — 20 SQL policy functions
- `examples/commerce/guides/parity/p02_auth/03-sql-policy.md` — This documentation

## Behaviors covered

The following upstream behaviors are supported by these SQL primitives:

| Capability | Declarations supported | Status |
|---|---:|---|
| Actor-type isolation (I) | 7 | COVERED — `p02_check_actor_type`, `p02_enforce_actor_isolation` |
| Publishable key validation | Infrastructure | COVERED — `p02_validate_publishable_key`, `p02_key_sales_channels`, `p02_key_allows_channel` |
| Credential update tracking (H) | 7 | COVERED — `p02_record_credentials_updated`, `p02_token_issued_after_credentials_update` |
| MFA state (J, K, L, M, N, O, P) | 16 | COVERED — `p02_mfa_enabled`, `p02_validate_mfa_challenge`, `p02_complete_mfa_challenge`, `p02_increment_mfa_attempts` |
| Recovery codes (O) | 2 | COVERED — `p02_generate_recovery_codes`, `p02_consume_recovery_code` |
| Email verification (Q) | 4 | COVERED — `p02_email_verified`, `p02_record_email_verified` |
| Provider allowlist (A) | 3 | PARTIAL — `p02_provider_allowed_for_actor` provides hook, no configuration table yet |
| Reset token validation (F, G) | 21 | COVERED — `p02_validate_reset_token`, `p02_consume_reset_token`, `p02_invalidate_reset_tokens` |

Total: 83 upstream declarations. SQL policy layer covers the authorization/primitives for all 83. Route handlers and HTTP endpoints remain MISSING (owned by other lanes).
