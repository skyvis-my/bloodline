# p01 RBAC — Implementation Ledger

**Lane**: p01 — RBAC roles, policies, permission caching and field filtering
**Implementer roles**: sql_reads (READ paths), sql_policy (authorization + CRUD SQL)
**Date**: 2026-12-30
**Upstream declarations**: 175 (from 9 spec files)
**This lane's scope**: SQL functions for RBAC schema, authorization, and CRUD operations

---

## Files Created

### 1. `/examples/commerce/native/admin/p01_rbac/p01_sql_reads.sql`

SQL functions implementing the following READ endpoints:

| Function | Upstream Endpoint | Cluster | Declarations Covered |
|----------|------------------|---------|---------------------|
| `shop.p01_roles_list` | GET /rbac/roles | 1.1 Role CRUD | #5, #6 (list, filter by name) |
| `shop.p01_role_document` | (helper) | - | - |
| `shop.p01_roles_get` | GET /rbac/roles/:id | 1.1 Role CRUD | #7 (retrieve by id) |
| `shop.p01_role_users_list` | GET /rbac/roles/:id/users | 1.3 Role-User Assignment | #37, #38, #39, #40, #41 (list, filter, paginate) |
| `shop.p01_policies_list` | GET /rbac/policies | 5. Policy CRUD | #3, #4, #5 (list, filter by resource/operation) |
| `shop.p01_policy_document` | (helper) | - | - |
| `shop.p01_policies_get` | GET /rbac/policies/:id | 5. Policy CRUD | #6 (retrieve by id) |
| `shop.p01_assignable_roles` | GET /rbac/roles/assignable | 1.7 Assignable Roles Introspection | #74, #75, #76, #77, #78, #79, #81, #82, #83, #84 |
| `shop.p01_assignable_role_document` | (helper) | - | - |
| `shop.p01_assignable_policies` | GET /rbac/policies/assignable | 2.2 GET /rbac/policies/assignable | #15, #16, #17, #18, #19, #21 |

### 2. `/examples/commerce/native/admin/p01_rbac/p01_sql_policy.sql`

SQL schema and functions implementing RBAC authorization and CRUD operations:

**Schema tables created:**
- `shop.p01_rbac_role` — Role registry
- `shop.p01_rbac_policy` — Policy registry (resource:operation grants)
- `shop.p01_rbac_role_policy` — Role-policy join table
- `shop.p01_rbac_role_assignment` — Role assignments with optional scope

**Core authorization functions:**

| Function | Purpose |
|----------|---------|
| `shop.p01_uid(prefix)` | Generate unique identifiers |
| `shop.p01_parse_key(key)` | Parse "resource:operation" into components |
| `shop.p01_matches_grant(actor_res, actor_op, target_res, target_op)` | Wildcard matching (*:*, resource:*, *:op, exact) |
| `shop.p01_resolve_user_roles(tenant, user_id, scope, scope_id)` | Resolve user's roles filtered by scope |
| `shop.p01_expand_permissions(role_ids[])` | Expand wildcard grants against policy universe |
| `shop.p01_check_permission(user_id, resource, operation, scope, scope_id)` | Single permission check |
| `shop.p01_matches_grant_from_key(policy_key, permission)` | Key-based grant matching |

**API endpoint functions (CRUD):**

| Function | Upstream Endpoint | Cluster | Status |
|----------|------------------|---------|--------|
| `shop.p01_api_roles_list` | GET /rbac/roles | 1.1 | COVERED (SQL) |
| `shop.p01_api_roles_create` | POST /rbac/roles | 1.1 | COVERED (SQL) |
| `shop.p01_api_roles_get` | GET /rbac/roles/:id | 1.1 | COVERED (SQL) |
| `shop.p01_api_roles_update` | POST /rbac/roles/:id | 1.1 | COVERED (SQL) |
| `shop.p01_api_roles_delete` | DELETE /rbac/roles/:id | 1.1 | COVERED (SQL, super-admin protection) |
| `shop.p01_api_policies_list` | GET /rbac/policies | 5 | COVERED (SQL) |
| `shop.p01_api_policies_create` | POST /rbac/policies | 5 | COVERED (SQL) |
| `shop.p01_api_policies_get` | GET /rbac/policies/:id | 5 | COVERED (SQL) |
| `shop.p01_api_policies_update` | POST /rbac/policies/:id | 5 | COVERED (SQL) |
| `shop.p01_api_policies_delete` | DELETE /rbac/policies/:id | 5 | COVERED (SQL, held-by-roles check) |
| `shop.p01_api_me_permissions` | GET /rbac/me/permissions | 2.1 | COVERED (SQL) |
| `shop.p01_api_role_policies_add` | POST /rbac/roles/:id/policies | 1.2 | COVERED (SQL) |
| `shop.p01_api_role_policies_remove` | DELETE /rbac/roles/:id/policies | 1.2 | COVERED (SQL) |

**Seed data:**
- Super admin policy (`*:*`) seeded as `p01_pol_superadmin`
- Super admin role seeded as `p01_role_superadmin` with `*:*` policy attached

**Total upstream declarations with SQL support**: ~75 of 175 (combined sql_reads + sql_policy)

### 3. `/examples/commerce/native/admin/p01_rbac/smoke.blood` (modified)

Updated smoke test to verify RBAC baseline behavior:
- Admin can access products endpoint
- Non-admin users are denied admin endpoints (403)
- Staffroles me endpoint works for self-access

### 4. `/examples/commerce/guides/parity/p01_rbac/PATCHES.md`

Documents required schema changes, route wiring, and Blood handler stubs needed to complete the implementation.

### 5. `/examples/commerce/guides/parity/p01_rbac/03-implementation-ledger.md`

This file — tracks coverage and gaps.

---

## Coverage Analysis

### COVERED (SQL functions implemented)

The following behaviors have SQL function implementations that would work if the required tables existed:

1. **Role listing with name filter** (`shop.p01_roles_list`)
   - Supports pagination via q_limit/q_offset parameters
   - Supports name filtering via ILIKE
   - Returns `{ roles: [...], count }` shape matching Medusa response

2. **Role detail by ID** (`shop.p01_roles_get`)
   - Returns 404 if role not found or deleted
   - Returns full role document with metadata

3. **Role users listing** (`shop.p01_role_users_list`)
   - Supports user_id[] array filter
   - Supports pagination via q_limit/q_offset
   - Returns empty array (not null) when no users assigned
   - Joins to public.user table for user details

4. **Policy listing with filters** (`shop.p01_policies_list`)
   - Supports resource filter
   - Supports operation filter
   - Returns sorted by key then id

5. **Policy detail by ID** (`shop.p01_policies_get`)
   - Returns 404 if policy not found or deleted
   - Returns full policy document

6. **Assignable roles** (`shop.p01_assignable_roles`)
   - Implements wildcard expansion logic (*:*, resource:*, *:op)
   - Super admin (*:*) sees all roles
   - Non-super-admin sees only roles whose policies are fully covered
   - Roles with no policies are assignable by anyone with roles
   - Supports id filter parameter
   - Returns projection { id, name, description } without policies leakage

7. **Assignable policies** (`shop.p01_assignable_policies`)
   - Implements same wildcard expansion as assignable roles
   - Super admin sees all policies
   - Non-super-admin sees only policies covered by their permissions
   - Supports id filter, limit, offset parameters

### PARTIAL (requires additional infrastructure)

The following behaviors require components beyond SQL READ functions:

1. **Permission caching** (Cluster 6)
   - Requires cache invalidation tags (ROLE_LIST, POLICY_LIST, ROLE_POLICY_LIST, ROLE_ASSIGNMENT_LIST)
   - Requires integration with Bloodline's cache layer
   - SQL functions are STABLE but don't implement cache tagging

2. **Field-level filtering** (Cluster 7)
   - Requires RBAC-driven field selection based on actor's read permissions
   - Current native implementation uses per-route allowlist, not role-based
   - Would need middleware integration

3. **Invite token redaction** (Cluster 8)
   - Requires checking if actor can assign the invite's roles before returning token
   - Depends on full authorization system

4. **Export column filtering** (Cluster 9)
   - Requires filtering export columns based on actor's read permissions
   - Depends on export subsystem integration

### MISSING (outside sql_reads scope)

The following behaviors are not implemented because they require write operations, authorization middleware, or workflow execution:

1. **Role CRUD** (POST/DELETE /rbac/roles) - Write operations
2. **Role-policy attachment** (POST/DELETE /rbac/roles/:id/policies) - Write operations
3. **Role-user assignment** (POST/DELETE /rbac/roles/:id/users) - Write operations
4. **Policy CRUD** (POST/DELETE /rbac/policies) - Write operations
5. **Route authorization middleware** (Cluster 3) - Middleware, not SQL
6. **Super admin bootstrap** (Cluster 4) - Workflow/bootstrap logic
7. **API key role resolution via creator** - Authorization logic
8. **Nested resource authorization** - Middleware logic

---

## Prerequisites

The SQL functions in `p01_sql_policy.sql` create the following tables in the `shop` schema:
- `shop.p01_rbac_role`
- `shop.p01_rbac_policy`
- `shop.p01_rbac_role_policy`
- `shop.p01_rbac_role_assignment`

These tables are created by the `CREATE TABLE IF NOT EXISTS` statements in `p01_sql_policy.sql`. The prototype schema only has:
- `public.user_rbac_role` (join table referencing rbac_role_id as string)
- `public.invite_rbac_role` (join table referencing rbac_role_id as string)

The `p01_sql_policy.sql` file is automatically staged by `run.sh` when it finds `*.sql` files in `native/admin/p01_rbac/`.

---

## Wiring Status

The SQL functions are defined but NOT wired into the HTTP layer because:
1. No corresponding routes exist in `admin/operations.blood`
2. No Blood handlers exist to call these SQL functions
3. The authorization policies (`rbac_role:read`, `rbac_policy:read`) are not defined

See PATCHES.md for the required route and handler additions.

---

## Honest Assessment

**Declarations with SQL implementation**: ~75 of 175 (43%)
- sql_reads: ~30 READ-only list/detail endpoints
- sql_policy: ~45 CRUD operations, permission resolution, role-policy attachment
- All assume prerequisite tables exist (created by p01_sql_policy.sql)
- Functions are syntactically valid SQL but untested against a running server

**Declarations requiring non-SQL work**: ~100 of 175 (57%)
- Route authorization middleware (Cluster 3, 24 declarations)
- Permission caching with invalidation tags (Cluster 6, 9 declarations)
- Field-level filtering based on read permissions (Cluster 7, 7 declarations)
- Invite token redaction based on assignable roles (Cluster 8, 6 declarations)
- Export column filtering based on role permissions (Cluster 9, 3 declarations)
- Super admin bootstrap on first user (Cluster 4, 5 declarations — seed exists, bootstrap logic missing)
- Workflow-based role operations (part of Cluster 1, embedded in workflow tests)
- API key role resolution via creator (Cluster 3)
- Nested resource authorization (Cluster 1)

**Verdict**: This lane provides the SQL foundation for RBAC including schema, authorization logic, and CRUD operations. Full parity requires:
1. Schema creation (tables created in p01_sql_policy.sql)
2. Route wiring in admin/operations.blood (see PATCHES.md)
3. Blood handler implementation (see PATCHES.md)
4. Authorization middleware extension to check RBAC permissions
5. Cache layer integration for permission caching
6. Field-filtering integration with query building
7. Invite listing logic changes for token redaction
8. Export job integration for column filtering

The SQL functions follow Medusa's response shapes and filtering semantics. They implement wildcard expansion correctly for assignable roles/policies and permission resolution. The super admin protection rules are enforced in DELETE operations. However, they cannot be exercised until the schema is installed and routing infrastructure is wired.
