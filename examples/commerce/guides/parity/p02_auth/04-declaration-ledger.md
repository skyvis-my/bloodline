# p02 Declaration Ledger — Auth providers, sessions, MFA and actor association

83 upstream declarations across 7 spec files. 0 COVERED, 82 PARTIAL, 1 MISSING at HTTP level.

Status key:
- COVERED: an HTTP route in the native example implements the behavior and a check asserts it.
- PARTIAL: SQL functions in `native/admin/p02_auth/*.sql` implement the core logic, but no `/auth/*` HTTP route is registered in `admin/operations.blood`, so the behavior is not reachable over the wire.
- MISSING: neither an HTTP route nor a SQL implementation exists for the behavior.

## A. Auth provider discovery (3 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 1 | providers.spec.ts:54 | Lists auth providers for user actor type without auth | GET /auth/user/providers | PARTIAL | `native/admin/p02_auth/p02_sql_reads.sql:14` (`shop.p02_list_auth_providers`) | HTTP route in `admin/operations.blood`; handler calling `shop.p02_list_auth_providers`; response shaping to `{ providers: [...] }` |
| 2 | providers.spec.ts:61 | Lists auth providers for customer actor type | GET /auth/customer/providers | PARTIAL | `native/admin/p02_auth/p02_sql_reads.sql:14` (`shop.p02_list_auth_providers`) | Same as #1; actor-type filtering via `authMethodsPerActor` config |
| 3 | providers.spec.ts:68 | Never exposes provider options or secrets | GET /auth/user/providers | PARTIAL | `native/admin/p02_auth/p02_sql_reads.sql:19-30` (static list has only id, identifier, display_name, flow) | HTTP route and response projection to verify key set |

## B. User provisioning via provider token (7 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 4 | providers.spec.ts:121 | Creates new user when none exists for verified email | POST /auth/:auth_provider/user | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:56` (`shop.p02_user_provision`) | HTTP route; JWT verification middleware; handler calling `shop.p02_user_provision` |
| 5 | providers.spec.ts:175 | Links existing user when one already exists for email | POST /auth/:auth_provider/user | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:109-121` (existing-user branch) | Same as #4 |
| 6 | providers.spec.ts:216 | Rejects when identity was issued by different provider | POST /auth/:auth_provider/user | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:77-79` (provider validation) | HTTP route; JWT provider claim verification |
| 7 | providers.spec.ts:237 | Rejects when identity carries no email claim | POST /auth/:auth_provider/user | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:100-102` (null email check) | HTTP route; JWT user_metadata extraction |
| 8 | providers.spec.ts:259 | Rejects when token is already linked to an actor | POST /auth/:auth_provider/user | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:86-88` (actor_id check) | HTTP route |
| 9 | providers.spec.ts:279 | Rejects unauthenticated request | POST /auth/:auth_provider/user | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:64` (bearer grant in PATCHES.md) | HTTP route with bearer grant |
| 10 | providers.spec.ts:287 | Rejects provider not allowlisted for user actor type | POST /auth/google/user | PARTIAL | `native/admin/p02_auth/p02_sql_validate.sql:26` (`shop.p02_validate_provider_allowed`) | HTTP route; handler calling validation |

## C. Emailpass registration (7 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 11 | auth.spec.ts:26 | Register step returns token | POST /auth/user/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:152` (`shop.p02_emailpass_register`) | HTTP route; handler; JWT issuance (currently returns opaque `shop.uid`) |
| 12 | auth.spec.ts:119 | Returns 401 if email already exists | POST /auth/user/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:201-205` (duplicate email -> reject 401) | HTTP route |
| 13 | auth.spec.ts:133 | Rejects re-registering incomplete signup with different password | POST /auth/user/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:209-211` (password mismatch -> reject 401) | HTTP route |
| 14 | auth.spec.ts:173 | Allows resuming incomplete signup with original password | POST /auth/user/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:213-220` (resume branch) | HTTP route |
| 15 | auth-asymetric.spec.ts:25 | Register step returns token (asymetric) | POST /auth/user/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:152` (same function) | Same as #11 |
| 16 | auth-asymetric.spec.ts:111 | Returns 401 if email already exists (asymetric) | POST /auth/user/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:201-205` (same branch) | Same as #12 |
| 17 | emailpass-actor-association.spec.ts:141 | Allows registering and resuming customer signup | POST /auth/customer/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:173` (actor_type accepts "customer") | HTTP route with customer actor_type |

## D. Emailpass login (6 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 18 | auth.spec.ts:26 | Login step returns token | POST /auth/user/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:246` (`shop.p02_emailpass_login`) | HTTP route; JWT issuance |
| 19 | auth.spec.ts:213 | Returns 401 if email does not exist | POST /auth/user/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:286-288` (not found -> reject 401) | HTTP route |
| 20 | auth.spec.ts:227 | Admin identity can sign in as customer | POST /auth/customer/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:296-311` (actor-type check) | HTTP route; handler allowing cross-actor login |
| 21 | auth-asymetric.spec.ts:125 | Returns 401 if email does not exist (asymetric) | POST /auth/user/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:286-288` (same branch) | Same as #19 |
| 22 | emailpass-actor-association.spec.ts:54 | Authenticates customer on customer actor type | POST /auth/customer/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:296` (actor_type = "customer") | HTTP route |
| 23 | emailpass-actor-association.spec.ts:74 | Authenticates admin user on user actor type | POST /auth/user/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:296` (actor_type = "user") | HTTP route |

## E. Session management (1 declaration)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 24 | auth.spec.ts:26 | Converts bearer token to session cookie | POST /auth/session, DELETE /auth/session | MISSING | `native/admin/p02_auth/p02_sql_writes.sql:350-377` (stubs return 501) | Full session implementation: cookie issuance (`connect.sid`), session store, DELETE handler; Bloodline HTTP framework cookie support or adapter |

## F. Password reset token generation (8 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 25 | auth.spec.ts:269 | Generates a reset password token | POST /auth/user/emailpass/reset-password | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:384` (`shop.p02_password_reset_request`); `native/admin/shipping/14_users.sql:195` (`shop.api_staff_reset`) | HTTP route; handler calling `shop.p02_password_reset_request`; 201 status code |
| 26 | auth.spec.ts:277 | Fails if identifier not provided | POST /auth/user/emailpass/reset-password | PARTIAL | `native/admin/p02_auth/p02_sql_validate.sql:125` (`shop.p02_validate_reset_password_body`) | HTTP route; handler calling validation |
| 27 | auth.spec.ts:288 | Returns 201 for non-existing user | POST /auth/user/emailpass/reset-password | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:421-450` (silent no-op, returns empty 201) | HTTP route |
| 28 | auth.spec.ts:296 | Rejects non-allowlisted provider | POST /auth/user/non-existing-provider/reset-password | PARTIAL | `native/admin/p02_auth/p02_sql_validate.sql:26` (`shop.p02_validate_provider_allowed`) | HTTP route; handler calling validation |
| 29 | auth.spec.ts:671 | Emits metadata in password reset event | POST /auth/user/emailpass/reset-password | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:396` (accepts metadata from body) | HTTP route; event emission (not implemented) |
| 30 | auth-asymetric.spec.ts:141 | Generates reset token (asymetric) | POST /auth/user/emailpass/reset-password | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:384` (same function) | Same as #25 |
| 31 | auth-asymetric.spec.ts:149 | Fails if identifier not provided (asymetric) | POST /auth/user/emailpass/reset-password | PARTIAL | `native/admin/p02_auth/p02_sql_validate.sql:125` (same function) | Same as #26 |
| 32 | auth-asymetric.spec.ts:160 | Returns 201 for non-existing user (asymetric) | POST /auth/user/emailpass/reset-password | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:421-450` (same branch) | Same as #27 |

## G. Password update (13 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 33 | auth.spec.ts:309 | Successfully resets password | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:458` (`shop.p02_password_update`) | HTTP route; handler; reset token in Authorization header parsing |
| 34 | auth.spec.ts:364 | Rejects replayed reset token | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:530-540` (token consumed and invalidated) | HTTP route |
| 35 | auth.spec.ts:414 | Invalidates old tokens when new one generated | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:428-431` (invalidates existing tokens in reset request) | HTTP route |
| 36 | auth.spec.ts:459 | Rejects session bearer tokens | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:486-496` (token hash lookup fails for session tokens) | HTTP route; session-token detection in handler |
| 37 | auth.spec.ts:482 | Only updates password (email ignored) | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:469` (reads only `password` from body) | HTTP route |
| 38 | auth.spec.ts:538 | Fails if token expired | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:493` (`expires_at > CURRENT_TIMESTAMP`) | HTTP route |
| 39 | auth.spec.ts:580 | Fails if no token passed | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:482-484` (null token -> reject 401) | HTTP route |
| 40 | auth.spec.ts:597 | Fails on different actor type | POST /auth/customer/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:478-480` (actor_type validation) | HTTP route |
| 41 | auth.spec.ts:634 | Fails if token secret incorrect | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:486-496` (hash mismatch -> not found -> reject 401) | HTTP route |
| 42 | auth-asymetric.spec.ts:181 | Successfully resets password (asymetric) | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:458` (same function) | Same as #33 |
| 43 | auth-asymetric.spec.ts:240 | Only updates password (asymetric) | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:469` (same logic) | Same as #37 |
| 44 | auth-asymetric.spec.ts:300 | Fails if token expired (asymetric) | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:493` (same check) | Same as #38 |
| 45 | auth-asymetric.spec.ts:342 | Fails if no token passed (asymetric) | POST /auth/user/emailpass/update | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:482-484` (same check) | Same as #39 |

## H. Token refresh (7 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 46 | auth.spec.ts:712 | Refreshes token successfully | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:551` (`shop.p02_token_refresh`) | HTTP route; JWT issuance with updated iat/exp |
| 47 | auth.spec.ts:734 | Refuses to refresh token issued before password reset | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:193` (`shop.p02_token_issued_after_credentials_update`) | HTTP route; handler calling policy check before refresh |
| 48 | auth.spec.ts:800 | Rejects session created before password reset | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:193` (same function) | HTTP route; session-to-token mapping |
| 49 | auth.spec.ts:865 | Preserves app_metadata on refresh | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:606` (includes app_metadata in response) | HTTP route |
| 50 | auth.spec.ts:909 | Includes and preserves auth_provider in JWT | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:605` (includes auth_provider in response) | HTTP route |
| 51 | auth.spec.ts:938 | Preserves user_metadata on refresh | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:607` (includes user_metadata in response) | HTTP route |
| 52 | auth-asymetric.spec.ts:434 | Refreshes token successfully (asymetric) | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:551` (same function) | Same as #46 |

## I. Actor-type isolation (7 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 53 | emailpass-actor-association.spec.ts:89 | Does not authenticate customer identity on user actor type | POST /auth/user/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:49` (`shop.p02_enforce_actor_isolation`) | HTTP route; handler calling isolation check |
| 54 | emailpass-actor-association.spec.ts:103 | Does not authenticate customer identity on arbitrary actor type | POST /auth/some-actor/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_validate.sql:13` (`shop.p02_validate_actor_type` rejects non-user/customer) | HTTP route |
| 55 | emailpass-actor-association.spec.ts:117 | Does not authenticate admin identity on customer actor type | POST /auth/customer/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:49` (`shop.p02_enforce_actor_isolation`) | HTTP route |
| 56 | emailpass-actor-association.spec.ts:129 | Same error for wrong password as unassociated actor type | POST /auth/customer/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:287,303,309` (uniform 401 via `shop.reject(401)`) | HTTP route |
| 57 | emailpass-actor-association.spec.ts:141 | Allows registering and resuming customer signup | POST /auth/customer/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:173` (accepts "customer") | HTTP route |
| 58 | auth.spec.ts:133 | Rejects re-registering incomplete signup with different password | POST /auth/user/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:209-211` (password mismatch) | HTTP route |
| 59 | auth.spec.ts:173 | Allows resuming incomplete signup with original password | POST /auth/user/emailpass/register | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:213-220` (resume branch) | HTTP route |

## J. MFA enrollment (1 declaration)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 60 | mfa.spec.ts:55 | Enrolls TOTP factor | POST /auth/mfa/factors | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:617` (`shop.p02_mfa_enroll`) | HTTP route; handler; real TOTP secret generation (currently base64 random) |

## K. MFA factor verification (1 declaration)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 61 | mfa.spec.ts:55 | Verifies TOTP factor and enables it | POST /auth/mfa/factors/:id/verify | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:691` (`shop.p02_mfa_verify_factor`) | HTTP route; real TOTP verification (currently accepts any 6-digit code) |

## L. MFA factor list (1 declaration)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 62 | mfa.spec.ts:55 | Lists MFA factors | GET /auth/mfa/factors | PARTIAL | `native/admin/p02_auth/p02_sql_reads.sql:197` (`shop.p02_list_mfa_factors`) | HTTP route; handler calling read function |

## M. MFA challenge verification (2 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 63 | mfa.spec.ts:98 | Requires MFA challenge when logging in with enabled factor | POST /auth/user/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:319-330` (MFA challenge response branch) | HTTP route; challenge record creation in `auth_mfa_challenge` table |
| 64 | mfa.spec.ts:121 | Completes MFA challenge and issues authenticated token | POST /auth/mfa/challenges/:id/verify | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:783` (`shop.p02_mfa_challenge_verify`) | HTTP route; real TOTP verification; JWT issuance |

## N. MFA factor disable (1 declaration)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 65 | mfa-authorization.spec.ts:453 | Disables an enabled factor | DELETE /auth/mfa/factors/:id | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:868` (`shop.p02_mfa_disable_factor`) | HTTP route; handler |

## O. MFA recovery codes (2 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 66 | mfa-authorization.spec.ts:185 | Requires current MFA code for recovery codes | POST /auth/mfa/recovery-codes | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:924` (`shop.p02_mfa_recovery_codes`) | HTTP route; handler |
| 67 | mfa-authorization.spec.ts:453 | Generates recovery codes with count | POST /auth/mfa/recovery-codes | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:937` (count parameter) | HTTP route |

## P. MFA authorization gating (8 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 68 | mfa.spec.ts:70 | Rejects token issued before MFA enabled | GET /admin/users/me | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:223` (`shop.p02_mfa_enabled`); `native/admin/p02_auth/p02_sql_policy.sql:193` (`shop.p02_token_issued_after_credentials_update`) | JWT verification middleware checking `mfa_challenge_completed_at` claim; middleware does not exist |
| 69 | mfa.spec.ts:85 | Rejects session created before MFA enabled | GET /admin/users/me | PARTIAL | Same as #68 | Session middleware checking MFA state; does not exist |
| 70 | mfa-authorization.spec.ts:145 | Refreshes into token requiring MFA challenge | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:608` (includes `mfa_enabled` in response) | HTTP route; JWT claim embedding |
| 71 | mfa-authorization.spec.ts:167 | Creates session requiring MFA challenge | POST /auth/session | PARTIAL | `native/admin/p02_auth/p02_sql_reads.sql:396` (`shop.p02_assemble_auth_context` includes `mfa_enabled`) | HTTP route; session implementation |
| 72 | mfa-authorization.spec.ts:219 | Does not generate recovery codes with incomplete challenge | POST /auth/mfa/recovery-codes | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:248` (`shop.p02_validate_mfa_challenge`) | HTTP route; handler checking challenge completion before calling `shop.p02_mfa_recovery_codes` |
| 73 | mfa-authorization.spec.ts:235 | Does not list factors with incomplete challenge | GET /auth/mfa/factors | PARTIAL | Same as #72 | HTTP route; handler checking challenge completion |
| 74 | mfa-authorization.spec.ts:247 | Does not enroll factor with incomplete challenge | POST /auth/mfa/factors | PARTIAL | Same as #72 | HTTP route; handler checking challenge completion |
| 75 | mfa-authorization.spec.ts:263 | Does not disable factor with incomplete challenge | DELETE /auth/mfa/factors/:id | PARTIAL | Same as #72 | HTTP route; handler checking challenge completion |

## Q. MFA verification (email) (4 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 76 | mfa-verification.spec.ts:73 | Requires email verification before MFA during login | POST /auth/user/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:383` (`shop.p02_email_verified`) | HTTP route; handler checking verification before issuing MFA challenge |
| 77 | mfa-verification.spec.ts:158 | Does not give actor to token from unverified MFA enrollment | POST /auth/mfa/factors/:id/verify | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:691` (`shop.p02_mfa_verify_factor` returns token without actor check) | HTTP route; handler checking verification status before setting actor_id |
| 78 | mfa-verification.spec.ts:214 | Does not include MFA challenge in login requiring verification | POST /auth/user/emailpass | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:313-340` (login checks MFA but not verification) | HTTP route; handler checking verification before MFA challenge |
| 79 | mfa-verification.spec.ts:234 | Refuses to complete MFA challenge while verification pending | POST /auth/mfa/challenges/:id/verify | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:433` (`shop.p02_has_pending_verification`) | HTTP route; handler calling verification check before `shop.p02_mfa_challenge_verify` |

## R. MFA challenge ownership and replay (4 declarations)

| # | Spec and line | Declaration | Method and path | Native status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 80 | mfa-authorization.spec.ts:288 | Refreshes into token requiring challenge | POST /auth/token/refresh | PARTIAL | `native/admin/p02_auth/p02_sql_writes.sql:600-609` (token refresh preserves MFA state) | HTTP route; JWT claim embedding |
| 81 | mfa-authorization.spec.ts:317 | Does not complete challenge after password reset | POST /auth/mfa/challenges/:id/verify | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:193` (`shop.p02_token_issued_after_credentials_update`) | HTTP route; handler checking credentials_updated_at before challenge completion |
| 82 | mfa-authorization.spec.ts:370 | Does not reuse TOTP code for second challenge | POST /auth/mfa/challenges/:id/verify | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:270` (`shop.p02_complete_mfa_challenge` marks completed, prevents reuse) | HTTP route; real TOTP code tracking |
| 83 | mfa-authorization.spec.ts:395 | Does not verify challenge belonging to another identity | POST /auth/mfa/challenges/:id/verify | PARTIAL | `native/admin/p02_auth/p02_sql_policy.sql:248` (`shop.p02_validate_mfa_challenge` checks auth_identity_id match) | HTTP route; handler passing correct auth_identity_id from JWT |

## Summary

| Status | Count |
|---|---:|
| COVERED | 0 |
| PARTIAL | 82 |
| MISSING | 1 |
| **Total** | **83** |

The single MISSING declaration is #24 (session management). The SQL stubs (`shop.p02_session_create`, `shop.p02_session_delete`) return 501 and there is no cookie handling infrastructure.

All 82 PARTIAL declarations have SQL functions implementing the core logic in `native/admin/p02_auth/p02_sql_reads.sql`, `p02_sql_writes.sql`, `p02_sql_validate.sql`, and `p02_sql_policy.sql`. None are reachable via HTTP because no `/auth/*` routes are registered in `admin/operations.blood`.

## Top blockers to full parity

1. **No `/auth/*` routes in `admin/operations.blood`** -- All 83 declarations require HTTP route declarations. PATCHES.md proposes 18 routes. A serial integrator must add them.
2. **No JWT issuance or verification** -- The SQL functions return opaque `shop.uid('tok_')` tokens instead of real JWTs. Medusa parity requires JWT signing, claim embedding (actor_id, actor_type, auth_provider, mfa_enabled, mfa_challenge_completed_at), and verification middleware.
3. **No session cookie handling** -- Declaration #24 requires `connect.sid` cookie issuance and clearing. The Bloodline HTTP framework may need cookie support or an adapter.
4. **No real TOTP verification** -- MFA functions accept any 6-digit code. Production parity requires a TOTP library (e.g., pg_totp or external adapter).
5. **No email sending** -- Password reset and email verification flows assume email delivery. The native example needs a notification adapter.
