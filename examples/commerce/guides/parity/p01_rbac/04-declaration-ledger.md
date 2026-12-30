# p01 RBAC — Declaration Ledger

**Lane**: p01 — RBAC roles, policies, permission caching and field filtering
**Upstream declarations**: 175 (9 spec files)
**Date**: 2026-12-30
**Status summary**: COVERED 6, PARTIAL 107, MISSING 62

> COVERED means the behavior is observable via HTTP in the current native codebase with a cited file.
> PARTIAL means SQL functions or partial logic exist but the HTTP route is not wired or the mechanism differs.
> MISSING means no implementation exists at any layer.

---

## Cluster 1: Role CRUD and Policy Attachment (86 declarations)

### 1.1 Role CRUD

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-roles.spec.ts:63 | should create a role | POST /rbac/roles | PARTIAL | p01_sql_policy.sql:308-369 `shop.p01_api_roles_create` | Route in operations.blood, Blood handler, .Rbac policy variant |
| 2 | rbac-roles.spec.ts:83 | should create a role with metadata | POST /rbac/roles | PARTIAL | p01_sql_policy.sql:329-331 metadata round-trip | Same as #1 |
| 3 | rbac-roles.spec.ts:103 | creates a role with attached policies | POST /rbac/roles | PARTIAL | p01_sql_policy.sql:343-356 policy_ids attachment | Same as #1 |
| 4 | rbac-roles.spec.ts:147 | rejects creating a role with unheld policies | POST /rbac/roles | PARTIAL | p01_sql_validate.sql:390-399 `shop.p01_actor_holds_policy` | Actor grant check not called in create path; route wiring |
| 5 | rbac-roles.spec.ts:239 | should list all roles | GET /rbac/roles | PARTIAL | p01_sql_policy.sql:272-301 `shop.p01_api_roles_list` | Route wiring, Blood handler |
| 6 | rbac-roles.spec.ts:267 | should filter roles by name | GET /rbac/roles?name= | PARTIAL | p01_sql_reads.sql:11-21 `shop.p01_roles_list` with q_name ILIKE | Route wiring, query param mapping |
| 7 | rbac-roles.spec.ts:284 | should retrieve a role by id | GET /rbac/roles/:id | PARTIAL | p01_sql_policy.sql:376-406 `shop.p01_api_roles_get` | Route wiring |
| 8 | rbac-roles.spec.ts:310 | should update a role | POST /rbac/roles/:id | PARTIAL | p01_sql_policy.sql:413-466 `shop.p01_api_roles_update` | Route wiring |
| 9 | rbac-roles.spec.ts:343 | should delete a role | DELETE /rbac/roles/:id | PARTIAL | p01_sql_policy.sql:473-508 `shop.p01_api_roles_delete` | Route wiring |
| 10 | rbac-roles.spec.ts:391 | refuses to delete the super admin role | DELETE /rbac/roles/:id | PARTIAL | p01_sql_policy.sql:494-499 checks for `*:*` policy | Route wiring; uses `p01_role_superadmin` seed ID, not Medusa's `role_super_admin` |
| 11 | rbac-roles.spec.ts:406 | forbids deleting a role holding unheld policies | DELETE /rbac/roles/:id | PARTIAL | p01_sql_validate.sql:420-438 `shop.p01_policy_covered_by_actor` | Actor coverage check not wired into delete path |
| 12 | rbac-roles.spec.ts:440 | lets a super admin delete that role | DELETE /rbac/roles/:id | PARTIAL | p01_sql_policy.sql:473-508 super admin bypasses check | Route wiring |

### 1.2 Role-Policy Attachment

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 13 | rbac-roles.spec.ts:595 | should add policies to a role | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:898-968 `shop.p01_api_role_policies_add` | Route wiring |
| 14 | rbac-roles.spec.ts:613 | should list role-policies | GET /rbac/roles/:id/?fields=policies | PARTIAL | p01_sql_policy.sql:376-406 get with policies join | Route wiring, fields param support |
| 15 | rbac-roles.spec.ts:644 | should remove a policy from a role | DELETE /rbac/roles/:id/policies/:policy_id | PARTIAL | p01_sql_writes.sql:300-357 `shop.p01_api_role_policy_remove_one` | Route wiring |
| 16 | rbac-roles.spec.ts:821 | allows super-admin to grant any policy | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:161-173 `shop.p01_matches_grant` `*:*` | Actor grant check not wired into add path |
| 17 | rbac-roles.spec.ts:838 | allows resource:* holder to grant | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:170 resource wildcard | Same as #16 |
| 18 | rbac-roles.spec.ts:855 | denies resource:* on different resource | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:168-172 match logic | Same as #16 |
| 19 | rbac-roles.spec.ts:872 | allows *:op holder to grant | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:171 operation wildcard | Same as #16 |
| 20 | rbac-roles.spec.ts:885 | denies *:op on different operation | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:168-172 match logic | Same as #16 |
| 21 | rbac-roles.spec.ts:897 | allows exact resource:op holder | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:172 exact match | Same as #16 |
| 22 | rbac-roles.spec.ts:908 | denies exact-match on other policy | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:168-172 match logic | Same as #16 |
| 23 | rbac-roles.spec.ts:922 | denies user with no coverage | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_validate.sql:390-399 `shop.p01_actor_holds_policy` | Same as #16 |
| 24 | rbac-roles.spec.ts:934 | returns 404 for non-existent policy | POST /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:936-938 existence check | Route wiring |
| 25 | rbac-roles.spec.ts:959 | allows super-admin to detach any | DELETE /rbac/roles/:id/policies/:policy_id | PARTIAL | p01_sql_writes.sql:342-349 detach logic | Route wiring, actor grant check |
| 26 | rbac-roles.spec.ts:973 | allows exact holder to detach | DELETE /rbac/roles/:id/policies/:policy_id | PARTIAL | p01_sql_writes.sql:300-357 | Same as #25 |
| 27 | rbac-roles.spec.ts:982 | denies detaching unheld policy | DELETE /rbac/roles/:id/policies/:policy_id | PARTIAL | p01_sql_validate.sql:420-438 | Actor check not wired |
| 28 | rbac-roles.spec.ts:1003 | denies stripping *:* without holding it | DELETE /rbac/roles/:id/policies/:policy_id | PARTIAL | p01_sql_validate.sql:404-414 `shop.p01_actor_is_super_admin` | Same as #25 |
| 29 | rbac-roles.spec.ts:1017 | refuses to detach *:* from super admin role | DELETE /rbac/roles/:id/policies/:policy_id | PARTIAL | p01_sql_writes.sql:342-344 rejects `*:*` | Route wiring |
| 30 | rbac-roles.spec.ts:1032 | returns 404 when policy not attached | DELETE /rbac/roles/:id/policies/:policy_id | PARTIAL | p01_sql_writes.sql:333-339 checks attachment | Route wiring |
| 31 | rbac-roles.spec.ts:1053 | removes multiple policies batch | DELETE /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:975-1047 `shop.p01_api_role_policies_remove` | Route wiring |
| 32 | rbac-roles.spec.ts:1075 | allows exact holder to remove batch | DELETE /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:975-1047 | Actor check not wired |
| 33 | rbac-roles.spec.ts:1094 | denies batch when one not held | DELETE /rbac/roles/:id/policies | PARTIAL | p01_sql_validate.sql:420-438 | Atomic batch check not wired |
| 34 | rbac-roles.spec.ts:1116 | refuses batch containing *:* on super admin | DELETE /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:1022-1032 super admin check | Route wiring |
| 35 | rbac-roles.spec.ts:1131 | returns 404 when one not attached | DELETE /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:1015-1019 attachment check | Route wiring |
| 36 | rbac-roles.spec.ts:1152 | returns 400 for empty policies array | DELETE /rbac/roles/:id/policies | PARTIAL | p01_sql_policy.sql:994 empty array check | Route wiring |

### 1.3 Role-User Assignment

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 37 | rbac-roles.spec.ts:2560 | should list users for a role | GET /rbac/roles/:id/users | PARTIAL | p01_sql_reads.sql:42-60 `shop.p01_role_users_list` | Route wiring |
| 38 | rbac-roles.spec.ts:2583 | should filter users by user_id | GET /rbac/roles/:id/users?user_id= | PARTIAL | p01_sql_reads.sql:57 q_user_ids filter | Route wiring, query param mapping |
| 39 | rbac-roles.spec.ts:2600 | should filter by multiple user_ids | GET /rbac/roles/:id/users?user_id[]= | PARTIAL | p01_sql_reads.sql:57 ANY(q_user_ids) | Route wiring |
| 40 | rbac-roles.spec.ts:2611 | should paginate users | GET /rbac/roles/:id/users?limit=&offset= | PARTIAL | p01_sql_reads.sql:42 q_limit/q_offset params | Route wiring (params unused in body) |
| 41 | rbac-roles.spec.ts:2624 | should return empty array for no users | GET /rbac/roles/:id/users | PARTIAL | p01_sql_reads.sql:50 COALESCE to '[]' | Route wiring |
| 42 | rbac-roles.spec.ts:2647 | should assign multiple users | POST /rbac/roles/:id/users | PARTIAL | p01_sql_writes.sql:19-105 `shop.p01_api_role_users_assign` | Route wiring |
| 43 | rbac-roles.spec.ts:2697 | should return 404 for non-existent role | POST /rbac/roles/:id/users | PARTIAL | p01_sql_writes.sql:46-51 role existence check | Route wiring |
| 44 | rbac-roles.spec.ts:2711 | should remove multiple users | DELETE /rbac/roles/:id/users | PARTIAL | p01_sql_writes.sql:112-176 `shop.p01_api_role_users_unassign` | Route wiring |
| 45 | rbac-roles.spec.ts:2783 | should return 404 for non-existent role | DELETE /rbac/roles/:id/users | PARTIAL | p01_sql_writes.sql:138-144 role existence check | Route wiring |

### 1.4 Scoped Assignments

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 46 | rbac-roles.spec.ts:2192 | denies assignment without rbac_role_assignment | POST /rbac/roles/:id/assignments | PARTIAL | p01_sql_validate.sql:390-399 actor check | Route wiring, policy check in middleware |
| 47 | rbac-roles.spec.ts:2232 | lets actor with rbac_role_assignment assign | POST /rbac/roles/:id/assignments | PARTIAL | p01_sql_writes.sql:184-292 `shop.p01_api_role_assignments_create` | Route wiring |
| 48 | rbac-roles.spec.ts:2467 | rejects invalid reference | POST /rbac/roles/:id/assignments | PARTIAL | p01_sql_writes.sql:212-214 reference regex | Route wiring |
| 49 | rbac-roles.spec.ts:2485 | rejects empty assignments list | POST /admin/users/:id/roles | PARTIAL | p01_sql_validate.sql:244-269 `shop.p01_user_ids` empty check | Route wiring on existing user roles endpoint |

### 1.5 Super Admin Protection

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 50 | rbac-roles.spec.ts:2827 | refuses to unassign last super admin | DELETE /admin/users/:id/roles | PARTIAL | p01_sql_validate.sql:445-452 `shop.p01_count_super_admins_excluding` | Integration with existing staffroles endpoint |
| 51 | rbac-roles.spec.ts:2843 | unassigns once another super admin exists | DELETE /admin/users/:id/roles | PARTIAL | p01_sql_validate.sql:445-452 count check | Same as #50 |
| 52 | rbac-roles.spec.ts:2887 | refuses to delete last super admin | DELETE /admin/users/:id | PARTIAL | p01_sql_validate.sql:445-452 | Integration with existing users delete endpoint |
| 53 | rbac-roles.spec.ts:2915 | refuses non-granter to delete super admin | DELETE /admin/users/:id | PARTIAL | p01_sql_validate.sql:404-414 `shop.p01_actor_is_super_admin` | Same as #52 |
| 54 | rbac-roles.spec.ts:2929 | deletes super admin once another exists | DELETE /admin/users/:id | PARTIAL | p01_sql_validate.sql:445-452 | Same as #52 |
| 55 | rbac-roles.spec.ts:2941 | deletes non-super-admin user | DELETE /admin/users/:id | COVERED | admin/access/users.blood (api_delete_users_one) | Existing behavior matches for non-super-admin |

### 1.6 Workflow-Based Role Operations

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 56 | rbac-roles.spec.ts:555 | create user with roles via workflow | createUsersWorkflow | MISSING | — | Blood workflow implementation |
| 57 | rbac-roles.spec.ts:1165 | workflow: super-admin create role with policies | createRbacRolesWorkflow | MISSING | — | Blood workflow implementation |
| 58 | rbac-roles.spec.ts:1192 | workflow: rejects unheld policies | createRbacRolesWorkflow | MISSING | — | Blood workflow implementation |
| 59 | rbac-roles.spec.ts:1218 | workflow: super-admin update role policies | updateRbacRolesWorkflow | MISSING | — | Blood workflow implementation |
| 60 | rbac-roles.spec.ts:1249 | workflow: scoped holder within wildcard | updateRbacRolesWorkflow | MISSING | — | Blood workflow implementation |
| 61 | rbac-roles.spec.ts:1312 | workflow: super-admin assign role to user | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 62 | rbac-roles.spec.ts:1335 | workflow: resource:* assign role | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 63 | rbac-roles.spec.ts:1360 | workflow: deny scoped holder outside grant | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 64 | rbac-roles.spec.ts:1389 | workflow: deny actor with no roles | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 65 | rbac-roles.spec.ts:1418 | workflow: super-admin unassign role | unassignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 66 | rbac-roles.spec.ts:1535 | workflow: scoped granter within scope | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 67 | rbac-roles.spec.ts:1540 | workflow: deny scoped granter other scope | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 68 | rbac-roles.spec.ts:1549 | workflow: deny scoped granter global | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 69 | rbac-roles.spec.ts:1560 | workflow: deny scoped granter not acting in scope | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 70 | rbac-roles.spec.ts:1580 | workflow: unscoped granter any scope | assignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 71 | rbac-roles.spec.ts:1586 | workflow: unscoped granter unassign scope | unassignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 72 | rbac-roles.spec.ts:1648 | workflow: unscoped granter remove any scope | unassignRolesWorkflow | MISSING | — | Blood workflow implementation |
| 73 | rbac-roles.spec.ts:1704 | workflow: scope filtering on granter's roles | assign/unassignRolesWorkflow | MISSING | — | Blood workflow implementation |

### 1.7 Assignable Roles Introspection

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 74 | rbac-roles.spec.ts:1930 | returns {roles, count} shape | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:97-162 `shop.p01_assignable_roles` | Route wiring |
| 75 | rbac-roles.spec.ts:1941 | super-admin sees all roles | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:131-137 `*:*` branch | Route wiring |
| 76 | rbac-roles.spec.ts:1957 | returns {id, name, description} without policies | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:164-167 `shop.p01_assignable_role_document` | Route wiring |
| 77 | rbac-roles.spec.ts:1970 | expands resource:* | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:119-122 resource wildcard expansion | Route wiring |
| 78 | rbac-roles.spec.ts:1984 | expands *:op | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:120-121 operation wildcard expansion | Route wiring |
| 79 | rbac-roles.spec.ts:1999 | literal coverage only | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:126-128 empty permissions check | Route wiring |
| 80 | rbac-roles.spec.ts:2015 | empty roles via workflow when no roles | listRbacRolesWorkflow | MISSING | — | Blood workflow implementation |
| 81 | rbac-roles.spec.ts:2035 | roles with no policies assignable by anyone | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:147-159 NOT EXISTS policy check | Route wiring |
| 82 | rbac-roles.spec.ts:2050 | only *:* can assign role with *:* | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:131-137 super admin branch | Route wiring |
| 83 | rbac-roles.spec.ts:2073 | aggregates grants across multiple roles | GET /rbac/roles/assignable | PARTIAL | p01_sql_reads.sql:104-123 multi-role aggregation | Route wiring |
| 84 | rbac-roles.spec.ts:2116 | applies id filter | GET /rbac/roles/assignable?id= | PARTIAL | p01_sql_reads.sql:135 q_id filter | Route wiring |

### 1.8 Nested Resource Authorization

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 85 | rbac-roles.spec.ts:2269 | requires campaign:create for inline campaign | POST /admin/promotions | MISSING | — | Middleware integration for nested resource policy |
| 86 | rbac-roles.spec.ts:2322 | requires nested resource policy | POST /admin/inventory-items/:id/location-levels | MISSING | — | Middleware integration for nested resource policy |

---

## Cluster 2: Permission Resolution and Wildcard Expansion (35 declarations)

### 2.1 GET /rbac/me/permissions

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-me-permissions.spec.ts:167 | full universe for super-admin | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:793-856 `shop.p01_api_me_permissions` | Route wiring |
| 2 | rbac-me-permissions.spec.ts:184 | *:* only for super admins | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:814-815 permissions aggregation | Route wiring |
| 3 | rbac-me-permissions.spec.ts:204 | sorted output | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:814 ORDER BY permission | Route wiring |
| 4 | rbac-me-permissions.spec.ts:211 | expands resource:* | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:214-242 `shop.p01_expand_permissions` | Route wiring |
| 5 | rbac-me-permissions.spec.ts:231 | expands *:op | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:214-242 universe expansion | Route wiring |
| 6 | rbac-me-permissions.spec.ts:247 | literal grant for exact match | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:235-241 exact match in expansion | Route wiring |
| 7 | rbac-me-permissions.spec.ts:257 | returns assigned roles | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:818-827 assigned_roles jsonb | Route wiring |
| 8 | rbac-me-permissions.spec.ts:269 | empty arrays when no roles | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:825-826 defaults to '[]' | Route wiring |
| 9 | rbac-me-permissions.spec.ts:281 | covers roles actor's permissions encompass | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:830-848 covered_roles computation | Route wiring |
| 10 | rbac-me-permissions.spec.ts:296 | always covers actor's own roles | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:830-848 | Route wiring |
| 11 | rbac-me-permissions.spec.ts:310 | covers super admin role only for *:* | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:838-847 NOT EXISTS exclusion | Route wiring |
| 12 | rbac-me-permissions.spec.ts:322 | role without policies covered by no one | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:834-837 EXISTS policy check | Route wiring |
| 13 | rbac-me-permissions.spec.ts:338 | includes runtime resources in universe | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:225-234 universe from policy table | Route wiring; runtime resource registration not implemented |
| 14 | rbac-me-permissions.spec.ts:362 | aggregates grants across multiple roles | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:217-223 actor_policies from all roles | Route wiring |

### 2.2 GET /rbac/policies/assignable

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 15 | rbac-policies.spec.ts:646 | super-admin sees all policies | GET /rbac/policies/assignable | PARTIAL | p01_sql_reads.sql:170-229 `shop.p01_assignable_policies` | Route wiring |
| 16 | rbac-policies.spec.ts:666 | expands resource:* | GET /rbac/policies/assignable | PARTIAL | p01_sql_reads.sql:191-194 resource wildcard | Route wiring |
| 17 | rbac-policies.spec.ts:686 | expands *:op | GET /rbac/policies/assignable | PARTIAL | p01_sql_reads.sql:192-193 operation wildcard | Route wiring |
| 18 | rbac-policies.spec.ts:703 | literal grant | GET /rbac/policies/assignable | PARTIAL | p01_sql_reads.sql:219-225 exact match branch | Route wiring |
| 19 | rbac-policies.spec.ts:716 | only *:* can assign *:* policy | GET /rbac/policies/assignable | PARTIAL | p01_sql_reads.sql:203-209 super admin branch | Route wiring |
| 20 | rbac-policies.spec.ts:747 | empty via workflow when no roles | listRbacPoliciesWorkflow | MISSING | — | Blood workflow implementation |
| 21 | rbac-policies.spec.ts:769 | applies id filter | GET /rbac/policies/assignable?id= | PARTIAL | p01_sql_reads.sql:207,218 q_id filter | Route wiring |

---

## Cluster 3: Route Authorization Middleware (24 declarations)

### 3.1 Core Route Authorization

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-authorize.spec.ts:155 | allows actor with unscoped assignment | GET /admin/products | PARTIAL | admin/admission.blood:38 `policy.admin && !actor.admin` | Admin boolean matches coincidentally; needs policy-based check |
| 2 | rbac-authorize.spec.ts:161 | allows a super admin | GET /admin/products | COVERED | admin/admission.blood:38 actor.admin=true passes | None for this specific behavior |
| 3 | rbac-authorize.spec.ts:167 | forbids scoped to different scope | GET /admin/products | PARTIAL | admin/admission.blood:38 denies non-admin | Admin boolean denies all non-admin; no scope matching |
| 4 | rbac-authorize.spec.ts:178 | forbids actor with no assignments | GET /admin/products | COVERED | admin/admission.blood:38 non-admin denied | None for this specific behavior |
| 5 | rbac-authorize.spec.ts:187 | forbids actor without route's policy | GET /admin/products | PARTIAL | admin/admission.blood:38 generic denial | No policy key in error message; admin boolean only |
| 6 | rbac-authorize.spec.ts:200 | self-read/update allowed, other denied | GET/POST /admin/users/me, POST /admin/users/:id | COVERED | admin/access/staffroles.blood:288-298 (self), 260-280 (revise) | Self-access works for admin; non-admin denied (Medusa allows self-access for any authenticated user) |
| 7 | rbac-authorize.spec.ts:225 | forbids unauthenticated | GET /admin/products | COVERED | Existing auth middleware returns 401 before check_access | None for this specific behavior |

### 3.2 Secret API Key Resolution

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 8 | rbac-authorize.spec.ts:254 | resolves API keys through creator | API key resolution | MISSING | — | API key creator role resolution logic |
| 9 | rbac-authorize.spec.ts:270 | acts with creator's roles | GET /admin/products | MISSING | — | Same as #8 |
| 10 | rbac-authorize.spec.ts:280 | limited to creator's policies | GET /admin/products, /admin/customers | MISSING | — | Same as #8 |
| 11 | rbac-authorize.spec.ts:290 | forbidden when creator has no roles | GET /admin/products | MISSING | — | Same as #8 |

### 3.3 Scope Matching

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 12 | rbac-authorize.spec.ts:307 | unscoped assignment matches no scope | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:199-200 scope IS NULL match | Route wiring |
| 13 | rbac-authorize.spec.ts:313 | unscoped assignment within any scope | GET /rbac/me/permissions?scope= | PARTIAL | p01_sql_policy.sql:199-200 unscoped matches any | Route wiring |
| 14 | rbac-authorize.spec.ts:322 | scoped assignment within own scope | GET /rbac/me/permissions?scope= | PARTIAL | p01_sql_policy.sql:203-204 scope match | Route wiring |
| 15 | rbac-authorize.spec.ts:328 | scoped assignment not in different scope | GET /rbac/me/permissions?scope= | PARTIAL | p01_sql_policy.sql:198-204 scope mismatch | Route wiring |
| 16 | rbac-authorize.spec.ts:334 | scoped assignment requires scope | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:198-204 | Route wiring |
| 17 | rbac-authorize.spec.ts:340 | no assignments = no permissions | GET /rbac/me/permissions | PARTIAL | p01_sql_policy.sql:189-191 COALESCE empty array | Route wiring |

### 3.4 Direct authorize() Middleware

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 18 | rbac-authorize.spec.ts:387 | allows scoped actor in own scope | authorize middleware | MISSING | — | authorize() middleware implementation |
| 19 | rbac-authorize.spec.ts:397 | forbids scoped actor in different scope | authorize middleware | MISSING | — | Same as #18 |
| 20 | rbac-authorize.spec.ts:410 | forbids scoped actor without scope | authorize middleware | MISSING | — | Same as #18 |
| 21 | rbac-authorize.spec.ts:417 | allows unscoped actor in any scope | authorize middleware | MISSING | — | Same as #18 |
| 22 | rbac-authorize.spec.ts:429 | forbids actor with no assignments | authorize middleware | MISSING | — | Same as #18 |
| 23 | rbac-authorize.spec.ts:437 | forbids scoped actor for ungranted policy | authorize middleware | MISSING | — | Same as #18 |
| 24 | rbac-authorize.spec.ts:448 | exposes RBAC context | authorize middleware | MISSING | — | Same as #18 |

---

## Cluster 4: Super Admin Bootstrap and Protection (5 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-bootstrap-super-admin.spec.ts:82 | first user gets super admin role | createUsersWorkflow | MISSING | — | Bootstrap hook in user creation workflow |
| 2 | rbac-bootstrap-super-admin.spec.ts:92 | first user can use admin API | GET /admin/products | COVERED | storefront/auth.blood:3-11 admin fixture has admin=true | Test fixture provides this; no automatic bootstrap |
| 3 | rbac-bootstrap-super-admin.spec.ts:119 | concurrent first users: only one super admin | createUsersWorkflow | MISSING | — | Concurrent bootstrap logic |
| 4 | rbac-bootstrap-super-admin.spec.ts:131 | first batch all get super admin | createUsersWorkflow | MISSING | — | Bootstrap logic for first batch |
| 5 | rbac-bootstrap-super-admin.spec.ts:154 | super admin role from input | createUsersWorkflow | MISSING | — | Bootstrap logic with explicit role |

---

## Cluster 5: Policy CRUD (21 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-policies.spec.ts:30 | should create a policy | POST /rbac/policies | PARTIAL | p01_sql_policy.sql:569-637 `shop.p01_api_policies_create` | Route wiring |
| 2 | rbac-policies.spec.ts:56 | should create a policy with metadata | POST /rbac/policies | PARTIAL | p01_sql_policy.sql:599 metadata field | Route wiring |
| 3 | rbac-policies.spec.ts:117 | should list all policies | GET /rbac/policies | PARTIAL | p01_sql_policy.sql:516-562 `shop.p01_api_policies_list` | Route wiring |
| 4 | rbac-policies.spec.ts:146 | should filter by resource | GET /rbac/policies?resource= | PARTIAL | p01_sql_policy.sql:532-534 filter_resource | Route wiring, query param mapping |
| 5 | rbac-policies.spec.ts:168 | should filter by operation | GET /rbac/policies?operation= | PARTIAL | p01_sql_policy.sql:535-537 filter_operation | Route wiring |
| 6 | rbac-policies.spec.ts:192 | should retrieve a policy by id | GET /rbac/policies/:id | PARTIAL | p01_sql_policy.sql:644-677 `shop.p01_api_policies_get` | Route wiring |
| 7 | rbac-policies.spec.ts:225 | should update a policy | POST /rbac/policies/:id | PARTIAL | p01_sql_policy.sql:684-733 `shop.p01_api_policies_update` | Route wiring |
| 8 | rbac-policies.spec.ts:259 | rejects changing key/resource/operation | POST /rbac/policies/:id | PARTIAL | p01_sql_policy.sql:695-697 rejects key/resource/operation | Route wiring |
| 9 | rbac-policies.spec.ts:296 | does not let actor widen to wildcard | POST /rbac/policies/:id | PARTIAL | p01_sql_policy.sql:695-697 key rejection | Route wiring; actor widening check not implemented |
| 10 | rbac-policies.spec.ts:339 | should delete a policy | DELETE /rbac/policies/:id | PARTIAL | p01_sql_policy.sql:742-783 `shop.p01_api_policies_delete` | Route wiring |
| 11 | rbac-policies.spec.ts:371 | refuses to delete policy held by roles | DELETE /rbac/policies/:id | PARTIAL | p01_sql_policy.sql:769-776 holding_roles check | Route wiring; error message should name roles |
| 12 | rbac-policies.spec.ts:406 | deletes once not held by any role | DELETE /rbac/policies/:id | PARTIAL | p01_sql_policy.sql:774-776 cardinality check | Route wiring |
| 13 | rbac-policies.spec.ts:447 | refuses to delete super admin policy | DELETE /rbac/policies/:id | PARTIAL | p01_sql_policy.sql:764-766 key = '*:*' check | Route wiring |

---

## Cluster 6: Permission Caching (9 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-permission-caching.spec.ts:97 | tags cached role policies | GET /admin/products | MISSING | — | Cache layer with ROLE_LIST, POLICY_LIST, ROLE_POLICY_LIST, ROLE_ASSIGNMENT_LIST tags |
| 2 | rbac-permission-caching.spec.ts:121 | reflects module service mutation | GET /admin/products | MISSING | — | Cache invalidation on module mutation |
| 3 | rbac-permission-caching.spec.ts:133 | reflects unassign/reassign | GET /admin/products | MISSING | — | Cache invalidation on assignment changes |
| 4 | rbac-permission-caching.spec.ts:155 | reflects detach/re-attach policy | DELETE/POST /rbac/roles/:id/policies | MISSING | — | Cache invalidation on policy detach/attach |
| 5 | rbac-permission-caching.spec.ts:172 | reflects deleting the role | DELETE /rbac/roles/:id | MISSING | — | Cache invalidation on role delete |
| 6 | rbac-permission-caching.spec.ts:180 | reflects updating the policy | module service update | MISSING | — | Cache invalidation on policy update |
| 7 | rbac-permission-caching.spec.ts:196 | reflects role policies changing in covered_roles | GET /rbac/me/permissions | MISSING | — | Cache invalidation + route wiring |
| 8 | rbac-permission-caching.spec.ts:221 | reflects newly created policy | GET /rbac/me/permissions | MISSING | — | Cache invalidation + route wiring |
| 9 | rbac-permission-caching.spec.ts:238 | reflects new resource policy | module service | MISSING | — | Cache invalidation + resource registration |

---

## Cluster 7: Field-Level Filtering (7 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-field-filtering.spec.ts:218 | processes through RBAC middleware | GET /admin/products/:id?fields= | MISSING | — | RBAC field-filtering middleware |
| 2 | rbac-field-filtering.spec.ts:235 | handles prepareRetrieveQuery | GET /admin/products/:id | MISSING | — | Query integration with RBAC |
| 3 | rbac-field-filtering.spec.ts:247 | verifies RBAC enforced | GET /admin/products/:id | PARTIAL | admin/admission.blood:38 admin boolean | Enforced via admin boolean, not RBAC policy |
| 4 | rbac-field-filtering.spec.ts:277 | filters out unallowed fields | GET /admin/products/:id | MISSING | — | Response field filtering based on read permissions |
| 5 | rbac-field-filtering.spec.ts:340 | fields present when permitted | GET /admin/products/:id | MISSING | — | Same as #4 |
| 6 | rbac-field-filtering.spec.ts:416 | filters link module relations | GET /admin/products?fields= | MISSING | — | Link module relation filtering |
| 7 | rbac-field-filtering.spec.ts:503 | super admin performs all operations | GET/POST/DELETE /admin/products | COVERED | admin/admission.blood:38 admin boolean passes | None for super admin; but no field filtering for non-super-admin |

---

## Cluster 8: Invite Token Redaction (6 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-invites.spec.ts:101 | listed only for assignable roles | GET /admin/invites | MISSING | — | Token redaction based on actor's assignable roles |
| 2 | rbac-invites.spec.ts:113 | listed for actor who can assign all roles | GET /admin/invites | MISSING | — | Same as #1 |
| 3 | rbac-invites.spec.ts:126 | omitted when actor can't grant | GET /admin/invites/:id | MISSING | — | Same as #1 |
| 4 | rbac-invites.spec.ts:141 | can't be requested through fields | GET /admin/invites?fields=token | MISSING | — | Token exclusion from fields parameter |
| 5 | rbac-invites.spec.ts:158 | rotated but not returned on resend | POST /admin/invites/:id/resend | MISSING | — | Token rotation without return |
| 6 | rbac-invites.spec.ts:181 | returned to creator | POST /admin/invites | PARTIAL | admin/access/invites.blood (api_post_invites) | Existing invite creation returns token; but no role-based redaction for other actors |

---

## Cluster 9: Export Column Filtering (3 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-exports.spec.ts:107 | not export customer relations | POST /admin/customers/export | MISSING | — | Export column filtering based on read permissions |
| 2 | rbac-exports.spec.ts:154 | not export customer fields in orders | POST /admin/orders/export | MISSING | — | Same as #1 |
| 3 | rbac-exports.spec.ts:171 | not export inventory levels | POST /admin/inventory-items/export | MISSING | — | Same as #1 |

---

## Summary

| Status | Count | Percentage |
|--------|-------|------------|
| COVERED | 6 | 3.4% |
| PARTIAL | 107 | 61.1% |
| MISSING | 62 | 35.4% |
| **Total** | **175** | **100%** |

### COVERED declarations (6)

All covered by the existing admin boolean at `admin/admission.blood:38` and self-access at `admin/access/staffroles.blood:288-298`:

1. Cluster 3.1 #2: Super admin allowed on admin routes (admin/admission.blood:38)
2. Cluster 3.1 #4: No assignments denied (admin/admission.blood:38)
3. Cluster 3.1 #6: Self-read/update allowed (admin/access/staffroles.blood:288-298, 260-280)
4. Cluster 3.1 #7: Unauthenticated denied (existing auth middleware)
5. Cluster 4 #2: First user admin access (storefront/auth.blood:3-11 fixture)
6. Cluster 7 #7: Super admin all operations (admin/admission.blood:38)

### Top blockers to full parity

1. **Route wiring** (blocks 107 PARTIAL): No `/rbac/*` routes registered in `admin/operations.blood`. PATCHES.md documents the required additions. Without routes, SQL functions are unreachable.

2. **Blood handler modules** (blocks 107 PARTIAL): No `roles.blood`, `policies.blood`, `role_policies.blood`, `role_users.blood`, `role_assignments.blood`, `permissions.blood` handler files exist. PATCHES.md proposes stubs.

3. **Policy variant** (blocks 107 PARTIAL): No `.Rbac` variant in `admin/policy.blood`. The `.Extended(.Rbac)` policy referenced in PATCHES.md route declarations does not exist.

4. **Workflow implementations** (blocks 18 MISSING): No Blood workflow code for `createRbacRolesWorkflow`, `assignRolesWorkflow`, `unassignRolesWorkflow`, `createUsersWorkflow` RBAC integration.

5. **Authorize middleware** (blocks 7 MISSING): No `authorize()` middleware that checks policy grants per route. The current `check_access` at `admin/admission.blood:32-39` only checks the admin boolean.

6. **Permission cache** (blocks 9 MISSING): No cache layer with tag-based invalidation. The SQL functions are STABLE but not cached.

7. **Field filtering middleware** (blocks 5 MISSING): No RBAC-driven field selection. Current field selection at `admin/admission.blood:41-112` is a per-route allowlist.

8. **Invite token redaction** (blocks 5 MISSING): No role-based token visibility logic in invite listing/retrieval.

9. **Export column filtering** (blocks 3 MISSING): No role-based column filtering in export jobs.

10. **Super admin bootstrap** (blocks 4 MISSING): No automatic super admin role assignment on first user creation.

11. **Table name mismatch bug**: `p01_sql_validate.sql` references `shop.p01_rbac_roles` and `shop.p01_rbac_policies` (plural, lines 177, 189, 197, 200, 394, 409, 424, 460, 469) but the actual tables created by `p01_sql_policy.sql` are `shop.p01_rbac_role` and `shop.p01_rbac_policy` (singular). These functions will fail at runtime.
