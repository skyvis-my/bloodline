# p02 upstream contracts — Auth providers, sessions, MFA and actor association

Source: Medusa 2.25.6 integration specs under `/tmp/medusa-ref/integration-tests/http/__tests__/auth/` and route handlers under `/tmp/medusa-ref/packages/medusa/src/api/auth/`.

83 declarations across 7 spec files.

## Route inventory

| Method | Path | Handler file |
|---|---|---|
| GET/POST | `/auth/:actor_type/:auth_provider` | `[actor_type]/[auth_provider]/route.ts` |
| POST | `/auth/:actor_type/:auth_provider/register` | `[actor_type]/[auth_provider]/register/route.ts` |
| POST | `/auth/:actor_type/:auth_provider/reset-password` | `[actor_type]/[auth_provider]/reset-password/route.ts` |
| POST | `/auth/:actor_type/:auth_provider/update` | `[actor_type]/[auth_provider]/update/route.ts` |
| GET/POST | `/auth/:actor_type/:auth_provider/callback` | `[actor_type]/[auth_provider]/callback/route.ts` |
| GET | `/auth/:actor_type/providers` | `[actor_type]/providers/route.ts` |
| POST | `/auth/:auth_provider/user` | `[auth_provider]/user/route.ts` |
| POST | `/auth/session` | `session/route.ts` |
| DELETE | `/auth/session` | `session/route.ts` |
| POST | `/auth/token/refresh` | `token/refresh/route.ts` |
| GET | `/auth/mfa/factors` | `mfa/factors/route.ts` |
| POST | `/auth/mfa/factors` | `mfa/factors/route.ts` |
| POST | `/auth/mfa/factors/:id/verify` | `mfa/factors/[id]/verify/route.ts` |
| DELETE | `/auth/mfa/factors/:id` | `mfa/factors/[id]/route.ts` |
| POST | `/auth/mfa/challenges/:id/verify` | `mfa/challenges/[id]/verify/route.ts` |
| POST | `/auth/mfa/recovery-codes` | `mfa/recovery-codes/route.ts` |
| POST | `/auth/verification/request` | `verification/request/route.ts` |
| POST | `/auth/verification/confirm` | `verification/confirm/route.ts` |

## Behavior clusters

### A. Auth provider discovery (3 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 1 | providers.spec.ts | 54 | lists the auth providers for the user actor type without authentication | GET | `/auth/user/providers` | none | `{ providers: [{ id, identifier, display_name, flow }] }` | 200 |
| 2 | providers.spec.ts | 61 | lists the auth providers for the customer actor type | GET | `/auth/customer/providers` | none | `{ providers: [{ id, identifier, display_name, flow }] }` | 200 |
| 3 | providers.spec.ts | 68 | never exposes provider options or secrets | GET | `/auth/user/providers` | none | provider keys must be exactly `["display_name","flow","id","identifier"]` | 200 |

**Contract**: `GET /auth/:actor_type/providers` returns `{ providers: [...] }` where each provider has `id`, `identifier`, `display_name`, `flow`. The list is filtered by `projectConfig.http.authMethodsPerActor[actor_type]` if configured. No secrets or options are exposed.

### B. User provisioning via provider token (7 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 4 | providers.spec.ts | 121 | creates a new user when none exists for the verified email | POST | `/auth/:auth_provider/user` | `{}` with bearer token | `{ user: { id, email, first_name, last_name } }` | 200 |
| 5 | providers.spec.ts | 175 | links the existing user when one already exists for the email | POST | `/auth/:auth_provider/user` | `{}` with bearer token | `{ user: { id, email } }` (existing user) | 200 |
| 6 | providers.spec.ts | 216 | rejects when the identity was issued by a different provider | POST | `/auth/:auth_provider/user` | `{}` with bearer token | error | 401 |
| 7 | providers.spec.ts | 237 | rejects when the identity carries no email claim | POST | `/auth/:auth_provider/user` | `{}` with bearer token (no email in user_metadata) | error | 400 |
| 8 | providers.spec.ts | 259 | rejects when the token is already linked to an actor | POST | `/auth/:auth_provider/user` | `{}` with bearer token (actor_id set) | error | 400 |
| 9 | providers.spec.ts | 279 | rejects an unauthenticated request | POST | `/auth/:auth_provider/user` | `{}` no bearer | error | 401 |
| 10 | providers.spec.ts | 287 | rejects a provider that is not allowlisted for the user actor type | POST | `/auth/google/user` | `{}` with bearer token | error | 400 |

**Contract**: `POST /auth/:auth_provider/user` creates or links a user account using a backend-signed JWT. The token must be actorless (no actor_id), carry `user_metadata.email`, and be issued by the provider named in the route. If a user with that email exists, it links the identity; otherwise it creates a new user from `user_metadata.email`, `given_name`, `family_name`. Returns `{ user: {...} }`.

### C. Emailpass registration (7 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 11 | auth.spec.ts | 26 | Invite + registration + authentication flow (register step) | POST | `/auth/user/emailpass/register` | `{ email, password }` | `{ token }` | 200 |
| 12 | auth.spec.ts | 119 | should respond with 401 on register, if email already exists | POST | `/auth/user/emailpass/register` | `{ email, password }` | error | 401 |
| 13 | auth.spec.ts | 133 | should reject re-registering an incomplete signup with a different password | POST | `/auth/user/emailpass/register` | `{ email, password }` (different password) | error | 401 |
| 14 | auth.spec.ts | 173 | should allow resuming an incomplete signup with the original password | POST | `/auth/user/emailpass/register` | `{ email, password }` (same password) | `{ token }` | 200 |
| 15 | auth-asymetric.spec.ts | 25 | Invite + registration + authentication flow (register step) | POST | `/auth/user/emailpass/register` | `{ email, password }` | `{ token }` | 200 |
| 16 | auth-asymetric.spec.ts | 111 | should respond with 401 on register, if email already exists | POST | `/auth/user/emailpass/register` | `{ email, password }` | error | 401 |
| 17 | emailpass-actor-association.spec.ts | 141 | should still allow registering and resuming an incomplete customer signup | POST | `/auth/customer/emailpass/register` | `{ email, password }` | `{ token }` | 200 |

**Contract**: `POST /auth/:actor_type/:auth_provider/register` creates an auth identity and provider identity. Returns `{ token }` (actorless JWT). Rejects duplicate email with 401. Allows resuming incomplete signup with the same password.

### D. Emailpass login (6 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 18 | auth.spec.ts | 26 | Invite + registration + authentication flow (login step) | POST | `/auth/user/emailpass` | `{ email, password }` | `{ token }` | 200 |
| 19 | auth.spec.ts | 213 | should respond with 401 on sign in, if email does not exist | POST | `/auth/user/emailpass` | `{ email, password }` | error | 401 |
| 20 | auth.spec.ts | 227 | should allow an admin identity to sign in as a customer to create a customer account by default | POST | `/auth/customer/emailpass` | `{ email, password }` | `{ token }` (actorless, actor_type=customer) | 200 |
| 21 | auth-asymetric.spec.ts | 125 | should respond with 401 on sign in, if email does not exist | POST | `/auth/user/emailpass` | `{ email, password }` | error | 401 |
| 22 | emailpass-actor-association.spec.ts | 54 | should authenticate a customer on the customer actor type | POST | `/auth/customer/emailpass` | `{ email, password }` | `{ token }` (actor_type=customer, actor_id set) | 200 |
| 23 | emailpass-actor-association.spec.ts | 74 | should authenticate an admin user on the user actor type | POST | `/auth/user/emailpass` | `{ email, password }` | `{ token }` (actor_type=user, actor_id set) | 200 |

**Contract**: `POST /auth/:actor_type/:auth_provider` authenticates and returns `{ token }` (JWT with actor_id set if actor exists, otherwise actorless). Returns 401 for wrong password or missing email. Enforces actor-type isolation when `requireActorAssociation` is configured.

### E. Session management (1 declaration)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 24 | auth.spec.ts | 26 | Invite + registration + authentication flow (session step) | POST | `/auth/session` | `{}` with bearer token | `{ user }` with Set-Cookie | 200 |

**Contract**: `POST /auth/session` converts a bearer token to a session cookie (`connect.sid`). Returns `{ user: authContext }`. `DELETE /auth/session` clears the cookie and returns `{ success: true }`.

### F. Password reset token generation (8 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 25 | auth.spec.ts | 269 | should generate a reset password token | POST | `/auth/user/emailpass/reset-password` | `{ identifier }` | 201 | 201 |
| 26 | auth.spec.ts | 277 | should fail if identifier is not provided | POST | `/auth/user/emailpass/reset-password` | `{}` | error | 400 |
| 27 | auth.spec.ts | 288 | should fail to generate token for non-existing user, but still respond with 201 | POST | `/auth/user/emailpass/reset-password` | `{ identifier }` (non-existing) | 201 | 201 |
| 28 | auth.spec.ts | 296 | should reject a provider that is not allowed for the user actor type | POST | `/auth/user/non-existing-provider/reset-password` | `{ identifier }` | error | 400 |
| 29 | auth.spec.ts | 671 | should emit metadata in password reset event | POST | `/auth/user/emailpass/reset-password` | `{ identifier, metadata }` | 201 | 201 |
| 30 | auth-asymetric.spec.ts | 141 | should generate a reset password token | POST | `/auth/user/emailpass/reset-password` | `{ identifier }` | 201 | 201 |
| 31 | auth-asymetric.spec.ts | 149 | should fail if identifier is not provided | POST | `/auth/user/emailpass/reset-password` | `{}` | error | 400 |
| 32 | auth-asymetric.spec.ts | 160 | should fail to generate token for non-existing user, but still respond with 201 | POST | `/auth/user/emailpass/reset-password` | `{ identifier }` (non-existing) | 201 | 201 |

**Contract**: `POST /auth/:actor_type/:auth_provider/reset-password` accepts `{ identifier, metadata? }` and returns 201 even if the email does not exist. Rejects missing identifier with 400. Rejects non-allowlisted provider with 400. Emits `AuthWorkflowEvents.PASSWORD_RESET` with metadata.

### G. Password update (13 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 33 | auth.spec.ts | 309 | should successfully reset password | POST | `/auth/user/emailpass/update` | `{ password }` with reset token | `{ success: true }` | 200 |
| 34 | auth.spec.ts | 364 | should reject replaying a reset token after a successful password update | POST | `/auth/user/emailpass/update` | `{ password }` with replayed token | error | 401 |
| 35 | auth.spec.ts | 414 | should invalidate previously issued reset tokens when a new one is generated | POST | `/auth/user/emailpass/update` | `{ password }` with old token | error | 401 |
| 36 | auth.spec.ts | 459 | should reject session bearer tokens on the password update endpoint | POST | `/auth/user/emailpass/update` | `{ password }` with session token | error | 401 |
| 37 | auth.spec.ts | 482 | should ensure you can only update password | POST | `/auth/user/emailpass/update` | `{ email, password }` with reset token | `{ success: true }` (email ignored) | 200 |
| 38 | auth.spec.ts | 538 | should fail if token has expired | POST | `/auth/user/emailpass/update` | `{ password }` with expired token | error | 401 |
| 39 | auth.spec.ts | 580 | should fail if no token is passed | POST | `/auth/user/emailpass/update` | `{ email }` no token | error | 401 |
| 40 | auth.spec.ts | 597 | should fail if update is attempted on different actor type | POST | `/auth/customer/emailpass/update` | `{ password }` with user token | error | 401 |
| 41 | auth.spec.ts | 634 | should fail if token secret is incorrect | POST | `/auth/user/emailpass/update` | `{ password }` with wrong secret | error | 401 |
| 42 | auth-asymetric.spec.ts | 181 | should successfully reset password | POST | `/auth/user/emailpass/update` | `{ password }` with reset token | `{ success: true }` | 200 |
| 43 | auth-asymetric.spec.ts | 240 | should ensure you can only update password | POST | `/auth/user/emailpass/update` | `{ email, password }` with reset token | `{ success: true }` (email ignored) | 200 |
| 44 | auth-asymetric.spec.ts | 300 | should fail if token has expired | POST | `/auth/user/emailpass/update` | `{ password }` with expired token | error | 401 |
| 45 | auth-asymetric.spec.ts | 342 | should fail if no token is passed | POST | `/auth/user/emailpass/update` | `{ email }` no token | error | 401 |

**Contract**: `POST /auth/:actor_type/:auth_provider/update` accepts a reset token in the `Authorization` header and updates the password. Returns `{ success: true }`. Rejects replayed tokens, expired tokens, missing tokens, wrong actor type, incorrect secret, and session bearer tokens. Only updates password (email field is ignored).

### H. Token refresh (7 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 46 | auth.spec.ts | 712 | should refresh the token successfully | POST | `/auth/token/refresh` | `{}` with bearer token | `{ token }` (new iat, exp) | 200 |
| 47 | auth.spec.ts | 734 | should refuse to refresh a token issued before the password was reset | POST | `/auth/token/refresh` | `{}` with stale token | error | 401 |
| 48 | auth.spec.ts | 800 | should reject a session created before the password was reset | POST | `/auth/token/refresh` | `{}` with stale session cookie | error | 401 |
| 49 | auth.spec.ts | 865 | should preserve custom app_metadata fields on token refresh | POST | `/auth/token/refresh` | `{}` with bearer token | `{ token }` (app_metadata preserved) | 200 |
| 50 | auth.spec.ts | 909 | should include auth_provider in the JWT and preserve it on token refresh | POST | `/auth/token/refresh` | `{}` with bearer token | `{ token }` (auth_provider preserved) | 200 |
| 51 | auth.spec.ts | 938 | should preserve user_metadata from the provider identity on token refresh | POST | `/auth/token/refresh` | `{}` with bearer token | `{ token }` (user_metadata preserved) | 200 |
| 52 | auth-asymetric.spec.ts | 434 | should refresh the token successfully | POST | `/auth/token/refresh` | `{}` with bearer token | `{ token }` (new iat, exp) | 200 |

**Contract**: `POST /auth/token/refresh` accepts a bearer token and returns a new token with updated `iat` and `exp`. Preserves `app_metadata`, `auth_provider`, and `user_metadata`. Refuses to refresh tokens issued before a password reset.

### I. Actor-type isolation (7 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 53 | emailpass-actor-association.spec.ts | 89 | should not authenticate a customer identity on the user actor type | POST | `/auth/user/emailpass` | `{ email, password }` (customer identity) | error | 401 |
| 54 | emailpass-actor-association.spec.ts | 103 | should not authenticate a customer identity on an arbitrary actor type | POST | `/auth/some-actor/emailpass` | `{ email, password }` (customer identity) | error | 401 |
| 55 | emailpass-actor-association.spec.ts | 117 | should not authenticate an admin identity on the customer actor type | POST | `/auth/customer/emailpass` | `{ email, password }` (admin identity) | error | 401 |
| 56 | emailpass-actor-association.spec.ts | 129 | should return the same error for a wrong password as for an unassociated actor type | POST | `/auth/customer/emailpass` | `{ email, password }` (wrong password) | error | 401 |
| 57 | emailpass-actor-association.spec.ts | 141 | should still allow registering and resuming an incomplete customer signup | POST | `/auth/customer/emailpass/register` | `{ email, password }` | `{ token }` | 200 |
| 58 | auth.spec.ts | 133 | should reject re-registering an incomplete signup with a different password | POST | `/auth/user/emailpass/register` | `{ email, password }` (different password) | error | 401 |
| 59 | auth.spec.ts | 173 | should allow resuming an incomplete signup with the original password | POST | `/auth/user/emailpass/register` | `{ email, password }` (same password) | `{ token }` | 200 |

**Contract**: Login enforces that a customer identity cannot authenticate as a user, and vice versa. Returns the same 401 error for wrong password and unassociated actor type (when `requireActorAssociation` is configured).

### J. MFA enrollment (1 declaration)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 60 | mfa.spec.ts | 55 | enrolls and verifies a TOTP factor | POST | `/auth/mfa/factors` | `{ provider: "totp", label }` | `{ mfa_factor, secret, otpauth_url }` | 200 |

**Contract**: `POST /auth/mfa/factors` accepts `{ provider, label, issuer?, metadata? }` and returns `{ mfa_factor: { id, provider, status: "pending" }, secret, otpauth_url }`.

### K. MFA factor verification (1 declaration)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 61 | mfa.spec.ts | 55 | enrolls and verifies a TOTP factor | POST | `/auth/mfa/factors/:id/verify` | `{ code }` | `{ mfa_factor: { status: "enabled" }, recovery_codes, token }` | 200 |

**Contract**: `POST /auth/mfa/factors/:id/verify` accepts `{ code }` and enables the factor. Returns `{ mfa_factor: { status: "enabled" }, recovery_codes: [...], token }` on first enrollment.

### L. MFA factor list (1 declaration)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 62 | mfa.spec.ts | 55 | enrolls and verifies a TOTP factor | GET | `/auth/mfa/factors` | none | `{ mfa_factors: [...] }` | 200 |

**Contract**: `GET /auth/mfa/factors` returns `{ mfa_factors: [...] }` scoped to the auth identity.

### M. MFA challenge verification (2 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 63 | mfa.spec.ts | 98 | requires an MFA challenge when logging in with an enabled factor | POST | `/auth/user/emailpass` | `{ email, password }` | `{ mfa_required: true, mfa_challenge: { id, auth_identity_id, methods, attempts }, token }` | 200 |
| 64 | mfa.spec.ts | 121 | completes an MFA challenge and issues an authenticated token | POST | `/auth/mfa/challenges/:id/verify` | `{ method: "totp", code }` | `{ token }` (fully authenticated) | 200 |

**Contract**: Login with MFA enabled returns `{ mfa_required: true, mfa_challenge: {...}, token }` (actorless). `POST /auth/mfa/challenges/:id/verify` accepts `{ method, code }` and returns `{ token }` with actor_id set. Rejects invalid codes with 400.

### N. MFA factor disable (1 declaration)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 65 | mfa-authorization.spec.ts | 453 | lists factors, generates recovery codes and disables a factor | DELETE | `/auth/mfa/factors/:id` | `{ method?, code? }` | `{ mfa_factor: { status: "disabled" } }` | 200 |

**Contract**: `DELETE /auth/mfa/factors/:id` accepts `{ method?, code? }` and disables the factor. Returns `{ mfa_factor: { status: "disabled" } }`.

### O. MFA recovery codes (2 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 66 | mfa-authorization.spec.ts | 185 | requires a current MFA code | POST | `/auth/mfa/recovery-codes` | `{ method: "recovery_code", code }` | `{ recovery_codes: [...] }` | 200 |
| 67 | mfa-authorization.spec.ts | 453 | lists factors, generates recovery codes and disables a factor | POST | `/auth/mfa/recovery-codes` | `{ method: "recovery_code", code, count: 10 }` | `{ recovery_codes: [...] }` | 200 |

**Contract**: `POST /auth/mfa/recovery-codes` accepts `{ method, code, count? }` and returns `{ recovery_codes: [...] }`. Requires a current MFA code to replace codes.

### P. MFA authorization gating (8 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 68 | mfa.spec.ts | 70 | rejects a token issued before MFA was enabled | GET | `/admin/users/me` | none with stale token | error | 401 |
| 69 | mfa.spec.ts | 85 | rejects a session created before MFA was enabled | GET | `/admin/users/me` | none with stale session | error | 401 |
| 70 | mfa-authorization.spec.ts | 145 | refreshes into a token that requires the MFA challenge | POST | `/auth/token/refresh` | `{}` with stale token | `{ token }` (mfa_enabled=true, mfa_challenge_completed_at=null) | 200 |
| 71 | mfa-authorization.spec.ts | 167 | creates a session that requires the MFA challenge | POST | `/auth/session` | `{}` with stale token | `{ user: { mfa_enabled: true } }` | 200 |
| 72 | mfa-authorization.spec.ts | 219 | does not generate recovery codes | POST | `/auth/mfa/recovery-codes` | `{ method, code }` with incomplete challenge | error | 401 |
| 73 | mfa-authorization.spec.ts | 235 | does not list factors | GET | `/auth/mfa/factors` | none with incomplete challenge | error | 401 |
| 74 | mfa-authorization.spec.ts | 247 | does not enroll an additional factor | POST | `/auth/mfa/factors` | `{ provider, label }` with incomplete challenge | error | 401 |
| 75 | mfa-authorization.spec.ts | 263 | does not disable an enabled factor | DELETE | `/auth/mfa/factors/:id` | `{}` with incomplete challenge | error | 401 |

**Contract**: JWT claims include `mfa_enabled`, `mfa_challenge_completed_at`. Tokens issued before MFA was enabled are rejected on admin routes. MFA routes require a completed challenge.

### Q. MFA verification (email) (4 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 76 | mfa-verification.spec.ts | 73 | requires email verification before MFA during login | POST | `/auth/user/emailpass` | `{ email, password }` | `{ verification_required: true, token }` | 200 |
| 77 | mfa-verification.spec.ts | 158 | doesn't give an actor to the token returned when an unverified login enables a factor | POST | `/auth/mfa/factors/:id/verify` | `{ code }` with unverified token | `{ mfa_factor, token }` (actor_id="") | 200 |
| 78 | mfa-verification.spec.ts | 214 | doesn't put an MFA challenge in the token of a login that requires verification | POST | `/auth/user/emailpass` | `{ email, password }` | `{ verification_required: true, token }` (no mfa_challenge) | 200 |
| 79 | mfa-verification.spec.ts | 234 | refuses to complete an MFA challenge while verification is pending | POST | `/auth/mfa/challenges/:id/verify` | `{ method, code }` with unverified token | error | 401 |

**Contract**: Login returns `{ verification_required: true, token }` if email is not verified. MFA challenge is not issued until verification is complete. `POST /auth/verification/confirm` accepts `{ code }` and returns `{ verified_at }`.

### R. MFA challenge ownership and replay (4 declarations)

| # | Spec | Line | Declaration | Method | Path | Request body | Response | Status |
|---|---|---|---|---|---|---|---|---|
| 80 | mfa-authorization.spec.ts | 288 | still refreshes into a token that requires the challenge | POST | `/auth/token/refresh` | `{}` with incomplete challenge token | `{ mfa_required: true, token }` | 200 |
| 81 | mfa-authorization.spec.ts | 317 | does not complete the challenge after the password was reset | POST | `/auth/mfa/challenges/:id/verify` | `{ method, code }` with stale token | error | 401 |
| 82 | mfa-authorization.spec.ts | 370 | does not complete a second challenge with a code that was already accepted | POST | `/auth/mfa/challenges/:id/verify` | `{ method, code }` (reused code) | error | 400 |
| 83 | mfa-authorization.spec.ts | 395 | does not verify a challenge belonging to another auth identity | POST | `/auth/mfa/challenges/:id/verify` | `{ method, code }` with wrong identity token | error | 404 |

**Contract**: MFA challenges are scoped to the auth identity. Reusing a TOTP code is rejected. Challenges cannot be completed after a password reset.

## Response shape notes

### JWT claims

- `actor_id`: empty string when no actor is linked, otherwise the actor's ID
- `actor_type`: "user" or "customer"
- `auth_identity_id`: the auth identity's ID
- `auth_provider`: the provider that authenticated (e.g., "emailpass")
- `app_metadata`: custom fields from the auth identity
- `user_metadata`: custom fields from the provider identity
- `mfa_enabled`: boolean, whether MFA is enabled for the identity
- `mfa_challenge_completed_at`: ISO timestamp or null
- `mfa_challenge_id`: the challenge ID (only during MFA flow)
- `iat`, `exp`: issued and expiration timestamps

### Login response with MFA

```json
{
  "mfa_required": true,
  "mfa_challenge": {
    "id": "...",
    "auth_identity_id": "...",
    "methods": ["totp"],
    "attempts": 0
  },
  "token": "..."
}
```

### Login response with email verification

```json
{
  "verification_required": true,
  "token": "..."
}
```

### MFA factor enrollment

```json
{
  "mfa_factor": {
    "id": "...",
    "provider": "totp",
    "status": "pending"
  },
  "secret": "...",
  "otpauth_url": "otpauth://totp/..."
}
```

### MFA factor verification (first enrollment)

```json
{
  "mfa_factor": {
    "id": "...",
    "provider": "totp",
    "status": "enabled"
  },
  "recovery_codes": ["...", "..."],
  "token": "..."
}
```

### Password reset

- `POST /auth/:actor_type/:auth_provider/reset-password` returns 201 (no body)
- `POST /auth/:actor_type/:auth_provider/update` returns `{ success: true }`

### Session

- `POST /auth/session` returns `{ user: authContext }` with `Set-Cookie: connect.sid=...`
- `DELETE /auth/session` returns `{ success: true }` and clears the cookie

### Provider discovery

```json
{
  "providers": [
    {
      "id": "emailpass",
      "identifier": "emailpass",
      "display_name": "Email/Password Authentication",
      "flow": "credentials"
    }
  ]
}
```

## Database invariants

- `auth_identity` table stores auth identities with `app_metadata` JSONB
- `provider_identity` table stores provider-specific identities linked to auth identities
- `auth_password_reset_token` table stores single-use reset tokens with `jti`, `entity_id`, `expires_at`
- `auth_mfa_factor` table stores MFA factors with `status` ("pending" or "enabled")
- `auth_mfa_recovery_code` table stores hashed recovery codes
- `auth_mfa_challenge` table stores MFA challenges with `completed_at`
- `auth_verification` table stores email verifications with `verified_at`

## Configuration

- `projectConfig.http.authMethodsPerActor`: maps actor types to allowed provider lists
- `projectConfig.http.requireActorAssociation`: maps providers to actor-association requirement
- `projectConfig.http.jwtSecret`: JWT signing secret
- `projectConfig.http.jwtExpiresIn`: token expiration
- `projectConfig.http.jwtOptions`: additional JWT options
- `projectConfig.sessionOptions.name`: session cookie name (default "connect.sid")
