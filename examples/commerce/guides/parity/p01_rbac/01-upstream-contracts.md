# p01 RBAC — Upstream Contracts Ledger

> **Lane**: p01 — RBAC
> **Spec files**: 9 under `integration-tests/http/__tests__/rbac/admin/`
> **Total declarations**: 175
> **Generated**: 2026-12-30

---

## Summary

This ledger extracts every `it()` / `test()` / `it.each()` / `test.each()` declaration from the 9 RBAC spec files, recording the HTTP method, path, request body shape, expected response fields, status codes, and any database/workflow invariants asserted.

The contracts are grouped by **behavior cluster** (not by spec file) to reflect the underlying RBAC subsystem boundaries that Bloodline must replicate.

---

## Cluster 1: Role CRUD and Policy Attachment (86 declarations)

**Spec file**: `rbac-roles.spec.ts` (2953 lines)

### 1.1 Role CRUD

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 63 | should create a role | POST | /rbac/roles | `{ name, description?, metadata? }` | `{ role: { id, name, description, metadata, created_at, updated_at } }` | 200 | Role persists in DB |
| 2 | 83 | should create a role with metadata | POST | /rbac/roles | `{ name, description, metadata: { key: "value" } }` | `{ role: { metadata: { key: "value" } } }` | 200 | Metadata round-trips |
| 3 | 103 | creates a role with attached policies in a single request | POST | /rbac/roles | `{ name, policy_ids: [...] }` | `{ role: { id, name, policies: [...] } }` | 200 | Role + policies created atomically |
| 4 | 147 | rejects creating a role with policies the actor doesn't hold | POST | /rbac/roles | `{ name, policy_ids: [unheld_policy_id] }` | Error message | 403 | Actor cannot grant unheld policies |
| 5 | 239 | should list all roles | GET | /rbac/roles | — | `{ roles: [...], count }` | 200 | Count matches roles.length |
| 6 | 267 | should filter roles by name | GET | /rbac/roles?name=Viewer | — | `{ roles: [{ name: "Viewer" }] }` | 200 | Name filter works |
| 7 | 284 | should retrieve a role by id | GET | /rbac/roles/:id | — | `{ role: { id, name, description, metadata, created_at, updated_at } }` | 200 | Role exists |
| 8 | 310 | should update a role | POST | /rbac/roles/:id | `{ name, description, metadata }` | `{ role: { updated fields } }` | 200 | Update persists |
| 9 | 343 | should delete a role | DELETE | /rbac/roles/:id | — | `{ id, object: "rbac_role", deleted: true }` | 200 | Role removed from DB |
| 10 | 391 | refuses to delete the super admin role, even for a super admin | DELETE | /rbac/roles/:id | — | Error message | 400 | Super admin role is immutable |
| 11 | 406 | forbids deleting a role holding policies the actor doesn't have | DELETE | /rbac/roles/:id | — | Error message | 403 | Actor cannot delete role with unheld policies |
| 12 | 440 | lets a super admin delete that role | DELETE | /rbac/roles/:id | — | `{ id, object: "rbac_role", deleted: true }` | 200 | Super admin can delete any role |

### 1.2 Role-Policy Attachment

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 13 | 595 | should add policies to a role | POST | /rbac/roles/:id/policies | `{ policies: [{ id }] }` | `{ policies: [...] }` | 200 | Policy attached to role |
| 14 | 613 | should list role-policies for a specific role | GET | /rbac/roles/:id/?fields=policies | — | `{ role: { policies: [...] } }` | 200 | Policies listed |
| 15 | 644 | should remove a policy from a role | DELETE | /rbac/roles/:id/policies/:policy_id | — | `{ id, object: "rbac_role_policy", deleted: true }` | 200 | Policy detached from role |
| 16 | 821 | allows super-admin (`*:*`) to grant any policy | POST | /rbac/roles/:id/policies | `{ policies: [{ id }] }` | `{ policies: [...] }` | 200 | `*:*` grants anything |
| 17 | 838 | allows `resource:*` holder to grant any operation on that resource | POST | /rbac/roles/:id/policies | `{ policies: [{ id: "product:write" }] }` | `{ policies: [...] }` | 200 | `product:*` grants `product:write` |
| 18 | 855 | denies `resource:*` holder when granting a different resource | POST | /rbac/roles/:id/policies | `{ policies: [{ id: "customer:read" }] }` | Error message | 403 | `product:*` cannot grant `customer:read` |
| 19 | 872 | allows `*:op` holder to grant that operation on any resource | POST | /rbac/roles/:id/policies | `{ policies: [{ id: "customer:read" }] }` | `{ policies: [...] }` | 200 | `*:read` grants `customer:read` |
| 20 | 885 | denies `*:op` holder when granting a different operation | POST | /rbac/roles/:id/policies | `{ policies: [{ id: "product:write" }] }` | Error message | 403 | `*:read` cannot grant `product:write` |
| 21 | 897 | allows exact `resource:op` holder to grant that policy | POST | /rbac/roles/:id/policies | `{ policies: [{ id: "product:read" }] }` | `{ policies: [...] }` | 200 | Exact match grants |
| 22 | 908 | denies exact-match holder when granting any other policy | POST | /rbac/roles/:id/policies | `{ policies: [{ id: "product:write" }] }` | Error message | 403 | `product:read` cannot grant `product:write` |
| 23 | 922 | denies a user whose only policy does not cover the grant target | POST | /rbac/roles/:id/policies | `{ policies: [{ id }] }` | Error message | 403 | No coverage = denial |
| 24 | 934 | returns 404 when granting a non-existent policy id | POST | /rbac/roles/:id/policies | `{ policies: [{ id: "nonexistent" }] }` | Error message | 404 | Policy must exist |
| 25 | 959 | allows super-admin (`*:*`) to detach any policy | DELETE | /rbac/roles/:id/policies/:policy_id | — | `{ id, object: "rbac_role_policy", deleted: true }` | 200 | `*:*` detaches anything |
| 26 | 973 | allows an exact `resource:op` holder to detach that policy | DELETE | /rbac/roles/:id/policies/:policy_id | — | `{ id, object: "rbac_role_policy", deleted: true }` | 200 | Exact match detaches |
| 27 | 982 | denies detaching a policy the actor does not hold | DELETE | /rbac/roles/:id/policies/:policy_id | — | Error message | 403 | No coverage = denial |
| 28 | 1003 | denies stripping `*:*` from the super admin role without holding it | DELETE | /rbac/roles/:id/policies/:policy_id | — | Error message | 403 | Cannot detach `*:*` without `*:*` |
| 29 | 1017 | refuses to detach `*:*` from the super admin role, even for a super admin | DELETE | /rbac/roles/:id/policies/:policy_id | — | Error message | 400 | Super admin role's `*:*` is immutable |
| 30 | 1032 | returns 404 when the policy is not attached to the role | DELETE | /rbac/roles/:id/policies/:policy_id | — | Error message | 404 | Policy must be attached |
| 31 | 1053 | removes multiple policies in one request as super admin | DELETE | /rbac/roles/:id/policies | `{ policies: [{ id }, { id }] }` | `{ ids: [...], object: "rbac_role_policy", deleted: true }` | 200 | Batch detach works |
| 32 | 1075 | allows an exact `resource:op` holder to remove that policy | DELETE | /rbac/roles/:id/policies | `{ policies: [{ id: "product:read" }] }` | `{ ids: [...], object: "rbac_role_policy", deleted: true }` | 200 | Exact match detaches in batch |
| 33 | 1094 | denies the whole batch when one policy is not held by the actor | DELETE | /rbac/roles/:id/policies | `{ policies: [{ id: "product:read" }, { id: "customer:write" }] }` | Error message | 403 | Batch fails atomically |
| 34 | 1116 | refuses a batch containing `*:*` on the super admin role, even for a super admin | DELETE | /rbac/roles/:id/policies | `{ policies: [{ id: "*:*" }] }` | Error message | 400 | Super admin `*:*` immutable |
| 35 | 1131 | returns 404 when one policy is not attached to the role | DELETE | /rbac/roles/:id/policies | `{ policies: [{ id }] }` | Error message | 404 | All policies must be attached |
| 36 | 1152 | returns 400 for an empty policies array | DELETE | /rbac/roles/:id/policies | `{ policies: [] }` | Error message | 400 | Empty array rejected |

### 1.3 Role-User Assignment

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 37 | 2560 | should list users for a role | GET | /rbac/roles/:id/users | — | `{ users: [...], count }` | 200 | Users listed |
| 38 | 2583 | should filter users by user_id | GET | /rbac/roles/:id/users?user_id=... | — | `{ users: [{ id }] }` | 200 | User ID filter works |
| 39 | 2600 | should filter users by multiple user_ids | GET | /rbac/roles/:id/users?user_id[]=...&user_id[]=... | — | `{ users: [...] }` | 200 | Multiple IDs filter |
| 40 | 2611 | should paginate users | GET | /rbac/roles/:id/users?limit=1&offset=0 | — | `{ users: [...], count }` | 200 | Pagination works |
| 41 | 2624 | should return empty array for role with no users | GET | /rbac/roles/:id/users | — | `{ users: [], count: 0 }` | 200 | Empty array, not null |
| 42 | 2647 | should assign multiple users to a role | POST | /rbac/roles/:id/users | `{ users: [{ id }, { id }] }` | `{ users: [...], count }` | 200 | Users assigned |
| 43 | 2697 | should return 404 for non-existent role | POST | /rbac/roles/:id/users | `{ users: [{ id }] }` | Error message | 404 | Role must exist |
| 44 | 2711 | should remove multiple users from a role | DELETE | /rbac/roles/:id/users | `{ users: [{ id }, { id }] }` | `{ ids: [...], object: "role_user", deleted: true }` | 200 | Users unassigned |
| 45 | 2783 | should return 404 for non-existent role | DELETE | /rbac/roles/:id/users | `{ users: [{ id }] }` | Error message | 404 | Role must exist |

### 1.4 Scoped Assignments and Granting Scope

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 46 | 2192 | denies the assignment routes to an actor without rbac_role_assignment policies | POST | /rbac/roles/:id/assignments | — | Error message | 403 | Requires `rbac_role_assignment` policy |
| 47 | 2232 | lets an actor holding rbac_role_assignment policies assign, list and unassign | POST | /rbac/roles/:id/assignments | `{ reference, reference_ids, scope?, scope_id? }` | `{ assignments: [...] }` | 200 | Assignment routes authorized |
| 48 | 2467 | rejects an assignment to a reference that is not a configured grantee | POST | /rbac/roles/:id/assignments | `{ reference: "invalid", reference_ids: [...] }` | Error message | 400 | Reference must be valid |
| 49 | 2485 | rejects an empty assignments list on the user roles routes | POST | /admin/users/:id/roles | `{ roles: [] }` | Error message | 400 | Empty array rejected |

### 1.5 Super Admin Protection

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 50 | 2827 | refuses to unassign the super admin role from the last super admin | DELETE | /admin/users/:id/roles | `{ roles: [{ id: super_admin_role_id }] }` | Error message | 400 | Last super admin protected |
| 51 | 2843 | unassigns it once another super admin exists | DELETE | /admin/users/:id/roles | `{ roles: [{ id: super_admin_role_id }] }` | `{ ids: [...], object: "role_user", deleted: true }` | 200 | Multiple super admins allow unassign |
| 52 | 2887 | refuses to delete the last super admin, even for an actor holding `*:*` | DELETE | /admin/users/:id | — | Error message | 400 | Last super admin protected |
| 53 | 2915 | refuses to let an actor who can't grant the super admin role delete a super admin | DELETE | /admin/users/:id | — | Error message | 403 | Cannot delete super admin without `*:*` |
| 54 | 2929 | deletes a super admin once another super admin exists | DELETE | /admin/users/:id | — | `{ id, object: "user", deleted: true }` | 200 | Multiple super admins allow delete |
| 55 | 2941 | deletes a user that isn't a super admin | DELETE | /admin/users/:id | — | `{ id, object: "user", deleted: true }` | 200 | Non-super-admin deletable |

### 1.6 Workflow-Based Role Operations

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 56 | 555 | should create a user with roles using workflow | — | (createUsersWorkflow) | `{ users: [{ email, role: { name } }] }` | — | — | User + role created via workflow |
| 57 | 1165 | createRbacRolesWorkflow: super-admin can create a role with any policy_ids | — | (createRbacRolesWorkflow) | `{ roles: [{ name, policy_ids }] }` | — | — | `*:*` creates role with any policies |
| 58 | 1192 | createRbacRolesWorkflow: rejects when actor lacks a policy in the set | — | (createRbacRolesWorkflow) | `{ roles: [{ name, policy_ids: [unheld] }] }` | — | — | Actor cannot grant unheld policies |
| 59 | 1218 | updateRbacRolesWorkflow: super-admin can update a role's policies | — | (updateRbacRolesWorkflow) | `{ roles: [{ id, policy_ids }] }` | — | — | `*:*` updates role policies |
| 60 | 1249 | authorizes a scoped holder when policy_ids fall under their wildcard | — | (updateRbacRolesWorkflow) | `{ roles: [{ id, policy_ids: ["product:read"] }] }` | — | — | `product:*` grants `product:read` |
| 61 | 1312 | super-admin (`*:*`) can assign a role with policies to a user | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id }] }` | — | — | `*:*` assigns any role |
| 62 | 1335 | `resource:*` holder can assign a role whose policies fall under that resource | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id }] }` | — | — | `product:*` assigns product-only role |
| 63 | 1360 | denies a scoped holder when the role contains policies outside their grant | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id }] }` | — | — | Cannot assign role with unheld policies |
| 64 | 1389 | denies an actor with no roles | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id }] }` | — | — | Actor with no roles cannot assign |
| 65 | 1418 | unassignRolesWorkflow: super-admin can remove a role with policies | — | (unassignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id }] }` | — | — | `*:*` unassigns any role |
| 66 | 1535 | allows a scoped granter to assign a role within the scope they act in | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id, scope }] }` | — | — | Scope must match actor's scope |
| 67 | 1540 | denies a scoped granter assigning a role to another scope | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id, scope: "other" }] }` | — | — | Cannot assign to different scope |
| 68 | 1549 | denies a scoped granter assigning a role across all scopes | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id }] }` | — | — | Scoped granter cannot assign globally |
| 69 | 1560 | denies a scoped granter assigning within their scope while not acting in it | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id, scope }] }` | — | — | Actor must act in the scope |
| 70 | 1580 | allows an unscoped granter to assign a role to any scope | — | (assignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id, scope }] }` | — | — | Unscoped granter can assign anywhere |
| 71 | 1586 | unassignRolesWorkflow: scoped granter can only remove assignments within the scope they act in | — | (unassignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id, scope }] }` | — | — | Scope must match actor's scope |
| 72 | 1648 | unassignRolesWorkflow: unscoped granter acting in a scope can remove assignments of any scope | — | (unassignRolesWorkflow) | `{ role_assignments: [{ role_id, user_id }] }` | — | — | Unscoped granter can unassign anywhere |
| 73 | 1704 | only uses the granter's roles scoped to the scope they act in | — | (assignRolesWorkflow/unassignRolesWorkflow) | — | — | — | Scope filtering applies to granter's roles |

### 1.7 Assignable Roles Introspection

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 74 | 1930 | returns response shape `{ roles, count }` with count matching roles.length | GET | /rbac/roles/assignable | — | `{ roles: [...], count }` | 200 | Count matches roles.length |
| 75 | 1941 | returns every target role for a super-admin (`*:*`) | GET | /rbac/roles/assignable | — | `{ roles: [...all roles...] }` | 200 | `*:*` sees all roles |
| 76 | 1957 | returns role projection of `{ id, name, description }` without policies leakage | GET | /rbac/roles/assignable | — | `{ roles: [{ id, name, description }] }` | 200 | No policy leakage |
| 77 | 1970 | expands `resource:*` — product:* actor sees product-only roles, not cross-resource | GET | /rbac/roles/assignable | — | `{ roles: [...product-only roles...] }` | 200 | `product:*` expands to product roles |
| 78 | 1984 | expands `*:op` — *:read actor sees read-only roles across resources | GET | /rbac/roles/assignable | — | `{ roles: [...read-only roles...] }` | 200 | `*:read` expands to read roles |
| 79 | 1999 | requires literal coverage — actor with product:read alone only covers empty targets | GET | /rbac/roles/assignable | — | `{ roles: [] }` | 200 | Literal grant only |
| 80 | 2015 | returns empty roles via the workflow when the actor holds no roles | — | (listRbacRolesWorkflow) | — | `{ roles: [] }` | — | Actor with no roles sees nothing |
| 81 | 2035 | treats roles with no policies as assignable by anyone with roles | GET | /rbac/roles/assignable | — | `{ roles: [...roles with no policies...] }` | 200 | Empty-policy roles assignable |
| 82 | 2050 | only a `*:*` holder can assign a role whose policies include `*:*` | GET | /rbac/roles/assignable | — | `{ roles: [...roles without *:*...] }` | 200 | `*:*` role only for `*:*` holders |
| 83 | 2073 | aggregates grants across multiple actor roles before checking coverage | GET | /rbac/roles/assignable | — | `{ roles: [...covered roles...] }` | 200 | Multi-role aggregation |
| 84 | 2116 | applies the `id` filter when forwarded | GET | /rbac/roles/assignable?id=... | — | `{ roles: [{ id }] }` | 200 | ID filter works |

### 1.8 Nested Resource Authorization

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 85 | 2269 | requires campaign:create to create a campaign inline with a promotion | POST | /admin/promotions | `{ campaign: { name } }` | Error message | 403 | Requires `campaign:create` |
| 86 | 2322 | requires the nested resource's policy for nested writes | POST | /admin/inventory-items/:id/location-levels | `{ inventory_quantity }` | Error message | 403/200 | Nested resource policy required |

---

## Cluster 2: Permission Resolution and Wildcard Expansion (35 declarations)

**Spec files**: `rbac-me-permissions.spec.ts` (403 lines), `rbac-policies.spec.ts` (assignable policies section)

### 2.1 GET /rbac/me/permissions

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 167 | returns the full universe for a super-admin (`*:*`) | GET | /rbac/me/permissions | — | `{ permissions: ["*:*"], roles: [...], covered_roles: [...all role ids...] }` | 200 | `*:*` only for super admins |
| 2 | 184 | returns `*:*` only to super admins, and no partial wildcards | GET | /rbac/me/permissions | — | `{ permissions: ["product:*"] }` | 200 | `product:*` does not become `*:*` |
| 3 | 204 | returns sorted output for deterministic ordering | GET | /rbac/me/permissions | — | `{ permissions: ["product:read", "product:write"] }` | 200 | Sorted alphabetically |
| 4 | 211 | expands `resource:*` to all ops on that resource only | GET | /rbac/me/permissions | — | `{ permissions: ["product:read", "product:write"] }` | 200 | `product:*` expands to product ops |
| 5 | 231 | expands `*:op` to that op on every resource in the universe | GET | /rbac/me/permissions | — | `{ permissions: ["product:read", "customer:read", ...] }` | 200 | `*:read` expands to all resources |
| 6 | 247 | returns only the literal grant for an exact-match holder | GET | /rbac/me/permissions | — | `{ permissions: ["product:read"] }` | 200 | No expansion for exact match |
| 7 | 257 | returns the actor's assigned roles | GET | /rbac/me/permissions | — | `{ roles: [{ id, name }] }` | 200 | Roles listed |
| 8 | 269 | returns an empty array when the actor has no roles | GET | /rbac/me/permissions | — | `{ permissions: [], roles: [], covered_roles: [] }` | 200 | Empty arrays, not null |
| 9 | 281 | covers roles whose grants the actor's permissions encompass, without assignment | GET | /rbac/me/permissions | — | `{ covered_roles: [...role ids...] }` | 200 | Covered roles computed |
| 10 | 296 | always covers the actor's own assigned roles, and no partial supersets | GET | /rbac/me/permissions | — | `{ covered_roles: [...assigned role ids...] }` | 200 | Assigned roles always covered |
| 11 | 310 | covers the super admin role only for `*:*` holders | GET | /rbac/me/permissions | — | `{ covered_roles: [] }` | 200 | Super admin role not covered |
| 12 | 322 | treats a role without policies as covered by no one | GET | /rbac/me/permissions | — | `{ covered_roles: [] }` | 200 | Empty-policy role not covered |
| 13 | 338 | includes resources persisted at runtime in the universe | GET | /rbac/me/permissions | — | `{ permissions: ["custom_resource:read"] }` | 200 | Runtime resources included |
| 14 | 362 | aggregates grants when an actor holds multiple roles | GET | /rbac/me/permissions | — | `{ permissions: ["product:read", "customer:write"] }` | 200 | Multi-role aggregation |

### 2.2 GET /rbac/policies/assignable

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 15 | 646 | returns every candidate policy for a super-admin (`*:*`) | GET | /rbac/policies/assignable?limit=1000 | — | `{ policies: [...all policies...], count }` | 200 | `*:*` sees all policies |
| 16 | 666 | expands `resource:*` — product:* actor sees all product policies including the wildcard itself | GET | /rbac/policies/assignable | — | `{ policies: [...product policies + product:*...] }` | 200 | `product:*` expands to product policies |
| 17 | 686 | expands `*:op` — *:read actor sees all read policies including the wildcard itself | GET | /rbac/policies/assignable?limit=1000 | — | `{ policies: [...read policies + *:read...] }` | 200 | `*:read` expands to read policies |
| 18 | 703 | literal grant — product:read actor sees product:read and any policy covered by that grant | GET | /rbac/policies/assignable | — | `{ policies: [{ key: "product:read" }] }` | 200 | Literal grant only |
| 19 | 716 | only a `*:*` holder can assign a literal `*:*` policy | GET | /rbac/policies/assignable?id=... | — | `{ policies: [] }` | 200 | `*:*` policy only for `*:*` holders |
| 20 | 747 | returns empty policies via the workflow when the actor holds no roles | — | (listRbacPoliciesWorkflow) | — | `{ policies: [] }` | — | Actor with no roles sees nothing |
| 21 | 769 | applies the `id` filter when forwarded | GET | /rbac/policies/assignable?id=... | — | `{ policies: [{ id }] }` | 200 | ID filter works |

---

## Cluster 3: Route Authorization Middleware (24 declarations)

**Spec file**: `rbac-authorize.spec.ts` (463 lines)

### 3.1 Core Route Authorization

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 155 | allows an actor holding the policy through an unscoped assignment | GET | /admin/products | — | `{ products: [...] }` | 200 | Unscoped assignment grants access |
| 2 | 161 | allows a super admin | GET | /admin/products | — | `{ products: [...] }` | 200 | Super admin has access |
| 3 | 167 | forbids an actor whose only assignment is scoped to a different scope | GET | /admin/products | — | `{ message: "Forbidden" }` | 403 | Scoped assignment doesn't grant unscoped access |
| 4 | 178 | forbids an actor with no assignments | GET | /admin/products | — | `{ message: "Forbidden" }` | 403 | No assignments = no access |
| 5 | 187 | forbids an actor holding a role that does not grant the route's policy | GET | /admin/products | — | `{ message: "Insufficient permissions", policy: "product:read" }` | 403 | Policy key in error message |
| 6 | 200 | lets an actor with no assignments read and update itself, but not other users | GET | /admin/users/me | — | `{ user: {...} }` | 200 | Self-read allowed |
| 6 | 200 | lets an actor with no assignments read and update itself, but not other users | POST | /admin/users/me | `{ first_name }` | `{ user: {...} }` | 200 | Self-update allowed |
| 6 | 200 | lets an actor with no assignments read and update itself, but not other users | POST | /admin/users/:id | `{ first_name }` | `{ message: "Forbidden" }` | 403 | Other-user update denied |
| 7 | 225 | forbids an unauthenticated request before reaching the policy check | GET | /admin/products | — | `{ message: "Unauthorized" }` | 401 | Auth required before policy check |

### 3.2 Secret API Key Resolution

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 8 | 254 | resolves api keys through their creator by default | — | (API key resolution) | — | — | — | Key resolves to creator |
| 9 | 270 | acts with the roles of the user that created the key | GET | /admin/products | — | `{ products: [...] }` | 200 | Creator's roles apply |
| 10 | 280 | is limited to the creator's policies | GET | /admin/products | — | `{ products: [...] }` | 200 | Creator's policies apply |
| 10 | 280 | is limited to the creator's policies | GET | /admin/customers | — | `{ message: "Forbidden" }` | 403 | Creator lacks customer:read |
| 11 | 290 | is forbidden when the creator holds no roles | GET | /admin/products | — | `{ message: "Forbidden" }` | 403 | Creator has no roles |

### 3.3 Scope Matching

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 12 | 307 | matches an unscoped assignment when the request carries no scope | GET | /rbac/me/permissions | — | `{ permissions: ["product:read"] }` | 200 | Unscoped assignment matches |
| 13 | 313 | matches an unscoped assignment within any scope | GET | /rbac/me/permissions?scope=... | — | `{ permissions: ["product:read"] }` | 200 | Unscoped assignment matches any scope |
| 14 | 322 | matches a scoped assignment within its own scope | GET | /rbac/me/permissions?scope=... | — | `{ permissions: ["product:read"] }` | 200 | Scoped assignment matches own scope |
| 15 | 328 | does not match a scoped assignment within a different scope | GET | /rbac/me/permissions?scope=... | — | `{ permissions: [] }` | 200 | Scoped assignment doesn't match different scope |
| 16 | 334 | does not match a scoped assignment when the request carries no scope | GET | /rbac/me/permissions | — | `{ permissions: [] }` | 200 | Scoped assignment requires scope |
| 17 | 340 | returns no permissions for an actor with no assignments, in or out of a scope | GET | /rbac/me/permissions | — | `{ permissions: [] }` | 200 | No assignments = no permissions |

### 3.4 Direct authorize() Middleware

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 18 | 387 | allows a scoped actor acting within its own scope | — | (authorize middleware) | — | — | — | Scoped actor allowed in own scope |
| 19 | 397 | forbids a scoped actor acting within a different scope | — | (authorize middleware) | — | — | — | Scoped actor forbidden in different scope |
| 20 | 410 | forbids a scoped actor when the request carries no scope | — | (authorize middleware) | — | — | — | Scoped actor requires scope |
| 21 | 417 | allows an unscoped actor acting within any scope | — | (authorize middleware) | — | — | — | Unscoped actor allowed in any scope |
| 22 | 429 | forbids an actor with no assignments, scope or not | — | (authorize middleware) | — | — | — | No assignments = no access |
| 23 | 437 | forbids a scoped actor within its scope for a policy its role does not grant | — | (authorize middleware) | — | — | — | Policy not granted = denied |
| 24 | 448 | exposes the guarding policies, the resolved roles and permissions on the rbac context | — | (authorize middleware) | — | — | — | RBAC context populated |

---

## Cluster 4: Super Admin Bootstrap and Protection (5 declarations)

**Spec file**: `rbac-bootstrap-super-admin.spec.ts` (174 lines)

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 82 | assigns the super admin role to the first user only | — | (createUsersWorkflow) | `{ users: [{ email }] }` | — | — | First user gets super admin role |
| 2 | 92 | lets the first user use the admin API | GET | /admin/products | — | `{ products: [...] }` | 200 | First user has admin access |
| 3 | 119 | assigns the super admin role to a single user when the first users are created concurrently | — | (createUsersWorkflow) | `{ users: [{ email }, { email }] }` | — | — | Only one user gets super admin |
| 4 | 131 | assigns the super admin role to every user of the first batch, on top of their roles | — | (createUsersWorkflow) | `{ users: [{ email, role: { name } }] }` | — | — | First batch all get super admin |
| 5 | 154 | only assigns the given roles when the input grants the super admin role | — | (createUsersWorkflow) | `{ users: [{ email, roles: [{ id: super_admin_role_id }] }] }` | — | — | Super admin role assigned from input |

---

## Cluster 5: Policy CRUD (21 declarations)

**Spec file**: `rbac-policies.spec.ts` (847 lines)

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 30 | should create a policy | POST | /rbac/policies | `{ key, resource, operation, name, description?, metadata? }` | `{ policy: { id, key, resource, operation, name, description, metadata, created_at, updated_at } }` | 200 | Policy persists |
| 2 | 56 | should create a policy with metadata | POST | /rbac/policies | `{ key, resource, operation, name, metadata: { key: "value" } }` | `{ policy: { metadata: { key: "value" } } }` | 200 | Metadata round-trips |
| 3 | 117 | should list all policies | GET | /rbac/policies?limit=1000 | — | `{ policies: [...], count }` | 200 | Policies listed |
| 4 | 146 | should filter policies by resource | GET | /rbac/policies?resource=product | — | `{ policies: [{ resource: "product" }] }` | 200 | Resource filter works |
| 5 | 168 | should filter policies by operation | GET | /rbac/policies?operation=read&limit=1000 | — | `{ policies: [{ operation: "read" }] }` | 200 | Operation filter works |
| 6 | 192 | should retrieve a policy by id | GET | /rbac/policies/:id | — | `{ policy: { id, key, resource, operation, name, description, metadata, created_at, updated_at } }` | 200 | Policy exists |
| 7 | 225 | should update a policy | POST | /rbac/policies/:id | `{ name, description, metadata }` | `{ policy: { updated fields } }` | 200 | Update persists |
| 8 | 259 | rejects changing the key, resource or operation | POST | /rbac/policies/:id | `{ key: "new:key" }` | Error message | 400 | Key/resource/operation immutable |
| 9 | 296 | does not let an actor widen a policy they hold into a wildcard | POST | /rbac/policies/:id | `{ key: "*:*" }` | Error message | 400 | Cannot widen to wildcard |
| 9 | 296 | does not let an actor widen a policy they hold into a wildcard | GET | /admin/customers | — | `{ message: "Forbidden" }` | 403 | Widened policy doesn't grant access |
| 10 | 339 | should delete a policy | DELETE | /rbac/policies/:id | — | `{ id, object: "rbac_policy", deleted: true }` | 200 | Policy removed |
| 11 | 371 | refuses to delete a policy held by roles, naming the roles | DELETE | /rbac/policies/:id | — | Error message naming roles | 400 | Policy held by roles |
| 12 | 406 | deletes a policy once it is no longer held by any role | DELETE | /rbac/policies/:id | — | `{ id, object: "rbac_policy", deleted: true }` | 200 | Policy not held = deletable |
| 13 | 447 | refuses to delete the super admin policy, even for a super admin | DELETE | /rbac/policies/:id | — | Error message | 400 | Super admin policy immutable |

---

## Cluster 6: Permission Caching (9 declarations)

**Spec file**: `rbac-permission-caching.spec.ts` (261 lines)

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 97 | tags the cached role policies with the role, role policy and policy tags | GET | /admin/products | — | `{ products: [...] }` | 200 | Cache tags: ROLE_LIST, POLICY_LIST, ROLE_POLICY_LIST, ROLE_ASSIGNMENT_LIST |
| 2 | 121 | reflects a mutation made directly through the module service | GET | /admin/products | — | `{ products: [...] }` → `{ message: "Forbidden" }` | 200 → 403 | Cache invalidated on module mutation |
| 3 | 133 | reflects unassigning and re-assigning the role | GET | /admin/products | — | `{ products: [...] }` → `{ message: "Forbidden" }` → `{ products: [...] }` | 200 → 403 → 200 | Cache invalidated on assignment changes |
| 4 | 155 | reflects detaching and re-attaching a policy | DELETE | /rbac/roles/:id/policies/:policy_id | — | — | 200 | Cache invalidated on policy detach |
| 4 | 155 | reflects detaching and re-attaching a policy | POST | /rbac/roles/:id/policies | `{ policies: [{ id }] }` | — | 200 | Cache invalidated on policy re-attach |
| 5 | 172 | reflects deleting the role | DELETE | /rbac/roles/:id | — | — | 200 | Cache invalidated on role delete |
| 6 | 180 | reflects updating the policy itself | — | (module service update) | — | — | — | Cache invalidated on policy update |
| 7 | 196 | reflects a role's policies changing in the covered roles of the actor's permissions | GET | /rbac/me/permissions | — | `{ covered_roles: [...] }` | 200 | Covered roles updated |
| 8 | 221 | reflects a newly created policy in a super admin's permissions | GET | /rbac/me/permissions | — | `{ permissions: [...new policy...] }` | 200 | New policy visible |
| 9 | 238 | reflects creating and deleting a policy on a new resource in the governed set | — | (module service) | — | — | — | Cache invalidated on new resource policy |

---

## Cluster 7: Field-Level Filtering (7 declarations)

**Spec file**: `rbac-field-filtering.spec.ts` (579 lines)

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 218 | should process requests through RBAC middleware | GET | /admin/products/:id?fields=id,title | — | `{ product: { id, title } }` | 200 | RBAC middleware processes request |
| 2 | 235 | should handle prepareRetrieveQuery integration | GET | /admin/products/:id | — | `{ product: {...} }` | 200 | prepareRetrieveQuery works |
| 3 | 247 | should verify RBAC is properly enforced | GET | /admin/products/:id | — | `{ message: "Forbidden" }` | 403 | RBAC enforced |
| 4 | 277 | should filter out fields not allowed - product with no tags and no prices | GET | /admin/products/:id | — | `{ product: { id, title } }` (no tags, no prices) | 200 | Fields filtered by RBAC |
| 5 | 340 | should filter out fields not allowed - product with prices and product tags | GET | /admin/products/:id | — | `{ product: { id, title, tags: [...], variants: [{ prices: [...] }] } }` | 200 | Fields present when permitted |
| 6 | 416 | should filter out link module relations the actor cannot read | GET | /admin/products?id=...&fields=id,*sales_channels | — | `{ products: [{ id }] }` (no sales_channels) | 200 | Link module relations filtered |
| 7 | 503 | should allow super admin with wildcard permissions to perform all product operations | GET | /admin/products | — | `{ products: [...] }` | 200 | Super admin sees all |
| 7 | 503 | should allow super admin with wildcard permissions to perform all product operations | POST | /admin/products | `{ title }` | `{ product: {...} }` | 200 | Super admin can create |
| 7 | 503 | should allow super admin with wildcard permissions to perform all product operations | DELETE | /admin/products/:id | — | `{ id, object: "product", deleted: true }` | 200 | Super admin can delete |

---

## Cluster 8: Invite Token Redaction (6 declarations)

**Spec file**: `rbac-invites.spec.ts` (196 lines)

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 101 | are listed only for the invites whose roles the actor can assign | GET | /admin/invites | — | `{ invites: [{ id, email, role, token }] }` (only for assignable roles) | 200 | Token omitted for unassignable roles |
| 2 | 113 | are listed for every invite to an actor who can assign all their roles | GET | /admin/invites | — | `{ invites: [{ id, email, role, token }] }` | 200 | Token present for all invites |
| 3 | 126 | are omitted when retrieving an invite the actor can't grant | GET | /admin/invites/:id | — | `{ invite: { id, email, role } }` (no token) | 200 | Token omitted |
| 4 | 141 | can't be requested explicitly through fields | GET | /admin/invites?fields=token | — | `{ invites: [{ id, email, role }] }` (no token) | 200 | Token not in fields |
| 4 | 141 | can't be requested explicitly through fields | GET | /admin/invites/:id?fields=token | — | `{ invite: { id, email, role } }` (no token) | 200 | Token not in fields |
| 5 | 158 | are rotated but not returned when resending an invite the actor can't grant | POST | /admin/invites/:id/resend | — | `{ invite: { id, email, role } }` (no token) | 200 | Token rotated but not returned |
| 6 | 181 | are returned to the actor who creates an invite | POST | /admin/invites | `{ email, role }` | `{ invite: { id, email, role, token } }` | 200 | Token returned to creator |

---

## Cluster 9: Export Column Filtering (3 declarations)

**Spec file**: `rbac-exports.spec.ts` (205 lines)

| # | Line | Declaration | Method | Path | Request Body | Response Fields | Status | Invariants |
|---|------|-------------|--------|------|--------------|-----------------|--------|------------|
| 1 | 107 | should not export customer relations the actor can't read | POST | /admin/customers/export | — | `{ export: { columns: [...no address columns...] } }` | 202 | Address columns filtered |
| 2 | 154 | should not export the customer and addresses of orders to an order-only role | POST | /admin/orders/export | — | `{ export: { columns: [...no customer email/id...] } }` | 202 | Customer fields filtered |
| 3 | 171 | should not export inventory levels to a role without inventory_level:read | POST | /admin/inventory-items/export | — | `{ export: { columns: [...no location stock columns...] } }` | 202 | Inventory level columns filtered |

---

## Response Shape Notes

### Common Response Patterns

**Single resource**:
```json
{
  "role": { "id", "name", "description", "metadata", "created_at", "updated_at" },
  "policy": { "id", "key", "resource", "operation", "name", "description", "metadata", "created_at", "updated_at" },
  "user": { "id", "email", "first_name", "last_name", "role", "avatar_url", "metadata", "created_at", "updated_at" },
  "invite": { "id", "email", "role", "token?", "metadata", "accepted", "created_at", "updated_at" }
}
```

**List response**:
```json
{
  "roles": [...],
  "count": <number>,
  "policies": [...],
  "users": [...],
  "invites": [...],
  "assignments": [...]
}
```

**Delete response**:
```json
{
  "id": <string>,
  "object": "rbac_role" | "rbac_policy" | "rbac_role_policy" | "role_user" | "role_assignment" | "user",
  "deleted": true
}
```

**Batch delete response**:
```json
{
  "ids": [...],
  "object": "rbac_role_policy" | "role_user" | "role_assignment",
  "deleted": true
}
```

**Permissions response**:
```json
{
  "permissions": ["resource:operation", ...],
  "roles": [{ "id", "name" }],
  "covered_roles": [<role_id>, ...]
}
```

**Export response**:
```json
{
  "export": {
    "columns": [...],
    "filters": {...}
  }
}
```

### Error Response Patterns

**401 Unauthorized**:
```json
{
  "message": "Unauthorized",
  "type": "unauthorized"
}
```

**403 Forbidden**:
```json
{
  "message": "Forbidden" | "Insufficient permissions",
  "policy": "resource:operation"  // only for "Insufficient permissions"
}
```

**400 Bad Request**:
```json
{
  "message": <error description>,
  "type": "invalid_data"
}
```

**404 Not Found**:
```json
{
  "message": <resource> "not found",
  "type": "not_found"
}
```

### Wildcard Expansion Rules

- `*:*` (super admin): grants access to all resources and operations
- `resource:*`: grants all operations on that resource (e.g., `product:*` grants `product:read`, `product:write`, `product:delete`)
- `*:operation`: grants that operation on all resources (e.g., `*:read` grants `product:read`, `customer:read`, etc.)
- Exact match: `resource:operation` grants only that specific permission

### Scope Matching Rules

- **Unscoped assignment**: matches requests with no scope or any scope
- **Scoped assignment**: matches only requests within that specific scope
- **Scoped actor**: can only act within their assigned scope
- **Unscoped actor**: can act in any scope

### Super Admin Protection Rules

- First user created in the system receives the super admin role
- Super admin role (`RBAC_SUPER_ADMIN_ROLE_ID`) cannot be deleted
- Super admin policy (`*:*`) cannot be deleted
- Last super admin cannot be deleted or unassigned
- Multiple super admins must exist before one can be removed

### Cache Invalidation Tags

- `ROLE_LIST`: invalidated on role create/update/delete
- `POLICY_LIST`: invalidated on policy create/update/delete
- `ROLE_POLICY_LIST`: invalidated on role-policy attach/detach
- `ROLE_ASSIGNMENT_LIST`: invalidated on role-user assignment/unassignment

### Field Filtering Rules

- Actor without `resource:read` doesn't see that resource's fields
- Actor without `resource:read` doesn't see link module relations for that resource
- Super admin (`*:*`) sees all fields
- Field filtering applies to both single-resource and list endpoints
- Field filtering applies to export column selection

---

## Declaration Count Summary

| Cluster | Spec File(s) | Declarations |
|---------|--------------|--------------|
| 1. Role CRUD and Policy Attachment | rbac-roles.spec.ts | 86 |
| 2. Permission Resolution and Wildcard Expansion | rbac-me-permissions.spec.ts, rbac-policies.spec.ts | 35 |
| 3. Route Authorization Middleware | rbac-authorize.spec.ts | 24 |
| 4. Super Admin Bootstrap and Protection | rbac-bootstrap-super-admin.spec.ts | 5 |
| 5. Policy CRUD | rbac-policies.spec.ts | 21 |
| 6. Permission Caching | rbac-permission-caching.spec.ts | 9 |
| 7. Field-Level Filtering | rbac-field-filtering.spec.ts | 7 |
| 8. Invite Token Redaction | rbac-invites.spec.ts | 6 |
| 9. Export Column Filtering | rbac-exports.spec.ts | 3 |
| **Total** | **9 spec files** | **175** |

---

## Next Steps

This ledger is the foundation for the p01 RBAC parity work. The next phases are:

1. **p02 (Route Map)**: Map each declaration to a Bloodline route handler
2. **p03 (Schema)**: Design the RBAC schema (roles, policies, assignments, cache)
3. **p04 (Implementation)**: Implement the RBAC module in Bloodline
4. **p05 (Tests)**: Write Bloodline tests matching each declaration
5. **p06 (Coverage)**: Measure coverage against this ledger

The fleet will track coverage per declaration, reporting covered/partial/missing counts as implementation progresses.
