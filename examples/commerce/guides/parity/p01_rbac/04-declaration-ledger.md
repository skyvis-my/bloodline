# p01 RBAC — Declaration Ledger

**Lane**: p01 — RBAC roles, policies, permission caching and field filtering
**Upstream declarations**: 175 (9 spec files)
**Date**: 2026-12-30
**Status summary**: COVERED 6, PARTIAL 107, MISSING 62 (as claimed; the table held 7 / 108 / 59)
**Status summary (audited 2026-12-31)**: COVERED 10 | PARTIAL 1 | MISSING 163
**Reachable handler, no executed proof**: 11 rows

> COVERED means the behavior is observable via HTTP in the current native codebase with a cited file.
> PARTIAL means SQL functions or partial logic exist but the HTTP route is not wired or the mechanism differs.
> MISSING means no implementation exists at any layer.

## Evidence audit - 2026-12-31

Every citation in this file was re-read on disk. Four questions decided each row:
whether the cited file exists; whether `native/install.sh`'s `install_commerce_schema()`
actually loads it (its `case` skips `native/admin/p[0-9][0-9]_*` except `p13_inventory`
and `p19_workflow`, while every `lane-*` directory is loaded - 148 SQL files in all);
whether the named SQL function is reachable, either from an HTTP dispatch arm in
`native/sql/91_admin.sql` / `native/sql/90_request.sql` or through the single app entry
`shop.admin_request` (`native/admin_bridge.blood:160`); and whether the line anchor is
inside the function it names. 1 274 function names are defined in that loaded corpus, 507
of them are direct dispatch arms, 1 105 are reachable from an arm or the app entry, and
169 are installed with no path to any route.

- Statuses use this file's own definitions. **COVERED** = a live native handler (loaded
  path plus reachable entry) and a citation that was opened and read. **PARTIAL** = the
  route works but a named behavior gap remains. **MISSING** = nothing reachable implements
  the contract.
- Executed registered-suite proof is a **separate axis**, decided per row from each suite's
  `upstream/parity/<suite>/ranges.json` rather than from the suite name alone. This lane's
  rows split as: 34 suite already covers this line but is not registered, 24 suite exists
  unregistered and does not reach this line, 116 no suite authored for the spec.
  Where a suite covers the line but is absent from `upstream/confirmed.txt` the cell keeps
  the wording "no executed proof (suite not listed in upstream/confirmed.txt)"; a
  registered suite whose ranges skip the line, and a spec with no suite at all, are
  worded separately because they are different jobs. Nothing was registered by this pass.
- 0 row(s) have executed proof and 11 have a reachable handler without it.
- 0 row(s) need nothing but a green run plus registration: a reachable handler and a suite
  whose ranges already cover the line.
- No citation was deleted or blanked. Inline `<!-- ... -->` notes record evidence that is void
  (file absent), inert (present but never loaded), unreachable (installed but not dispatched),
  past end-of-file, inside a different function than the one named, or outside that function's
  body; uniform per-file anchor offsets are named as a class.
- An earlier pass over this ledger gated COVERED on a registered suite and stripped whole
  evidence cells. That pass is superseded: it erased which handlers exist.

- `native/admin/p01_rbac/` does not exist, so the 103 `p01_sql_*.sql` citations in this lane
  point at files that were never written - they are void, not inert. None of this lane's
  declared routes is in the policy map, so the live gate below covers other lanes' routes, not
  these declarations.

- RBAC enforcement is generic and live:
  `native/admin/lane-rbac-admin/10_authorization_gate.sql:95` re-installs `shop.admin_request`
  with `IF shop.p01_refused(...) THEN RETURN '403'` ahead of the dispatcher body, and every
  admin operation passes through that function (`native/admin_bridge.blood:160`), so a
  deny-path row on a route named in `native/admin/lane-rbac-admin/00_policy_map.sql` has a
  real handler even though no `.blood` file checks it. The map governs 8 of the 440 arms
  (routes 170, 512, 862, 863, 544, 1125, 1126, 1127 at `00_policy_map.sql:84-106`); an
  unmapped route keeps only the coarse staff admission, which is the residual gap this pass
  records rather than credits.

- `/rbac/*` paths are still not registered in `admin/operations.blood`; route registration was
  never treated as proof of an RBAC handler.

- This file's own `Status summary` line under-counts its table: it claimed COVERED 6, PARTIAL
  107, MISSING 62 against 7 / 108 / 59 rows on disk. The corrected line above is computed from
  the rows.

- Anchor defects (`file:line` not inside the named function, or past end-of-file) touch 0
  row(s) here. Uniform offsets that fix a whole class at one time: none at 3+ rows.


---

## Cluster 1: Role CRUD and Policy Attachment (86 declarations)

### 1.1 Role CRUD

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-roles.spec.ts:63 | should create a role | POST /rbac/roles | MISSING | p01_sql_policy.sql:308-369 `shop.p01_api_roles_create`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route in operations.blood, Blood handler, .Rbac policy variant; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 2 | rbac-roles.spec.ts:83 | should create a role with metadata | POST /rbac/roles | MISSING | p01_sql_policy.sql:329-331 metadata round-trip  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Same as #1; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 3 | rbac-roles.spec.ts:103 | creates a role with attached policies | POST /rbac/roles | MISSING | p01_sql_policy.sql:343-356 policy_ids attachment  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Same as #1; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 4 | rbac-roles.spec.ts:147 | rejects creating a role with unheld policies | POST /rbac/roles | MISSING | p01_sql_validate.sql:390-399 `shop.p01_actor_holds_policy`  <!-- citation void: p01_sql_validate.sql not present in this repo -->| Actor grant check not called in create path; route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 5 | rbac-roles.spec.ts:239 | should list all roles | GET /rbac/roles | MISSING | p01_sql_policy.sql:272-301 `shop.p01_api_roles_list`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring, Blood handler; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 6 | rbac-roles.spec.ts:267 | should filter roles by name | GET /rbac/roles?name= | MISSING | p01_sql_reads.sql:11-21 `shop.p01_roles_list` with q_name ILIKE  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring, query param mapping; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 7 | rbac-roles.spec.ts:284 | should retrieve a role by id | GET /rbac/roles/:id | MISSING | p01_sql_policy.sql:376-406 `shop.p01_api_roles_get`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 8 | rbac-roles.spec.ts:310 | should update a role | POST /rbac/roles/:id | MISSING | p01_sql_policy.sql:413-466 `shop.p01_api_roles_update`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 9 | rbac-roles.spec.ts:343 | should delete a role | DELETE /rbac/roles/:id | MISSING | p01_sql_policy.sql:473-508 `shop.p01_api_roles_delete`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 10 | rbac-roles.spec.ts:391 | refuses to delete the super admin role | DELETE /rbac/roles/:id | MISSING | p01_sql_policy.sql:494-499 checks for `*:*` policy  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; uses `p01_role_superadmin` seed ID, not Medusa's `role_super_admin`; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 11 | rbac-roles.spec.ts:406 | forbids deleting a role holding unheld policies | DELETE /rbac/roles/:id | MISSING | p01_sql_validate.sql:420-438 `shop.p01_policy_covered_by_actor`  <!-- citation void: p01_sql_validate.sql not present in this repo -->| Actor coverage check not wired into delete path; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 12 | rbac-roles.spec.ts:440 | lets a super admin delete that role | DELETE /rbac/roles/:id | MISSING | p01_sql_policy.sql:473-508 super admin bypasses check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|

### 1.2 Role-Policy Attachment

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 13 | rbac-roles.spec.ts:595 | should add policies to a role | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:898-968 `shop.p01_api_role_policies_add`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 14 | rbac-roles.spec.ts:613 | should list role-policies | GET /rbac/roles/:id/?fields=policies | MISSING | p01_sql_policy.sql:376-406 get with policies join  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring, fields param support; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 15 | rbac-roles.spec.ts:644 | should remove a policy from a role | DELETE /rbac/roles/:id/policies/:policy_id | MISSING | p01_sql_writes.sql:300-357 `shop.p01_api_role_policy_remove_one`  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 16 | rbac-roles.spec.ts:821 | allows super-admin to grant any policy | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:161-173 `shop.p01_matches_grant` `*:*`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Actor grant check not wired into add path; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 17 | rbac-roles.spec.ts:838 | allows resource:* holder to grant | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:170 resource wildcard  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Same as #16; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 18 | rbac-roles.spec.ts:855 | denies resource:* on different resource | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:168-172 match logic  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Same as #16; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 19 | rbac-roles.spec.ts:872 | allows *:op holder to grant | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:171 operation wildcard  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Same as #16; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 20 | rbac-roles.spec.ts:885 | denies *:op on different operation | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:168-172 match logic  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Same as #16; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 21 | rbac-roles.spec.ts:897 | allows exact resource:op holder | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:172 exact match  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Same as #16; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 22 | rbac-roles.spec.ts:908 | denies exact-match on other policy | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:168-172 match logic  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Same as #16; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 23 | rbac-roles.spec.ts:922 | denies user with no coverage | POST /rbac/roles/:id/policies | MISSING | p01_sql_validate.sql:390-399 `shop.p01_actor_holds_policy`  <!-- citation void: p01_sql_validate.sql not present in this repo -->| Same as #16; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 24 | rbac-roles.spec.ts:934 | returns 404 for non-existent policy | POST /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:936-938 existence check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 25 | rbac-roles.spec.ts:959 | allows super-admin to detach any | DELETE /rbac/roles/:id/policies/:policy_id | MISSING | p01_sql_writes.sql:342-349 detach logic  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring, actor grant check; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 26 | rbac-roles.spec.ts:973 | allows exact holder to detach | DELETE /rbac/roles/:id/policies/:policy_id | MISSING | p01_sql_writes.sql:300-357  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Same as #25; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 27 | rbac-roles.spec.ts:982 | denies detaching unheld policy | DELETE /rbac/roles/:id/policies/:policy_id | MISSING | p01_sql_validate.sql:420-438  <!-- citation void: p01_sql_validate.sql not present in this repo -->| Actor check not wired; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 28 | rbac-roles.spec.ts:1003 | denies stripping *:* without holding it | DELETE /rbac/roles/:id/policies/:policy_id | MISSING | p01_sql_validate.sql:404-414 `shop.p01_actor_is_super_admin`  <!-- citation void: p01_sql_validate.sql not present in this repo -->| Same as #25; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 29 | rbac-roles.spec.ts:1017 | refuses to detach *:* from super admin role | DELETE /rbac/roles/:id/policies/:policy_id | MISSING | p01_sql_writes.sql:342-344 rejects `*:*`  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 30 | rbac-roles.spec.ts:1032 | returns 404 when policy not attached | DELETE /rbac/roles/:id/policies/:policy_id | MISSING | p01_sql_writes.sql:333-339 checks attachment  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 31 | rbac-roles.spec.ts:1053 | removes multiple policies batch | DELETE /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:975-1047 `shop.p01_api_role_policies_remove`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 32 | rbac-roles.spec.ts:1075 | allows exact holder to remove batch | DELETE /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:975-1047  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Actor check not wired; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 33 | rbac-roles.spec.ts:1094 | denies batch when one not held | DELETE /rbac/roles/:id/policies | MISSING | p01_sql_validate.sql:420-438  <!-- citation void: p01_sql_validate.sql not present in this repo -->| Atomic batch check not wired; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 34 | rbac-roles.spec.ts:1116 | refuses batch containing *:* on super admin | DELETE /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:1022-1032 super admin check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 35 | rbac-roles.spec.ts:1131 | returns 404 when one not attached | DELETE /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:1015-1019 attachment check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 36 | rbac-roles.spec.ts:1152 | returns 400 for empty policies array | DELETE /rbac/roles/:id/policies | MISSING | p01_sql_policy.sql:994 empty array check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|

### 1.3 Role-User Assignment

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 37 | rbac-roles.spec.ts:2560 | should list users for a role | GET /rbac/roles/:id/users | MISSING | p01_sql_reads.sql:42-60 `shop.p01_role_users_list`  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 38 | rbac-roles.spec.ts:2583 | should filter users by user_id | GET /rbac/roles/:id/users?user_id= | MISSING | p01_sql_reads.sql:57 q_user_ids filter  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring, query param mapping; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 39 | rbac-roles.spec.ts:2600 | should filter by multiple user_ids | GET /rbac/roles/:id/users?user_id[]= | MISSING | p01_sql_reads.sql:57 ANY(q_user_ids)  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 40 | rbac-roles.spec.ts:2611 | should paginate users | GET /rbac/roles/:id/users?limit=&offset= | MISSING | p01_sql_reads.sql:42 q_limit/q_offset params  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring (params unused in body); no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 41 | rbac-roles.spec.ts:2624 | should return empty array for no users | GET /rbac/roles/:id/users | MISSING | p01_sql_reads.sql:50 COALESCE to '[]'  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 42 | rbac-roles.spec.ts:2647 | should assign multiple users | POST /rbac/roles/:id/users | MISSING | p01_sql_writes.sql:19-105 `shop.p01_api_role_users_assign`  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 43 | rbac-roles.spec.ts:2697 | should return 404 for non-existent role | POST /rbac/roles/:id/users | MISSING | p01_sql_writes.sql:46-51 role existence check  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 44 | rbac-roles.spec.ts:2711 | should remove multiple users | DELETE /rbac/roles/:id/users | MISSING | p01_sql_writes.sql:112-176 `shop.p01_api_role_users_unassign`  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 45 | rbac-roles.spec.ts:2783 | should return 404 for non-existent role | DELETE /rbac/roles/:id/users | MISSING | p01_sql_writes.sql:138-144 role existence check  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|

### 1.4 Scoped Assignments

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 46 | rbac-roles.spec.ts:2192 | denies assignment without rbac_role_assignment | POST /rbac/roles/:id/assignments | MISSING | p01_sql_validate.sql:390-399 actor check  <!-- citation void: p01_sql_validate.sql not present in this repo -->| Route wiring, policy check in middleware; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 47 | rbac-roles.spec.ts:2232 | lets actor with rbac_role_assignment assign | POST /rbac/roles/:id/assignments | MISSING | p01_sql_writes.sql:184-292 `shop.p01_api_role_assignments_create`  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 48 | rbac-roles.spec.ts:2467 | rejects invalid reference | POST /rbac/roles/:id/assignments | MISSING | p01_sql_writes.sql:212-214 reference regex  <!-- citation void: p01_sql_writes.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 49 | rbac-roles.spec.ts:2485 | rejects empty assignments list | POST /admin/users/:id/roles | MISSING | p01_sql_validate.sql:244-269 `shop.p01_user_ids` empty check  <!-- citation void: p01_sql_validate.sql not present in this repo; route is registered but no cited file exists -->| Route wiring on existing user roles endpoint; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|

### 1.5 Super Admin Protection

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 50 | rbac-roles.spec.ts:2827 | refuses to unassign last super admin | DELETE /admin/users/:id/roles | MISSING | p01_sql_validate.sql:445-452 `shop.p01_count_super_admins_excluding`  <!-- citation void: p01_sql_validate.sql not present in this repo; route is registered but no cited file exists -->| Integration with existing staffroles endpoint; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 51 | rbac-roles.spec.ts:2843 | unassigns once another super admin exists | DELETE /admin/users/:id/roles | MISSING | p01_sql_validate.sql:445-452 count check  <!-- citation void: p01_sql_validate.sql not present in this repo; route is registered but no cited file exists -->| Same as #50; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 52 | rbac-roles.spec.ts:2887 | refuses to delete last super admin | DELETE /admin/users/:id | MISSING | p01_sql_validate.sql:445-452  <!-- citation void: p01_sql_validate.sql not present in this repo; route is registered but no cited file exists -->| Integration with existing users delete endpoint; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 53 | rbac-roles.spec.ts:2915 | refuses non-granter to delete super admin | DELETE /admin/users/:id | MISSING | p01_sql_validate.sql:404-414 `shop.p01_actor_is_super_admin`  <!-- citation void: p01_sql_validate.sql not present in this repo; route is registered but no cited file exists -->| Same as #52; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 54 | rbac-roles.spec.ts:2929 | deletes super admin once another exists | DELETE /admin/users/:id | MISSING | p01_sql_validate.sql:445-452  <!-- citation void: p01_sql_validate.sql not present in this repo; route is registered but no cited file exists -->| Same as #52; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 55 | rbac-roles.spec.ts:2941 | deletes non-super-admin user | DELETE /admin/users/:id | COVERED | admin/access/users.blood (api_delete_users_one)  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| Existing behavior matches for non-super-admin; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|

### 1.6 Workflow-Based Role Operations

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 56 | rbac-roles.spec.ts:555 | create user with roles via workflow | createUsersWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 57 | rbac-roles.spec.ts:1165 | workflow: super-admin create role with policies | createRbacRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 58 | rbac-roles.spec.ts:1192 | workflow: rejects unheld policies | createRbacRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 59 | rbac-roles.spec.ts:1218 | workflow: super-admin update role policies | updateRbacRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 60 | rbac-roles.spec.ts:1249 | workflow: scoped holder within wildcard | updateRbacRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 61 | rbac-roles.spec.ts:1312 | workflow: super-admin assign role to user | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 62 | rbac-roles.spec.ts:1335 | workflow: resource:* assign role | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 63 | rbac-roles.spec.ts:1360 | workflow: deny scoped holder outside grant | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 64 | rbac-roles.spec.ts:1389 | workflow: deny actor with no roles | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 65 | rbac-roles.spec.ts:1418 | workflow: super-admin unassign role | unassignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 66 | rbac-roles.spec.ts:1535 | workflow: scoped granter within scope | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 67 | rbac-roles.spec.ts:1540 | workflow: deny scoped granter other scope | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 68 | rbac-roles.spec.ts:1549 | workflow: deny scoped granter global | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 69 | rbac-roles.spec.ts:1560 | workflow: deny scoped granter not acting in scope | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 70 | rbac-roles.spec.ts:1580 | workflow: unscoped granter any scope | assignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 71 | rbac-roles.spec.ts:1586 | workflow: unscoped granter unassign scope | unassignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 72 | rbac-roles.spec.ts:1648 | workflow: unscoped granter remove any scope | unassignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 73 | rbac-roles.spec.ts:1704 | workflow: scope filtering on granter's roles | assign/unassignRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|

### 1.7 Assignable Roles Introspection

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 74 | rbac-roles.spec.ts:1930 | returns {roles, count} shape | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:97-162 `shop.p01_assignable_roles`  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 75 | rbac-roles.spec.ts:1941 | super-admin sees all roles | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:131-137 `*:*` branch  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 76 | rbac-roles.spec.ts:1957 | returns {id, name, description} without policies | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:164-167 `shop.p01_assignable_role_document`  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 77 | rbac-roles.spec.ts:1970 | expands resource:* | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:119-122 resource wildcard expansion  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 78 | rbac-roles.spec.ts:1984 | expands *:op | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:120-121 operation wildcard expansion  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 79 | rbac-roles.spec.ts:1999 | literal coverage only | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:126-128 empty permissions check  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 80 | rbac-roles.spec.ts:2015 | empty roles via workflow when no roles | listRbacRolesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 81 | rbac-roles.spec.ts:2035 | roles with no policies assignable by anyone | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:147-159 NOT EXISTS policy check  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 82 | rbac-roles.spec.ts:2050 | only *:* can assign role with *:* | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:131-137 super admin branch  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 83 | rbac-roles.spec.ts:2073 | aggregates grants across multiple roles | GET /rbac/roles/assignable | MISSING | p01_sql_reads.sql:104-123 multi-role aggregation  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 84 | rbac-roles.spec.ts:2116 | applies id filter | GET /rbac/roles/assignable?id= | MISSING | p01_sql_reads.sql:135 q_id filter  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|

### 1.8 Nested Resource Authorization

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 85 | rbac-roles.spec.ts:2269 | requires campaign:create for inline campaign | POST /admin/promotions | MISSING | —  <!-- route is registered but no cited file exists -->| Middleware integration for nested resource policy; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 86 | rbac-roles.spec.ts:2322 | requires nested resource policy | POST /admin/inventory-items/:id/location-levels | MISSING | —  <!-- route is registered but no cited file exists -->| Middleware integration for nested resource policy; no executed proof (no parity suite authored for `rbac/admin/rbac-roles.spec.ts` - absent from every upstream/parity/*/ranges.json)|

---

## Cluster 2: Permission Resolution and Wildcard Expansion (35 declarations)

### 2.1 GET /rbac/me/permissions

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-me-permissions.spec.ts:167 | full universe for super-admin | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:793-856 `shop.p01_api_me_permissions`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:167-182` in ranges.json but is not registered|
| 2 | rbac-me-permissions.spec.ts:184 | *:* only for super admins | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:814-815 permissions aggregation  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:184-202` in ranges.json but is not registered|
| 3 | rbac-me-permissions.spec.ts:204 | sorted output | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:814 ORDER BY permission  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:204-209` in ranges.json but is not registered|
| 4 | rbac-me-permissions.spec.ts:211 | expands resource:* | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:214-242 `shop.p01_expand_permissions`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:211-229` in ranges.json but is not registered|
| 5 | rbac-me-permissions.spec.ts:231 | expands *:op | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:214-242 universe expansion  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:231-245` in ranges.json but is not registered|
| 6 | rbac-me-permissions.spec.ts:247 | literal grant for exact match | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:235-241 exact match in expansion  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:247-255` in ranges.json but is not registered|
| 7 | rbac-me-permissions.spec.ts:257 | returns assigned roles | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:818-827 assigned_roles jsonb  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:257-267` in ranges.json but is not registered|
| 8 | rbac-me-permissions.spec.ts:269 | empty arrays when no roles | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:825-826 defaults to '[]'  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:269-279` in ranges.json but is not registered|
| 9 | rbac-me-permissions.spec.ts:281 | covers roles actor's permissions encompass | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:830-848 covered_roles computation  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:281-294` in ranges.json but is not registered|
| 10 | rbac-me-permissions.spec.ts:296 | always covers actor's own roles | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:830-848  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:296-308` in ranges.json but is not registered|
| 11 | rbac-me-permissions.spec.ts:310 | covers super admin role only for *:* | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:838-847 NOT EXISTS exclusion  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` covers `rbac/admin/rbac-me-permissions.spec.ts:310-320` in ranges.json but is not registered|
| 12 | rbac-me-permissions.spec.ts:322 | role without policies covered by no one | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:834-837 EXISTS policy check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` exists unregistered and its ranges stop at line 320, so this line is unproven by it too|
| 13 | rbac-me-permissions.spec.ts:338 | includes runtime resources in universe | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:225-234 universe from policy table  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; runtime resource registration not implemented; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` exists unregistered and its ranges stop at line 320, so this line is unproven by it too|
| 14 | rbac-me-permissions.spec.ts:362 | aggregates grants across multiple roles | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:217-223 actor_policies from all roles  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-me-permissions` exists unregistered and its ranges stop at line 320, so this line is unproven by it too|

### 2.2 GET /rbac/policies/assignable

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 15 | rbac-policies.spec.ts:646 | super-admin sees all policies | GET /rbac/policies/assignable | MISSING | p01_sql_reads.sql:170-229 `shop.p01_assignable_policies`  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:646-664` in ranges.json but is not registered|
| 16 | rbac-policies.spec.ts:666 | expands resource:* | GET /rbac/policies/assignable | MISSING | p01_sql_reads.sql:191-194 resource wildcard  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:666-684` in ranges.json but is not registered|
| 17 | rbac-policies.spec.ts:686 | expands *:op | GET /rbac/policies/assignable | MISSING | p01_sql_reads.sql:192-193 operation wildcard  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:686-701` in ranges.json but is not registered|
| 18 | rbac-policies.spec.ts:703 | literal grant | GET /rbac/policies/assignable | MISSING | p01_sql_reads.sql:219-225 exact match branch  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:703-714` in ranges.json but is not registered|
| 19 | rbac-policies.spec.ts:716 | only *:* can assign *:* policy | GET /rbac/policies/assignable | MISSING | p01_sql_reads.sql:203-209 super admin branch  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:716-745` in ranges.json but is not registered|
| 20 | rbac-policies.spec.ts:747 | empty via workflow when no roles | listRbacPoliciesWorkflow | MISSING | —| Blood workflow implementation; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` exists unregistered and its ranges stop at line 843, so this line is unproven by it too|
| 21 | rbac-policies.spec.ts:769 | applies id filter | GET /rbac/policies/assignable?id= | MISSING | p01_sql_reads.sql:207,218 q_id filter  <!-- citation void: p01_sql_reads.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:769-778` in ranges.json but is not registered|

---

## Cluster 3: Route Authorization Middleware (24 declarations)

### 3.1 Core Route Authorization

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-authorize.spec.ts:155 | allows actor with unscoped assignment | GET /admin/products | COVERED | admin/admission.blood:38 `policy.admin && !actor.admin`  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| Admin boolean matches coincidentally; needs policy-based check; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 2 | rbac-authorize.spec.ts:161 | allows a super admin | GET /admin/products | COVERED | admin/admission.blood:38 actor.admin=true passes  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| None for this specific behavior; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 3 | rbac-authorize.spec.ts:167 | forbids scoped to different scope | GET /admin/products | COVERED | admin/admission.blood:38 denies non-admin  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| Admin boolean denies all non-admin; no scope matching; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 4 | rbac-authorize.spec.ts:178 | forbids actor with no assignments | GET /admin/products | COVERED | admin/admission.blood:38 non-admin denied  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| None for this specific behavior; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 5 | rbac-authorize.spec.ts:187 | forbids actor without route's policy | GET /admin/products | COVERED | admin/admission.blood:38 generic denial  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| No policy key in error message; admin boolean only; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 6 | rbac-authorize.spec.ts:200 | self-read/update allowed, other denied | GET/POST /admin/users/me, POST /admin/users/:id | COVERED | admin/access/staffroles.blood:288-298 (self), 260-280 (revise)  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| Self-access works for admin; non-admin denied (Medusa allows self-access for any authenticated user); no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 7 | rbac-authorize.spec.ts:225 | forbids unauthenticated | GET /admin/products | MISSING | Existing auth middleware returns 401 before check_access  <!-- route is registered but no cited file exists -->| None for this specific behavior; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|

### 3.2 Secret API Key Resolution

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 8 | rbac-authorize.spec.ts:254 | resolves API keys through creator | API key resolution | MISSING | —| API key creator role resolution logic; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 9 | rbac-authorize.spec.ts:270 | acts with creator's roles | GET /admin/products | MISSING | —  <!-- route is registered but no cited file exists -->| Same as #8; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 10 | rbac-authorize.spec.ts:280 | limited to creator's policies | GET /admin/products, /admin/customers | MISSING | —| Same as #8; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 11 | rbac-authorize.spec.ts:290 | forbidden when creator has no roles | GET /admin/products | MISSING | —  <!-- route is registered but no cited file exists -->| Same as #8; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|

### 3.3 Scope Matching

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 12 | rbac-authorize.spec.ts:307 | unscoped assignment matches no scope | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:199-200 scope IS NULL match  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` covers `rbac/admin/rbac-authorize.spec.ts:307-311` in ranges.json but is not registered|
| 13 | rbac-authorize.spec.ts:313 | unscoped assignment within any scope | GET /rbac/me/permissions?scope= | MISSING | p01_sql_policy.sql:199-200 unscoped matches any  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` covers `rbac/admin/rbac-authorize.spec.ts:313-320` in ranges.json but is not registered|
| 14 | rbac-authorize.spec.ts:322 | scoped assignment within own scope | GET /rbac/me/permissions?scope= | MISSING | p01_sql_policy.sql:203-204 scope match  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` covers `rbac/admin/rbac-authorize.spec.ts:322-326` in ranges.json but is not registered|
| 15 | rbac-authorize.spec.ts:328 | scoped assignment not in different scope | GET /rbac/me/permissions?scope= | MISSING | p01_sql_policy.sql:198-204 scope mismatch  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` covers `rbac/admin/rbac-authorize.spec.ts:328-332` in ranges.json but is not registered|
| 16 | rbac-authorize.spec.ts:334 | scoped assignment requires scope | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:198-204  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` covers `rbac/admin/rbac-authorize.spec.ts:334-338` in ranges.json but is not registered|
| 17 | rbac-authorize.spec.ts:340 | no assignments = no permissions | GET /rbac/me/permissions | MISSING | p01_sql_policy.sql:189-191 COALESCE empty array  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` covers `rbac/admin/rbac-authorize.spec.ts:340-343` in ranges.json but is not registered|

### 3.4 Direct authorize() Middleware

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 18 | rbac-authorize.spec.ts:387 | allows scoped actor in own scope | authorize middleware | MISSING | —| authorize() middleware implementation; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 19 | rbac-authorize.spec.ts:397 | forbids scoped actor in different scope | authorize middleware | MISSING | —| Same as #18; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 20 | rbac-authorize.spec.ts:410 | forbids scoped actor without scope | authorize middleware | MISSING | —| Same as #18; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 21 | rbac-authorize.spec.ts:417 | allows unscoped actor in any scope | authorize middleware | MISSING | —| Same as #18; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 22 | rbac-authorize.spec.ts:429 | forbids actor with no assignments | authorize middleware | MISSING | —| Same as #18; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 23 | rbac-authorize.spec.ts:437 | forbids scoped actor for ungranted policy | authorize middleware | MISSING | —| Same as #18; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|
| 24 | rbac-authorize.spec.ts:448 | exposes RBAC context | authorize middleware | MISSING | —| Same as #18; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-scope-matching` exists unregistered and its ranges stop at line 343, so this line is unproven by it too|

---

## Cluster 4: Super Admin Bootstrap and Protection (5 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-bootstrap-super-admin.spec.ts:82 | first user gets super admin role | createUsersWorkflow | MISSING | —| Bootstrap hook in user creation workflow; no executed proof (no parity suite authored for `rbac/admin/rbac-bootstrap-super-admin.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 2 | rbac-bootstrap-super-admin.spec.ts:92 | first user can use admin API | GET /admin/products | PARTIAL | storefront/auth.blood:3-11 admin fixture has admin=true  <!-- reachable entry is route registration only; no handler symbol verified -->| Test fixture provides this; no automatic bootstrap; no executed proof (no parity suite authored for `rbac/admin/rbac-bootstrap-super-admin.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 3 | rbac-bootstrap-super-admin.spec.ts:119 | concurrent first users: only one super admin | createUsersWorkflow | MISSING | —| Concurrent bootstrap logic; no executed proof (no parity suite authored for `rbac/admin/rbac-bootstrap-super-admin.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 4 | rbac-bootstrap-super-admin.spec.ts:131 | first batch all get super admin | createUsersWorkflow | MISSING | —| Bootstrap logic for first batch; no executed proof (no parity suite authored for `rbac/admin/rbac-bootstrap-super-admin.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 5 | rbac-bootstrap-super-admin.spec.ts:154 | super admin role from input | createUsersWorkflow | MISSING | —| Bootstrap logic with explicit role; no executed proof (no parity suite authored for `rbac/admin/rbac-bootstrap-super-admin.spec.ts` - absent from every upstream/parity/*/ranges.json)|

---

## Cluster 5: Policy CRUD (21 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-policies.spec.ts:30 | should create a policy | POST /rbac/policies | MISSING | p01_sql_policy.sql:569-637 `shop.p01_api_policies_create`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:30-54` in ranges.json but is not registered|
| 2 | rbac-policies.spec.ts:56 | should create a policy with metadata | POST /rbac/policies | MISSING | p01_sql_policy.sql:599 metadata field  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:56-78` in ranges.json but is not registered|
| 3 | rbac-policies.spec.ts:117 | should list all policies | GET /rbac/policies | MISSING | p01_sql_policy.sql:516-562 `shop.p01_api_policies_list`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:117-144` in ranges.json but is not registered|
| 4 | rbac-policies.spec.ts:146 | should filter by resource | GET /rbac/policies?resource= | MISSING | p01_sql_policy.sql:532-534 filter_resource  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring, query param mapping; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:146-166` in ranges.json but is not registered|
| 5 | rbac-policies.spec.ts:168 | should filter by operation | GET /rbac/policies?operation= | MISSING | p01_sql_policy.sql:535-537 filter_operation  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:168-188` in ranges.json but is not registered|
| 6 | rbac-policies.spec.ts:192 | should retrieve a policy by id | GET /rbac/policies/:id | MISSING | p01_sql_policy.sql:644-677 `shop.p01_api_policies_get`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:192-221` in ranges.json but is not registered|
| 7 | rbac-policies.spec.ts:225 | should update a policy | POST /rbac/policies/:id | MISSING | p01_sql_policy.sql:684-733 `shop.p01_api_policies_update`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:225-257` in ranges.json but is not registered|
| 8 | rbac-policies.spec.ts:259 | rejects changing key/resource/operation | POST /rbac/policies/:id | MISSING | p01_sql_policy.sql:695-697 rejects key/resource/operation  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:259-294` in ranges.json but is not registered|
| 9 | rbac-policies.spec.ts:296 | does not let actor widen to wildcard | POST /rbac/policies/:id | MISSING | p01_sql_policy.sql:695-697 key rejection  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; actor widening check not implemented; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` exists unregistered and its ranges stop at line 843, so this line is unproven by it too|
| 10 | rbac-policies.spec.ts:339 | should delete a policy | DELETE /rbac/policies/:id | MISSING | p01_sql_policy.sql:742-783 `shop.p01_api_policies_delete`  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:339-369` in ranges.json but is not registered|
| 11 | rbac-policies.spec.ts:371 | refuses to delete policy held by roles | DELETE /rbac/policies/:id | MISSING | p01_sql_policy.sql:769-776 holding_roles check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; error message should name roles; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:371-404` in ranges.json but is not registered|
| 12 | rbac-policies.spec.ts:406 | deletes once not held by any role | DELETE /rbac/policies/:id | MISSING | p01_sql_policy.sql:774-776 cardinality check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` covers `rbac/admin/rbac-policies.spec.ts:406-445` in ranges.json but is not registered|
| 13 | rbac-policies.spec.ts:447 | refuses to delete super admin policy | DELETE /rbac/policies/:id | MISSING | p01_sql_policy.sql:764-766 key = '*:*' check  <!-- citation void: p01_sql_policy.sql not present in this repo -->| Route wiring; no executed proof (suite not listed in upstream/confirmed.txt) - `rbac-admin-policies` exists unregistered and its ranges stop at line 843, so this line is unproven by it too|

---

## Cluster 6: Permission Caching (9 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-permission-caching.spec.ts:97 | tags cached role policies | GET /admin/products | MISSING | —  <!-- route is registered but no cited file exists -->| Cache layer with ROLE_LIST, POLICY_LIST, ROLE_POLICY_LIST, ROLE_ASSIGNMENT_LIST tags; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 2 | rbac-permission-caching.spec.ts:121 | reflects module service mutation | GET /admin/products | MISSING | —  <!-- route is registered but no cited file exists -->| Cache invalidation on module mutation; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 3 | rbac-permission-caching.spec.ts:133 | reflects unassign/reassign | GET /admin/products | MISSING | —  <!-- route is registered but no cited file exists -->| Cache invalidation on assignment changes; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 4 | rbac-permission-caching.spec.ts:155 | reflects detach/re-attach policy | DELETE/POST /rbac/roles/:id/policies | MISSING | —| Cache invalidation on policy detach/attach; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 5 | rbac-permission-caching.spec.ts:172 | reflects deleting the role | DELETE /rbac/roles/:id | MISSING | —| Cache invalidation on role delete; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 6 | rbac-permission-caching.spec.ts:180 | reflects updating the policy | module service update | MISSING | —| Cache invalidation on policy update; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 7 | rbac-permission-caching.spec.ts:196 | reflects role policies changing in covered_roles | GET /rbac/me/permissions | MISSING | —| Cache invalidation + route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 8 | rbac-permission-caching.spec.ts:221 | reflects newly created policy | GET /rbac/me/permissions | MISSING | —| Cache invalidation + route wiring; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 9 | rbac-permission-caching.spec.ts:238 | reflects new resource policy | module service | MISSING | —| Cache invalidation + resource registration; no executed proof (no parity suite authored for `rbac/admin/rbac-permission-caching.spec.ts` - absent from every upstream/parity/*/ranges.json)|

---

## Cluster 7: Field-Level Filtering (7 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-field-filtering.spec.ts:218 | processes through RBAC middleware | GET /admin/products/:id?fields= | MISSING | —  <!-- route is registered but no cited file exists -->| RBAC field-filtering middleware; no executed proof (no parity suite authored for `rbac/admin/rbac-field-filtering.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 2 | rbac-field-filtering.spec.ts:235 | handles prepareRetrieveQuery | GET /admin/products/:id | MISSING | —  <!-- route is registered but no cited file exists -->| Query integration with RBAC; no executed proof (no parity suite authored for `rbac/admin/rbac-field-filtering.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 3 | rbac-field-filtering.spec.ts:247 | verifies RBAC enforced | GET /admin/products/:id | COVERED | admin/admission.blood:38 admin boolean  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| Enforced via admin boolean, not RBAC policy; no executed proof (no parity suite authored for `rbac/admin/rbac-field-filtering.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 4 | rbac-field-filtering.spec.ts:277 | filters out unallowed fields | GET /admin/products/:id | MISSING | —  <!-- route is registered but no cited file exists -->| Response field filtering based on read permissions; no executed proof (no parity suite authored for `rbac/admin/rbac-field-filtering.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 5 | rbac-field-filtering.spec.ts:340 | fields present when permitted | GET /admin/products/:id | MISSING | —  <!-- route is registered but no cited file exists -->| Same as #4; no executed proof (no parity suite authored for `rbac/admin/rbac-field-filtering.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 6 | rbac-field-filtering.spec.ts:416 | filters link module relations | GET /admin/products?fields= | MISSING | —  <!-- route is registered but no cited file exists -->| Link module relation filtering; no executed proof (no parity suite authored for `rbac/admin/rbac-field-filtering.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 7 | rbac-field-filtering.spec.ts:503 | super admin performs all operations | GET/POST/DELETE /admin/products | COVERED | admin/admission.blood:38 admin boolean passes  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| None for super admin; but no field filtering for non-super-admin; no executed proof (no parity suite authored for `rbac/admin/rbac-field-filtering.spec.ts` - absent from every upstream/parity/*/ranges.json)|

---

## Cluster 8: Invite Token Redaction (6 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-invites.spec.ts:101 | listed only for assignable roles | GET /admin/invites | MISSING | —  <!-- route is registered but no cited file exists -->| Token redaction based on actor's assignable roles; no executed proof (no parity suite authored for `rbac/admin/rbac-invites.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 2 | rbac-invites.spec.ts:113 | listed for actor who can assign all roles | GET /admin/invites | MISSING | —  <!-- route is registered but no cited file exists -->| Same as #1; no executed proof (no parity suite authored for `rbac/admin/rbac-invites.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 3 | rbac-invites.spec.ts:126 | omitted when actor can't grant | GET /admin/invites/:id | MISSING | —  <!-- route is registered but no cited file exists -->| Same as #1; no executed proof (no parity suite authored for `rbac/admin/rbac-invites.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 4 | rbac-invites.spec.ts:141 | can't be requested through fields | GET /admin/invites?fields=token | MISSING | —  <!-- route is registered but no cited file exists -->| Token exclusion from fields parameter; no executed proof (no parity suite authored for `rbac/admin/rbac-invites.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 5 | rbac-invites.spec.ts:158 | rotated but not returned on resend | POST /admin/invites/:id/resend | MISSING | —  <!-- route is registered but no cited file exists -->| Token rotation without return; no executed proof (no parity suite authored for `rbac/admin/rbac-invites.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 6 | rbac-invites.spec.ts:181 | returned to creator | POST /admin/invites | COVERED | admin/access/invites.blood (api_post_invites)  <!-- implementation is Blood route code under admin/, not SQL in the loaded corpus -->| Existing invite creation returns token; but no role-based redaction for other actors; no executed proof (no parity suite authored for `rbac/admin/rbac-invites.spec.ts` - absent from every upstream/parity/*/ranges.json)|

---

## Cluster 9: Export Column Filtering (3 declarations)

| # | Spec line | Declaration | Method/Path | Status | Evidence | Still required |
|---|-----------|-------------|-------------|--------|----------|----------------|
| 1 | rbac-exports.spec.ts:107 | not export customer relations | POST /admin/customers/export | MISSING | —  <!-- route is registered but no cited file exists -->| Export column filtering based on read permissions; no executed proof (no parity suite authored for `rbac/admin/rbac-exports.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 2 | rbac-exports.spec.ts:154 | not export customer fields in orders | POST /admin/orders/export | MISSING | —  <!-- route is registered but no cited file exists -->| Same as #1; no executed proof (no parity suite authored for `rbac/admin/rbac-exports.spec.ts` - absent from every upstream/parity/*/ranges.json)|
| 3 | rbac-exports.spec.ts:171 | not export inventory levels | POST /admin/inventory-items/export | MISSING | —  <!-- route is registered but no cited file exists -->| Same as #1; no executed proof (no parity suite authored for `rbac/admin/rbac-exports.spec.ts` - absent from every upstream/parity/*/ranges.json)|

---

## Summary

| Status | Count | Percentage |
|--------|-------|------------|
| COVERED | 6 | 3.4% |
| PARTIAL | 107 | 61.1% |
| MISSING | 62 | 35.4% |
| **Total** | **175** | **100%** |

### COVERED declarations (10, audited 2026-12-31)

Each row was re-read on disk. The mechanism behind them is the admin boolean in
`admin/admission.blood` (Blood app code, staged by `run.sh:126`, not SQL loaded by
`install_commerce_schema`) or the self-access paths in `admin/access/staffroles.blood`.
The generic per-policy gate in `native/admin/lane-rbac-admin/10_authorization_gate.sql` is live too, but none of
the routes this lane declares is in its policy map (`native/admin/lane-rbac-admin/00_policy_map.sql:84-106`), so
it does not carry any row here. None of these rows has executed parity proof.

1. 1.5 Super Admin Protection row 55 (rbac-roles.spec.ts:2941)
2. 3.1 Core Route Authorization row 1 (rbac-authorize.spec.ts:155)
3. 3.1 Core Route Authorization row 2 (rbac-authorize.spec.ts:161)
4. 3.1 Core Route Authorization row 3 (rbac-authorize.spec.ts:167)
5. 3.1 Core Route Authorization row 4 (rbac-authorize.spec.ts:178)
6. 3.1 Core Route Authorization row 5 (rbac-authorize.spec.ts:187)
7. 3.1 Core Route Authorization row 6 (rbac-authorize.spec.ts:200)
8. Cluster 7 row 3 (rbac-field-filtering.spec.ts:247)
9. Cluster 7 row 7 (rbac-field-filtering.spec.ts:503)
10. Cluster 8 row 6 (rbac-invites.spec.ts:181)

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
