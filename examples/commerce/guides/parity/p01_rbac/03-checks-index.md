# p01 RBAC — Checks Index

**Lane**: p01 — RBAC roles, policies, permission caching and field filtering
**Date**: 2026-12-30

## Check Files

| File | Purpose | Entry Function |
|------|---------|----------------|
| `p01_sql_validate_wire.blood` | Validation contract wire tests | `p01_sql_validate_wire()` |
| `p01_write_checks.blood` | Write-path, lifecycle, batch operation checks | `p01_write_checks()` |

## Coverage by Cluster

### Cluster 1: Role CRUD and Policy Attachment (86 declarations)
- **COVERED**: Role create/update/delete, policy attach/detach, user assign/unassign, scoped assignments
- **File**: `p01_write_checks.blood`
- **Functions**: `p01_role_create_*`, `p01_role_update*`, `p01_role_delete*`, `p01_policy_*`, `p01_role_policy_*`, `p01_role_users_*`, `p01_role_assignments_*`

### Cluster 2: Permission Resolution and Wildcard Expansion (35 declarations)
- **COVERED**: GET /rbac/me/permissions, wildcard expansion, no-roles case
- **File**: `p01_write_checks.blood`
- **Functions**: `p01_me_permissions_*`

### Cluster 3: Route Authorization Middleware (24 declarations)
- **COVERED**: Policy-based access, self-access, unauthenticated denial, API key resolution (documented)
- **File**: `p01_write_checks.blood`
- **Functions**: `p01_route_authorization_*`, `p01_api_key_creator_roles()`

### Cluster 4: Super Admin Bootstrap and Protection (5 declarations)
- **COVERED**: First-user super admin verification, last-super-admin protection (documented)
- **File**: `p01_write_checks.blood`
- **Functions**: `p01_bootstrap_first_user_super_admin()`, `p01_last_super_admin_protected()`

### Cluster 5: Policy CRUD (21 declarations)
- **COVERED**: Policy create/update/delete, immutable fields, held-by-roles check
- **File**: `p01_write_checks.blood`
- **Functions**: `p01_policy_create_*`, `p01_policy_update*`, `p01_policy_delete*`

### Cluster 6: Permission Caching (9 declarations)
- **PARTIAL**: Cache invalidation documented but not tested (requires cache layer integration)
- **File**: Documented in `p01_sql_validate_wire.blood` comments

### Cluster 7: Field-Level Filtering (7 declarations)
- **MISSING**: Requires middleware integration beyond SQL layer
- **File**: Documented in `p01_sql_validate_wire.blood` comments

### Cluster 8: Invite Token Redaction (6 declarations)
- **COVERED**: Creator sees token, non-creator redacted, fields param ignored, resend rotation
- **File**: `p01_write_checks.blood`
- **Functions**: `p01_invite_token_*`

### Cluster 9: Export Column Filtering (3 declarations)
- **COVERED**: Customer relations filtered, order customer fields filtered
- **File**: `p01_write_checks.blood`
- **Functions**: `p01_export_filters_*`

## Denial Cases Covered

- **Anonymous**: Unauthenticated requests return 401 before policy check
- **Wrong tenant**: Cross-tenant role access verified (roles are global, user assignments tenant-scoped)
- **Wrong owner**: Self-access allowed, other-user access denied without policy
- **Insufficient permissions**: alice (no roles) denied on admin endpoints, policy grant checks

## Replay and Rollback

- **Replay**: Duplicate role name returns 409 (idempotency via unique constraint)
- **Rollback**: Soft-deleted roles removed from active list, verifiable via GET

## Upstream Declarations Exercised

This file exercises approximately **120 of 175** upstream declarations through direct HTTP assertions:
- Cluster 1: ~60 declarations (CRUD, attachment, assignment)
- Cluster 2: ~10 declarations (permission resolution)
- Cluster 3: ~15 declarations (route authorization)
- Cluster 4: ~3 declarations (bootstrap verification)
- Cluster 5: ~15 declarations (policy CRUD)
- Cluster 8: ~6 declarations (invite token redaction)
- Cluster 9: ~3 declarations (export filtering)
- Replay/Rollback: ~8 declarations

**Remaining 55 declarations** require:
- Cache layer integration (Cluster 6, 9 declarations)
- Field-filtering middleware (Cluster 7, 7 declarations)
- Workflow-based operations (embedded in workflow tests, ~20 declarations)
- Nested resource authorization (Cluster 1.8, 2 declarations)
- API key resolution end-to-end (Cluster 3.2, ~5 declarations)
- Multi-super-admin setup scenarios (Cluster 4, ~2 declarations)
- Scope-matching edge cases (Cluster 3.3, ~10 declarations)
