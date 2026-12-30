# p02 native audit — Auth providers, sessions, MFA and actor association

## Scope

The lane owns 7 upstream spec files totaling 83 `it` declarations:

| Spec | Declarations |
|---|---:|
| `auth/admin/auth.spec.ts` | 26 |
| `auth/admin/auth-asymetric.spec.ts` | 14 |
| `auth/admin/mfa.spec.ts` | 6 |
| `auth/admin/mfa-authorization.spec.ts` | 16 |
| `auth/admin/mfa-verification.spec.ts` | 4 |
| `auth/providers.spec.ts` | 10 |
| `auth/emailpass-actor-association.spec.ts` | 7 |

Medusa 2.25.6 ships 20 `/auth/*` route handlers under `packages/medusa/src/api/auth/`. None of them appear in `upstream/routes.txt` (which only covers `/admin/*` and `/store/*`). The native commerce example mounts routes exclusively from the `Operation` enum in `admin/operations.blood`, and every declared path starts with `/admin` or `/store`. The `run.sh` trial staging copies `native/admin/p02_auth/*.blood` into the test package and installs `native/admin/p02_auth/*.sql` into the database, but the route table itself lives in the shared `admin/operations.blood` that this lane does not own.

## Native state: zero `/auth/*` routes

Grep for `/auth` in `admin/operations.blood` returns only:

- `GET /admin/users/{id}/auth-providers` (`StaffrolesProviders`, line 410)
- `POST /admin/users/{id}/auth-providers` (`StaffrolesProvidersLink`, line 412)

These are admin-side provider-link management, not Medusa auth endpoints. They list and mutate `public.provider_identity` rows linked to a staff user via `public.auth_identity.app_metadata->>'user_id'`. They do not expose provider discovery, do not issue tokens, do not perform login, and do not enforce actor-type isolation.

The fixture identity mapping in `storefront/auth.blood` is a test-only hook that maps bearer tokens like `"Bearer alice"` to `Actor { tenant: "demo", subject: "alice", admin: false }`. It is not an auth provider. It does not read from `auth_identity` or `provider_identity`. It does not issue JWTs.

## Existing native SQL touching auth tables

### `native/admin/shipping/14_users.sql`

- `shop.staff_user_id`, `shop.staff_user_email`, `shop.staff_user_name`, `shop.staff_user_avatar` — input validators.
- `shop.staff_user_document` — builds the user response object.
- `shop.api_get_users`, `shop.api_get_users_one`, `shop.api_post_users`, `shop.api_post_users_one`, `shop.api_delete_users_one` — staff directory CRUD.
- `shop.api_staff_reset` — creates an `auth_password_reset_token` row with a 5-minute expiry and returns the plaintext secret to the admin caller. This is admin-initiated, not self-service. The token is not emailed. There is no corresponding `/auth/user/emailpass/update` endpoint to consume it.

### `native/admin/shipping/15_roles.sql`

- `shop.staffroles_providers` — lists provider_identity rows linked to a staff user.
- `shop.staffroles_provider_view` — wraps the list in a JSON object.
- `shop.api_staffroles_providers` — GET handler for `/admin/users/{id}/auth-providers`.
- `shop.api_staffroles_providers_link` — POST handler for `/admin/users/{id}/auth-providers`. Accepts `{ add: [...], remove: [...] }` and creates or soft-deletes `provider_identity` rows. It creates an `auth_identity` row if none exists for the staff user.

### Other auth table usage

- `native/admin/shipping/users.blood` — exercises the staff reset token rotation (lines 61-71).
- `guides/COVERAGE.md` line 92 — mentions `market.consume_reset` as a hook for an external adapter to consume the reset token, but this function does not exist in the codebase.

## Per-capability audit

### A. Auth provider discovery (3 declarations)

**Medusa**: `GET /auth/{actor_type}/providers` returns `{ providers: [{ id, identifier, display_name, flow }] }`.

**Native**: Not implemented. The admin-side `GET /admin/users/{id}/auth-providers` lists provider links for a specific user, not provider discovery for an actor type. It does not return `display_name` or `flow`. It does not validate provider allowlisting per actor type.

**Status**: MISSING.

### B. User provisioning via provider token (7 declarations)

**Medusa**: `POST /auth/{provider}/user` creates or links a user to an auth identity using a backend-signed JWT. Returns `{ user: {...} }`. Rejects mismatched provider, missing email, already-linked token, unauthenticated request, and non-allowlisted provider.

**Native**: Not implemented. No JWT verification. No user provisioning endpoint.

**Status**: MISSING.

### C. Emailpass registration (7 declarations)

**Medusa**: `POST /auth/{actor_type}/emailpass/register` creates an auth identity and provider identity. Returns `{ token: "..." }`. Rejects duplicate email with 401. Allows resuming incomplete signup with the same password.

**Native**: Not implemented. No registration endpoint. The fixture identities are hardcoded in `storefront/auth.blood`.

**Status**: MISSING.

### D. Emailpass login (6 declarations)

**Medusa**: `POST /auth/{actor_type}/emailpass` authenticates and returns `{ token: "..." }` or `{ mfa_required: true, mfa_challenge: {...}, token: "..." }` if MFA is enabled. Returns 401 for wrong password or missing email. Enforces actor-type isolation (customer identity cannot log in as user).

**Native**: Not implemented. No login endpoint. The fixture bypasses authentication entirely.

**Status**: MISSING.

### E. Session management (1 declaration)

**Medusa**: `POST /auth/session` converts a bearer token to a session cookie (`connect.sid`). `DELETE /auth/session` clears the cookie.

**Native**: Not implemented. No session cookie handling.

**Status**: MISSING.

### F. Password reset token generation (8 declarations)

**Medusa**: `POST /auth/{actor_type}/emailpass/reset-password` accepts `{ identifier: "..." }` and returns 201 even if the email does not exist. Rejects missing identifier with 400. Rejects non-allowlisted provider with 400.

**Native**: Partially implemented. `shop.api_staff_reset` (line 195 of `14_users.sql`) creates an `auth_password_reset_token` row and returns the plaintext secret to the admin caller. This is admin-initiated, not self-service. It does not send email. It does not validate the provider. It returns 400 if the user has no emailpass provider link. It does not match Medusa's behavior of returning 201 for non-existing users.

**Status**: PARTIAL. The native implementation is an admin-side reset grant, not a self-service password reset endpoint.

### G. Password update (13 declarations)

**Medusa**: `POST /auth/{actor_type}/emailpass/update` accepts a reset token in the `Authorization` header and updates the password. Returns `{ success: true }`. Rejects replayed tokens, expired tokens, missing tokens, wrong actor type, incorrect secret, and session bearer tokens.

**Native**: Not implemented. No endpoint to consume the reset token. `guides/COVERAGE.md` line 92 mentions `market.consume_reset` as a hook for an external adapter, but this function does not exist.

**Status**: MISSING.

### H. Token refresh (7 declarations)

**Medusa**: `POST /auth/token/refresh` accepts a bearer token and returns a new token with updated `iat` and `exp`. Preserves `app_metadata`, `auth_provider`, and `user_metadata`. Refuses to refresh tokens issued before a password reset.

**Native**: Not implemented. No JWT issuance. No token refresh endpoint.

**Status**: MISSING.

### I. Actor-type isolation (7 declarations)

**Medusa**: Login enforces that a customer identity cannot authenticate as a user, and vice versa. Returns the same 401 error for wrong password and unassociated actor type.

**Native**: Not implemented. The fixture identity mapping in `storefront/auth.blood` does not enforce actor-type isolation. It maps `"Bearer alice"` to a shopper and `"Bearer admin"` to staff, but this is a test fixture, not an auth provider.

**Status**: MISSING.

### J. MFA enrollment (1 declaration)

**Medusa**: `POST /auth/mfa/factors` accepts `{ provider: "totp", label: "..." }` and returns `{ mfa_factor: {...}, secret: "...", otpauth_url: "..." }`.

**Native**: Not implemented. No MFA endpoints. The `auth_mfa_factor` table exists in the schema but is never used.

**Status**: MISSING.

### K. MFA factor verification (1 declaration)

**Medusa**: `POST /auth/mfa/factors/{id}/verify` accepts `{ code: "..." }` and enables the factor. Returns `{ mfa_factor: { status: "enabled" }, recovery_codes: [...] }` on first enrollment.

**Native**: Not implemented.

**Status**: MISSING.

### L. MFA factor list (1 declaration)

**Medusa**: `GET /auth/mfa/factors` returns `{ mfa_factors: [...] }`.

**Native**: Not implemented.

**Status**: MISSING.

### M. MFA challenge verification (2 declarations)

**Medusa**: `POST /auth/mfa/challenges/{id}/verify` accepts `{ method: "totp", code: "..." }` and returns `{ token: "..." }` with a fully authenticated JWT. Rejects invalid codes with 400.

**Native**: Not implemented.

**Status**: MISSING.

### N. MFA factor disable (1 declaration)

**Medusa**: `DELETE /auth/mfa/factors/{id}` accepts `{ method: "...", code: "..." }` and disables the factor.

**Native**: Not implemented.

**Status**: MISSING.

### O. MFA recovery codes (2 declarations)

**Medusa**: `POST /auth/mfa/recovery-codes` accepts `{ count: 10 }` or `{ method: "recovery_code", code: "..." }` and returns `{ recovery_codes: [...] }`. Requires a current MFA code.

**Native**: Not implemented. The `auth_mfa_recovery_code` table exists in the schema but is never used.

**Status**: MISSING.

### P. MFA authorization gating (8 declarations)

**Medusa**: JWT claims include `mfa_enabled`, `mfa_challenge_completed_at`. Tokens issued before MFA was enabled are rejected. Sessions created before MFA was enabled are rejected. MFA routes require a completed challenge.

**Native**: Not implemented. No JWT issuance. No MFA gating.

**Status**: MISSING.

### Q. MFA verification (email) (4 declarations)

**Medusa**: `POST /auth/verification/request` and `POST /auth/verification/confirm` handle email verification. Login returns `{ verification_required: true, token: "..." }` if email is not verified. MFA challenge is not issued until verification is complete.

**Native**: Not implemented. The `auth_verification` table exists in the schema but is never used.

**Status**: MISSING.

## Summary

**Covered**: 0 capabilities fully implemented.

**Partial**: 1 capability (password reset token generation) — admin-side only, not self-service, no consumption endpoint.

**Missing**: 16 capabilities (all others).

The native commerce example has no `/auth/*` routes. It has no JWT issuance. It has no login, registration, session, token refresh, MFA, or email verification endpoints. The fixture identity mapping in `storefront/auth.blood` is a test-only hook that bypasses authentication entirely. The admin-side password reset and provider-link management are staff administration tools, not Medusa auth endpoints.

To achieve parity, the p02 lane must:

1. Add `/auth/*` routes to `admin/operations.blood` (requires PATCHES.md proposal).
2. Implement JWT issuance and verification (requires a JWT library or external adapter).
3. Implement emailpass registration, login, password reset, and password update.
4. Implement session management (cookie-based or token-based).
5. Implement token refresh with stale-token rejection after password reset.
6. Implement actor-type isolation in login.
7. Implement MFA enrollment, verification, challenge, factor management, and recovery codes.
8. Implement email verification.
9. Implement provider discovery.
10. Implement user provisioning via provider token.

## Existing shop SQL function names (do not duplicate)

From `native/admin/shipping/14_users.sql`:
- `shop.staff_user_id`
- `shop.staff_user_email`
- `shop.staff_user_name`
- `shop.staff_user_avatar`
- `shop.staff_user_document`
- `shop.api_get_users`
- `shop.api_get_users_one`
- `shop.api_post_users`
- `shop.api_post_users_one`
- `shop.api_delete_users_one`
- `shop.api_staff_reset`

From `native/admin/shipping/15_roles.sql`:
- `shop.staffroles_providers`
- `shop.staffroles_provider_view`
- `shop.api_staffroles_providers`
- `shop.api_staffroles_providers_link`

From `native/admin/shipping/13_keys.sql` (API keys, not auth, but related):
- `shop.keyadmin_prefix`
- `shop.keyadmin_id`
- `shop.keyadmin_title`
- `shop.keyadmin_document`
- `shop.keyadmin_lock`
- `shop.api_keyadmin_list`
- `shop.api_keyadmin_create`
- `shop.api_keyadmin_get`
- `shop.api_keyadmin_update`
- `shop.api_keyadmin_revoke`
- `shop.api_keyadmin_channels`
- `shop.api_keyadmin_delete`
