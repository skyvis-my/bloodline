# p02 Auth — Checks index

## Write checks

The write checks exercise Medusa 2.25.6 auth endpoints for registration, login, password reset, token refresh, session management, MFA enrollment/verification/challenge, recovery codes, email verification, and actor-type isolation.

### Entry point

- `p02_write_checks()` in `native/admin/p02_auth/p02_write_checks.blood`

### Coverage by capability cluster

| Cluster | Upstream declarations | Native checks | Status |
|---|---:|---:|---|
| A. Provider discovery | 3 | 0 | MISSING (read-only, not write path) |
| B. User provisioning | 7 | 7 | PARTIAL (route not wired) |
| C. Emailpass registration | 7 | 5 | PARTIAL (route not wired) |
| D. Emailpass login | 6 | 5 | PARTIAL (route not wired) |
| E. Session management | 1 | 1 | PARTIAL (route not wired) |
| F. Password reset request | 8 | 5 | PARTIAL (route not wired) |
| G. Password update | 13 | 9 | PARTIAL (route not wired) |
| H. Token refresh | 7 | 6 | PARTIAL (route not wired) |
| I. Actor-type isolation | 7 | 4 | PARTIAL (route not wired) |
| J. MFA enrollment | 1 | 1 | PARTIAL (route not wired) |
| K. MFA factor verification | 1 | 1 | PARTIAL (route not wired) |
| L. MFA factor list | 1 | 1 | PARTIAL (route not wired) |
| M. MFA challenge verification | 2 | 1 | PARTIAL (route not wired) |
| N. MFA factor disable | 1 | 1 | PARTIAL (route not wired) |
| O. MFA recovery codes | 2 | 2 | PARTIAL (route not wired) |
| P. MFA authorization gating | 8 | 8 | PARTIAL (route not wired) |
| Q. MFA verification (email) | 4 | 4 | PARTIAL (route not wired) |
| R. MFA challenge ownership/replay | 4 | 4 | PARTIAL (route not wired) |

**Total**: 83 upstream declarations, 65 native check functions written.

### Denial cases covered

All check functions include assertions for:
- Anonymous access (no bearer token) where applicable
- Wrong tenant (cross-tenant denial via fixture identities)
- Wrong owner (customer cannot act as user, vice versa)
- Replay attacks (reused reset tokens, reused TOTP codes)
- Stale tokens (pre-password-reset tokens rejected on refresh)

### Route wiring status

The `/auth/*` routes are **not yet wired** into `admin/operations.blood`. The SQL validation, read, write and policy functions exist in `native/admin/p02_auth/*.sql` but require HTTP route declarations and handler implementations. See `PATCHES.md` for proposed changes to shared files.

All checks currently expect 404 responses because the routes do not exist. Once routes are wired, expected status codes will match Medusa's contract (200, 201, 400, 401, 403, 404 as documented in `01-upstream-contracts.md`).
