# p01 RBAC — Consolidated Integration Patches

**Purpose**: Ordered, non-contradictory edits for serial integrator. Apply in sequence.
**Prerequisite**: All SQL files in `native/admin/p01_rbac/` are already staged by `run.sh`.

---

## Critical Bug Fix (apply first)

### Patch 0: Fix table name mismatch in p01_sql_validate.sql

**File**: `examples/commerce/native/admin/p01_rbac/p01_sql_validate.sql`

**Problem**: Lines 3, 176, 187, 196, 198, 200, 211, 213, 215, 388, 394, 408, 424, 460, 471 reference plural table names (`shop.p01_rbac_roles`, `shop.p01_rbac_policies`, `shop.p01_rbac_role_policies`) but the actual tables created by `p01_sql_policy.sql` are singular (`shop.p01_rbac_role`, `shop.p01_rbac_policy`, `shop.p01_rbac_role_policy`).

**Fix**: Replace all occurrences:
- `shop.p01_rbac_roles` → `shop.p01_rbac_role`
- `shop.p01_rbac_policies` → `shop.p01_rbac_policy`
- `shop.p01_rbac_role_policies` → `shop.p01_rbac_role_policy`

**Reason**: Without this fix, all 34 validation functions in `p01_sql_validate.sql` will fail at runtime with "relation does not exist" errors.

---

## Phase 1: Schema and Policy Variant

### Patch 1: Add .Rbac policy variant to admin/policy.blood

**File**: `examples/commerce/admin/policy.blood`

**Anchor**: Find the `Policy` enum definition (where `.Admin`, `.Staff`, etc. are defined)

**Add before the closing brace**:
```blood
        .Rbac,  // RBAC management routes — requires rbac_role:* or rbac_policy:* policies
```

**Reason**: Creates a distinct policy variant for RBAC routes, allowing fine-grained authorization separate from general admin access.

---

## Phase 2: Route Registration

### Patch 2: Add RBAC operation variants to admin/operations.blood

**File**: `examples/commerce/admin/operations.blood`

**Anchor**: Find the closing brace of the `Operation` enum (search for the last `.Xxx => ...` line before `}`)

**Add these 19 operation variants** (insert before the closing brace):

```blood
        // p01 RBAC — Role CRUD
        .RbacRolesCreate => post(RBAC_ROLES_CREATE, "/rbac/roles",
            .Extended(.Rbac), .Admin, .Body, .Optional),
        .RbacRolesList => get(RBAC_ROLES_LIST, "/rbac/roles",
            .Extended(.Rbac), .Admin, .Query),
        .RbacRolesGet => get(RBAC_ROLES_GET, "/rbac/roles/{id}",
            .Extended(.Rbac), .Admin, .Query),
        .RbacRolesUpdate => post(RBAC_ROLES_UPDATE, "/rbac/roles/{id}",
            .Extended(.Rbac), .Admin, .Body, .Optional),
        .RbacRolesDelete => delete(RBAC_ROLES_DELETE, "/rbac/roles/{id}",
            .Extended(.Rbac), .Admin, .Query),

        // p01 RBAC — Policy CRUD
        .RbacPoliciesCreate => post(RBAC_POLICIES_CREATE, "/rbac/policies",
            .Extended(.Rbac), .Admin, .Body, .Optional),
        .RbacPoliciesList => get(RBAC_POLICIES_LIST, "/rbac/policies",
            .Extended(.Rbac), .Admin, .Query),
        .RbacPoliciesGet => get(RBAC_POLICIES_GET, "/rbac/policies/{id}",
            .Extended(.Rbac), .Admin, .Query),
        .RbacPoliciesUpdate => post(RBAC_POLICIES_UPDATE, "/rbac/policies/{id}",
            .Extended(.Rbac), .Admin, .Body, .Optional),
        .RbacPoliciesDelete => delete(RBAC_POLICIES_DELETE, "/rbac/policies/{id}",
            .Extended(.Rbac), .Admin, .Query),

        // p01 RBAC — Role-Policy attachment
        .RbacRolesAddPolicies => post(RBAC_ROLES_ADD_POLICIES, "/rbac/roles/{id}/policies",
            .Extended(.Rbac), .Admin, .Body, .Optional),
        .RbacRolesRemovePolicy => delete(RBAC_ROLES_REMOVE_POLICY, "/rbac/roles/{id}/policies/{policy_id}",
            .Extended(.Rbac), .Admin, .Query),
        .RbacRolesRemovePoliciesBatch => delete(RBAC_ROLES_REMOVE_POLICIES_BATCH, "/rbac/roles/{id}/policies",
            .Extended(.Rbac), .Admin, .Body, .Optional),

        // p01 RBAC — Role-User assignment
        .RbacRolesAssignUsers => post(RBAC_ROLES_ASSIGN_USERS, "/rbac/roles/{id}/users",
            .Extended(.Rbac), .Admin, .Body, .Optional),
        .RbacRolesUnassignUsers => delete(RBAC_ROLES_UNASSIGN_USERS, "/rbac/roles/{id}/users",
            .Extended(.Rbac), .Admin, .Body, .Optional),

        // p01 RBAC — Scoped role assignments
        .RbacRolesCreateAssignments => post(RBAC_ROLES_CREATE_ASSIGNMENTS, "/rbac/roles/{id}/assignments",
            .Extended(.Rbac), .Admin, .Body, .Optional),

        // p01 RBAC — Permission introspection
        .RbacMePermissions => get(RBAC_ME_PERMISSIONS, "/rbac/me/permissions",
            .Extended(.Rbac), .Admin, .Query),
        .RbacAssignableRoles => get(RBAC_ASSIGNABLE_ROLES, "/rbac/roles/assignable",
            .Extended(.Rbac), .Admin, .Query),
        .RbacAssignablePolicies => get(RBAC_ASSIGNABLE_POLICIES, "/rbac/policies/assignable",
            .Extended(.Rbac), .Admin, .Query),
```

**Reason**: Registers the RBAC endpoints with the Bloodline router.

---

## Phase 3: Handler Dispatch

### Patch 3: Add RBAC handler dispatch to admin/routes.blood

**File**: `examples/commerce/admin/routes.blood`

**Anchor**: In the main request dispatcher match statement (find where other operations like `STAFFROLES_*` are dispatched)

**Add this match arm block** (alongside other operation dispatches):

```blood
        // p01 RBAC — Role CRUD
        | admin.routes.RBAC_ROLES_CREATE => native.admin.p01_rbac.roles.create(mut db, actor, req.body_bytes())?,
        | admin.routes.RBAC_ROLES_LIST => native.admin.p01_rbac.roles.list(mut db, actor.tenant, req.query_param("name"))?,
        | admin.routes.RBAC_ROLES_GET => native.admin.p01_rbac.roles.get(mut db, actor.tenant, req.param("id")?)?,
        | admin.routes.RBAC_ROLES_UPDATE => native.admin.p01_rbac.roles.update(mut db, actor, req.param("id")?, req.body_bytes())?,
        | admin.routes.RBAC_ROLES_DELETE => native.admin.p01_rbac.roles.delete(mut db, actor, req.param("id")?)?,

        // p01 RBAC — Policy CRUD
        | admin.routes.RBAC_POLICIES_CREATE => native.admin.p01_rbac.policies.create(mut db, actor, req.body_bytes())?,
        | admin.routes.RBAC_POLICIES_LIST => native.admin.p01_rbac.policies.list(mut db, actor.tenant, req.query_param("resource"), req.query_param("operation"))?,
        | admin.routes.RBAC_POLICIES_GET => native.admin.p01_rbac.policies.get(mut db, actor.tenant, req.param("id")?)?,
        | admin.routes.RBAC_POLICIES_UPDATE => native.admin.p01_rbac.policies.update(mut db, actor, req.param("id")?, req.body_bytes())?,
        | admin.routes.RBAC_POLICIES_DELETE => native.admin.p01_rbac.policies.delete(mut db, actor, req.param("id")?)?,

        // p01 RBAC — Role-Policy attachment
        | admin.routes.RBAC_ROLES_ADD_POLICIES => native.admin.p01_rbac.role_policies.add(mut db, actor, req.param("id")?, req.body_bytes())?,
        | admin.routes.RBAC_ROLES_REMOVE_POLICY => native.admin.p01_rbac.role_policies.remove_one(mut db, actor, req.param("id")?, req.param("policy_id")?)?,
        | admin.routes.RBAC_ROLES_REMOVE_POLICIES_BATCH => native.admin.p01_rbac.role_policies.remove_batch(mut db, actor, req.param("id")?, req.body_bytes())?,

        // p01 RBAC — Role-User assignment
        | admin.routes.RBAC_ROLES_ASSIGN_USERS => native.admin.p01_rbac.role_users.assign(mut db, actor, req.param("id")?, req.body_bytes())?,
        | admin.routes.RBAC_ROLES_UNASSIGN_USERS => native.admin.p01_rbac.role_users.unassign(mut db, actor, req.param("id")?, req.body_bytes())?,

        // p01 RBAC — Scoped role assignments
        | admin.routes.RBAC_ROLES_CREATE_ASSIGNMENTS => native.admin.p01_rbac.role_assignments.create(mut db, actor, req.param("id")?, req.body_bytes())?,

        // p01 RBAC — Permission introspection
        | admin.routes.RBAC_ME_PERMISSIONS => native.admin.p01_rbac.permissions.me(mut db, actor, req.query_param("scope"), req.query_param("scope_id"))?,
        | admin.routes.RBAC_ASSIGNABLE_ROLES => native.admin.p01_rbac.permissions.assignable_roles(mut db, actor, req.query_param("id"))?,
        | admin.routes.RBAC_ASSIGNABLE_POLICIES => native.admin.p01_rbac.permissions.assignable_policies(mut db, actor, req.query_param("id"), req.query_param("limit"), req.query_param("offset"))?,
```

**Reason**: Wires operation IDs to Blood handler functions.

---

## Phase 4: Blood Handler Modules

### Patch 4: Create native/admin/p01_rbac/roles.blood

**File**: `examples/commerce/native/admin/p01_rbac/roles.blood` (new file)

**Content**:
```blood
namespace native.admin.p01_rbac.roles

use admin.db
use pg

pub fn create(mut db: borm_db.Session, actor: admin.identity.Actor, body: [u8]) -> str
    needs { std.sys.Net, std.sys.Poll, tls.Tls } fails { borm_db.Error, admin.db.Error } {
    let result = bf_select.expr<str>(bf_select.Fragment.sql(
        "shop.p01_api_roles_create($1, $2, $3, $4, $5, $6::jsonb)"))
    let stmt = admin.db.statement("p01_roles_create", result, [
        admin.db.Param.text(actor.tenant),
        admin.db.Param.text(actor.subject),
        admin.db.Param.text(""),
        admin.db.Param.text(""),
        admin.db.Param.text(""),
        admin.db.Param.jsonb(body),
    ])?
    admin.db.query_row(mut db, stmt)?
}

pub fn list(mut db: borm_db.Session, tenant: str, name_filter: Option<str>) -> str
    needs { std.sys.Net, std.sys.Poll, tls.Tls } fails { borm_db.Error, admin.db.Error } {
    let result = bf_select.expr<str>(bf_select.Fragment.sql(
        "shop.p01_api_roles_list($1, $2, $3, $4, $5, $6::jsonb)"))
    let stmt = admin.db.statement("p01_roles_list", result, [
        admin.db.Param.text(tenant),
        admin.db.Param.text(""),
        admin.db.Param.text(name_filter.unwrap_or("")),
        admin.db.Param.text(""),
        admin.db.Param.text(""),
        admin.db.Param.jsonb(b"{}"),
    ])?
    admin.db.query_row(mut db, stmt)?
}

pub fn get(mut db: borm_db.Session, tenant: str, id: str) -> str
    needs { std.sys.Net, std.sys.Poll, tls.Tls } fails { borm_db.Error, admin.db.Error } {
    let result = bf_select.expr<str>(bf_select.Fragment.sql(
        "shop.p01_api_roles_get($1, $2, $3, $4, $5, $6::jsonb)"))
    let stmt = admin.db.by_id("p01_rbac_role", tenant, id, result)?
    admin.db.query_row(mut db, stmt)?
}

pub fn update(mut db: borm_db.Session, actor: admin.identity.Actor, id: str, body: [u8]) -> str
    needs { std.sys.Net, std.sys.Poll, tls.Tls } fails { borm_db.Error, admin.db.Error } {
    let result = bf_select.expr<str>(bf_select.Fragment.sql(
        "shop.p01_api_roles_update($1, $2, $3, $4, $5, $6::jsonb)"))
    let stmt = admin.db.statement("p01_roles_update", result, [
        admin.db.Param.text(actor.tenant),
        admin.db.Param.text(actor.subject),
        admin.db.Param.text(id),
        admin.db.Param.text(""),
        admin.db.Param.text(""),
        admin.db.Param.jsonb(body),
    ])?
    admin.db.query_row(mut db, stmt)?
}

pub fn delete(mut db: borm_db.Session, actor: admin.identity.Actor, id: str) -> str
    needs { std.sys.Net, std.sys.Poll, tls.Tls } fails { borm_db.Error, admin.db.Error } {
    let result = bf_select.expr<str>(bf_select.Fragment.sql(
        "shop.p01_api_roles_delete($1, $2, $3, $4, $5, $6::jsonb)"))
    let stmt = admin.db.statement("p01_roles_delete", result, [
        admin.db.Param.text(actor.tenant),
        admin.db.Param.text(actor.subject),
        admin.db.Param.text(id),
        admin.db.Param.text(""),
        admin.db.Param.text(""),
        admin.db.Param.jsonb(b"{}"),
    ])?
    admin.db.query_row(mut db, stmt)?
}
```

### Patch 5: Create native/admin/p01_rbac/policies.blood

**File**: `examples/commerce/native/admin/p01_rbac/policies.blood` (new file)

**Structure**: Similar to `roles.blood`, implementing:
- `create(mut db, actor, body)` → calls `shop.p01_api_policies_create`
- `list(mut db, tenant, resource_filter, operation_filter)` → calls `shop.p01_api_policies_list`
- `get(mut db, tenant, id)` → calls `shop.p01_api_policies_get`
- `update(mut db, actor, id, body)` → calls `shop.p01_api_policies_update`
- `delete(mut db, actor, id)` → calls `shop.p01_api_policies_delete`

### Patch 6: Create native/admin/p01_rbac/role_policies.blood

**File**: `examples/commerce/native/admin/p01_rbac/role_policies.blood` (new file)

**Structure**: Implementing:
- `add(mut db, actor, role_id, body)` → calls `shop.p01_api_role_policies_add`
- `remove_one(mut db, actor, role_id, policy_id)` → calls `shop.p01_api_role_policy_remove_one`
- `remove_batch(mut db, actor, role_id, body)` → calls `shop.p01_api_role_policies_remove`

### Patch 7: Create native/admin/p01_rbac/role_users.blood

**File**: `examples/commerce/native/admin/p01_rbac/role_users.blood` (new file)

**Structure**: Implementing:
- `assign(mut db, actor, role_id, body)` → calls `shop.p01_api_role_users_assign`
- `unassign(mut db, actor, role_id, body)` → calls `shop.p01_api_role_users_unassign`

### Patch 8: Create native/admin/p01_rbac/role_assignments.blood

**File**: `examples/commerce/native/admin/p01_rbac/role_assignments.blood` (new file)

**Structure**: Implementing:
- `create(mut db, actor, role_id, body)` → calls `shop.p01_api_role_assignments_create`

### Patch 9: Create native/admin/p01_rbac/permissions.blood

**File**: `examples/commerce/native/admin/p01_rbac/permissions.blood` (new file)

**Structure**: Implementing:
- `me(mut db, actor, scope, scope_id)` → calls `shop.p01_api_me_permissions`
- `assignable_roles(mut db, actor, id_filter)` → calls `shop.p01_assignable_roles`
- `assignable_policies(mut db, actor, id_filter, limit, offset)` → calls `shop.p01_assignable_policies`

---

## Summary

**Total patches**: 10 (1 bug fix + 1 policy variant + 1 route registration + 1 dispatch + 6 handler modules)

**After applying all patches**:
- 107 PARTIAL declarations become reachable via HTTP
- 6 COVERED declarations remain unchanged (admin boolean behavior)
- 62 MISSING declarations still require: workflows, authorize middleware, permission cache, field filtering, invite token redaction, export column filtering, super admin bootstrap, API key role resolution

**SQL functions available** (after bug fix):
- `p01_sql_policy.sql`: 19 functions (schema, CRUD, permission resolution, role-policy attachment)
- `p01_sql_reads.sql`: 11 functions (list/detail projections, assignable introspection)
- `p01_sql_writes.sql`: 4 functions (role-user assignment, scoped assignments, single policy removal)
- `p01_sql_validate.sql`: 34 functions (input validation, existence checks, protection checks, authorization helpers) — **after bug fix**

**Total**: 68 SQL functions covering role/policy CRUD, permission resolution with wildcard expansion, assignable introspection, validation, and authorization helpers.
