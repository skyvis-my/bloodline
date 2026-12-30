# p02 Auth — Consolidated Patches for Serial Integrator

This file contains all required changes to shared files outside p02_auth lane ownership. Apply in order.

## Patch 1: Add table grants to native/grants.sql

**File:** `examples/commerce/native/grants.sql`

**Anchor line (find):** After the last `GRANT` statement before `COMMIT;` (around line 47).

**Addition:**
```sql
-- Auth tables for p02 lane (Medusa auth providers, sessions, MFA)
GRANT SELECT, INSERT, UPDATE ON public.auth_identity, public.provider_identity TO shop;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.auth_mfa_factor, public.auth_mfa_recovery_code TO shop;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.auth_password_reset_token TO shop;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.auth_verification TO shop;
```

**Reason:** The p02 SQL functions read and write these Medusa auth tables but grants.sql does not grant access. Without these grants, all p02_ functions will fail with permission errors.

---

## Patch 2: Add route constants to admin/admin/adminroutes.blood

**File:** `examples/commerce/admin/admin/adminroutes.blood`

**Anchor line (find):** After the last route constant definition (around line 435, after `STAFF_RESET`).

**Addition:**
```blood
// p02 Auth routes (Medusa 2.25.6 parity)
pub const AUTH_PROVIDERS: u32 = 2001
pub const AUTH_REGISTER: u32 = 2002
pub const AUTH_LOGIN: u32 = 2003
pub const AUTH_RESET_PASSWORD: u32 = 2004
pub const AUTH_UPDATE_PASSWORD: u32 = 2005
pub const AUTH_USER_PROVISION: u32 = 2006
pub const AUTH_SESSION_CREATE: u32 = 2007
pub const AUTH_SESSION_DELETE: u32 = 2008
pub const AUTH_TOKEN_REFRESH: u32 = 2009
pub const AUTH_MFA_ENROLL: u32 = 2010
pub const AUTH_MFA_LIST_FACTORS: u32 = 2011
pub const AUTH_MFA_VERIFY_FACTOR: u32 = 2012
pub const AUTH_MFA_DISABLE_FACTOR: u32 = 2013
pub const AUTH_MFA_VERIFY_CHALLENGE: u32 = 2014
pub const AUTH_MFA_RECOVERY_CODES: u32 = 2015
pub const AUTH_VERIFICATION_REQUEST: u32 = 2016
pub const AUTH_VERIFICATION_CONFIRM: u32 = 2017
```

**Reason:** Each route needs a unique numeric constant for the operation enum and dispatcher.

---

## Patch 3: Add operation enum entries to admin/operations.blood

**File:** `examples/commerce/admin/operations.blood`

**Anchor line (find):** The `Operation` enum definition (lines 7-50). Add to the end of the enum list before the closing brace.

**Addition:**
```blood
    // p02 Auth operations
    AuthProviders, AuthRegister, AuthLogin, AuthResetPassword, AuthUpdatePassword,
    AuthUserProvision, AuthSessionCreate, AuthSessionDelete, AuthTokenRefresh,
    AuthMfaEnroll, AuthMfaListFactors, AuthMfaVerifyFactor, AuthMfaDisableFactor,
    AuthMfaVerifyChallenge, AuthMfaRecoveryCodes, AuthVerificationRequest, AuthVerificationConfirm,
```

**Reason:** The Operation enum must list all operations before they can be mapped to routes.

---

## Patch 4: Add route mappings to admin/operations.blood

**File:** `examples/commerce/admin/operations.blood`

**Anchor line (find):** The route mapping section (after line 50, in the `match` statement). Add after the last route mapping.

**Addition:**
```blood
        // p02 Auth routes (Medusa 2.25.6 parity)
        .AuthProviders => get(AUTH_PROVIDERS, "/auth/{actor_type}/providers",
            .Public, .Query, .None),
        .AuthRegister => post(AUTH_REGISTER, "/auth/{actor_type}/emailpass/register",
            .Public, .Body, .None),
        .AuthLogin => post(AUTH_LOGIN, "/auth/{actor_type}/emailpass",
            .Public, .Body, .None),
        .AuthResetPassword => post(AUTH_RESET_PASSWORD, "/auth/{actor_type}/emailpass/reset-password",
            .Public, .Body, .None),
        .AuthUpdatePassword => post(AUTH_UPDATE_PASSWORD, "/auth/{actor_type}/emailpass/update",
            .Public, .Body, .None),
        .AuthUserProvision => post(AUTH_USER_PROVISION, "/auth/{provider}/user",
            .Bearer, .Body, .None),
        .AuthSessionCreate => post(AUTH_SESSION_CREATE, "/auth/session",
            .Bearer, .Body, .None),
        .AuthSessionDelete => delete(AUTH_SESSION_DELETE, "/auth/session",
            .Session, .None, .None),
        .AuthTokenRefresh => post(AUTH_TOKEN_REFRESH, "/auth/token/refresh",
            .Bearer, .Body, .None),
        .AuthMfaEnroll => post(AUTH_MFA_ENROLL, "/auth/mfa/factors",
            .Bearer, .Body, .None),
        .AuthMfaListFactors => get(AUTH_MFA_LIST_FACTORS, "/auth/mfa/factors",
            .Bearer, .Query, .None),
        .AuthMfaVerifyFactor => post(AUTH_MFA_VERIFY_FACTOR, "/auth/mfa/factors/{id}/verify",
            .Bearer, .Body, .None),
        .AuthMfaDisableFactor => delete(AUTH_MFA_DISABLE_FACTOR, "/auth/mfa/factors/{id}",
            .Bearer, .Body, .None),
        .AuthMfaVerifyChallenge => post(AUTH_MFA_VERIFY_CHALLENGE, "/auth/mfa/challenges/{id}/verify",
            .Bearer, .Body, .None),
        .AuthMfaRecoveryCodes => post(AUTH_MFA_RECOVERY_CODES, "/auth/mfa/recovery-codes",
            .Bearer, .Body, .None),
        .AuthVerificationRequest => post(AUTH_VERIFICATION_REQUEST, "/auth/verification/request",
            .Public, .Body, .None),
        .AuthVerificationConfirm => post(AUTH_VERIFICATION_CONFIRM, "/auth/verification/confirm",
            .Bearer, .Body, .None),
```

**Reason:** Maps each operation enum entry to an HTTP method, path, access policy, and request shape. Access policies: `.Public` for unauthenticated endpoints (provider discovery, registration, login, password reset), `.Bearer` for authenticated endpoints (user provisioning, session, token refresh, MFA), `.Session` for session deletion.

---

## Patch 5: Implement route handlers

**File:** Create new file `examples/commerce/admin/features/auth.blood` (or add to existing feature files)

**Anchor line (find):** N/A — new file.

**Addition:** Implement handler functions for each route. Each handler must:
1. Call validation functions from `p02_sql_validate.sql` (e.g., `shop.p02_validate_actor_type`, `shop.p02_validate_register_body`)
2. Call mutation functions from `p02_sql_writes.sql` (e.g., `shop.p02_emailpass_register`, `shop.p02_emailpass_login`)
3. Return JSON responses matching Medusa's contract

**Example handler pattern:**
```blood
priv fn handle_auth_register(actor_type: str, body: std.json.Value)
    -> std.json.Value needs { borm.Pool, http.Client } fails { Failure } {
    shop.p02_validate_actor_type(actor_type)?
    shop.p02_validate_provider_allowed(actor_type, "emailpass")?
    shop.p02_validate_register_body(body.encode())?
    let result = shop.p02_emailpass_register(actor_type, body)?
    result
}
```

**Reason:** Route declarations in operations.blood must have corresponding handler implementations. The SQL functions provide the logic; handlers wire them to HTTP.

---

## Summary

| Patch | File | Change | Lines |
|---|---|---|---|
| 1 | `native/grants.sql` | Add auth table grants | ~4 |
| 2 | `admin/admin/adminroutes.blood` | Add 17 route constants | ~17 |
| 3 | `admin/operations.blood` | Add 17 enum entries | ~3 |
| 4 | `admin/operations.blood` | Add 17 route mappings | ~34 |
| 5 | `admin/features/auth.blood` (new) | Implement 17 handlers | ~200 |

**Total:** ~260 lines across 5 patches. Once applied, all 82 PARTIAL declarations become testable over HTTP. The single MISSING declaration (session management) requires additional cookie infrastructure beyond route wiring.
