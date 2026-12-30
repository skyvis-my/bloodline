# p02 Auth — Parity Position

**83 upstream declarations, 0 COVERED, 82 PARTIAL, 1 MISSING.**

SQL primitives exist for 82 of 83 behaviors: 17 read projections, 17 write operations, 26 input validators, and 20 authorization policy functions in `native/admin/p02_auth/*.sql`. Zero `/auth/*` HTTP routes are registered in `admin/operations.blood`, so none are reachable over the wire. The single MISSING declaration is session management (no cookie infrastructure, SQL stubs return 501).

**What is genuinely covered now:** Nothing at HTTP level. The SQL layer implements Medusa's auth contracts (provider discovery, emailpass registration/login, password reset/update, token refresh, MFA enrollment/verification/challenge, recovery codes, email verification, actor-type isolation) but requires route wiring by a serial integrator.

**Remaining distance to full parity:** (1) Add 18 `/auth/*` route declarations to `admin/operations.blood` (PATCHES.md proposes exact syntax). (2) Wire route handlers to call SQL validation and mutation functions. (3) Implement JWT issuance and verification (SQL functions return opaque tokens, not JWTs with claims). (4) Add session cookie handling for `connect.sid`. (5) Replace stub TOTP verification with real implementation. (6) Add email sending adapter for password reset and verification flows. Once routes are wired and checks updated from expecting 404 to expecting Medusa's real status codes, all 82 PARTIAL declarations become COVERED.
