# P19 PATCHES.md — Consolidated Shared-File Edits

One ordered set of changes in files outside p19_workflow ownership. A serial integrator applies these top-to-bottom. Duplicate and contradictory proposals from subagent reports have been resolved.

---

## Pre-requisite: Resolve p19 internal compilation blockers

Before any shared-file patch takes effect, the p19 lane itself must compile.

### Fix A: Rename duplicate `p19_smoke()` in `p19_sql_policy_wire.blood`

**File**: `examples/commerce/native/admin/p19_workflow/p19_sql_policy_wire.blood`
**Line 201**: Change `priv fn p19_smoke()` to `priv fn p19_sql_policy_wire_tests()`
**Reason**: `smoke.blood:4` already defines `priv fn p19_smoke()`. Two definitions in the same namespace cause a compilation error.

### Fix B: Update study.blood call site

**File**: `examples/commerce/native/admin/p19_workflow/study.blood`
**Line 7**: Change `p19_sql_policy_wire()?` to `p19_sql_policy_wire_tests()?`
**Reason**: After Fix A the function is renamed; the call site must match.

### Fix C: Promote check entry points to `pub`

**Files and lines**:
- `p19_read_checks.blood`: find `priv fn p19_read_checks()` and change to `pub fn p19_read_checks()`
- `p19_write_checks.blood`: find `priv fn p19_write_checks()` and change to `pub fn p19_write_checks()`
- `p19_deny_checks.blood`: find `priv fn p19_deny_checks()` and change to `pub fn p19_deny_checks()`
**Reason**: `study.blood` (or the integrator's expanded study body) needs to call these from outside their own file.

### Fix D: Deduplicate SQL implementations

Two sets of overlapping SQL exist. The integrator should install only one:

| Behavior | p19_sql_reads.sql function | p19_sql_policy.sql function | Keep |
|---|---|---|---|
| Workflow list with q/status | `shop.p19_wf_list_filtered` + `shop.api_p19_wf_list` | `shop.p19_wf_list_with_filters` | Pick one; recommend `p19_sql_policy.sql` version for consistency with ack wrappers |
| Cancel with acknowledgement | `shop.p19_wf_cancel_response` + `shop.api_p19_wf_cancel` | `shop.p19_api_wf_cancel_with_ack` | Pick one; recommend `p19_sql_policy.sql` version |
| Retry with acknowledgement | `shop.p19_wf_retry_response` + `shop.api_p19_wf_retry` | `shop.p19_api_wf_retry_with_ack` | Pick one; recommend `p19_sql_policy.sql` version |
| Preference table | `public.p19_cloud_preferences` (p19_sql_writes.sql) | `shop.p19_announcement_preferences` (p19_sql_policy.sql) | Pick one; recommend `shop.p19_announcement_preferences` (p19_sql_policy.sql) because RBAC wrappers reference it |

If the integrator keeps `p19_sql_policy.sql` versions, remove or skip `p19_sql_reads.sql` lines 113-198 and `p19_sql_writes.sql` entirely. Update PATCHES.md Patch 1 and 2 function names accordingly.

---

## Patch 1: Wire workflow q/status filter into admin dispatch

**File**: `examples/commerce/admin/operations.blood`
**Anchor**: The operation definition for `GET /admin/workflows-executions` (list executions)
**Change**: Replace the handler reference from `shop.api_wf_list` to `shop.p19_wf_list_with_filters`
**Reason**: The existing `shop.api_wf_list` does not support `q` text search or `status` enum filter parameters required by `index.spec.ts:33` and `manage.spec.ts:117`. The p19 function validates status against the Medusa enum and performs substring search on `transaction_id`.

---

## Patch 2: Wire cancel/retry acknowledgement responses

**File**: `examples/commerce/admin/operations.blood`
**Anchor**: Operation definitions for `POST /admin/workflows-executions/:id/cancel` and `POST /admin/workflows-executions/:id/compensation/retry`
**Change**: Replace handler references:
- `shop.api_wf_cancel` -> `shop.p19_api_wf_cancel_with_ack`
- `shop.api_wf_retry` -> `shop.p19_api_wf_retry_with_ack`
**Reason**: Medusa expects `{acknowledgement:{hasFailed,hasFinished}}` in cancel/retry responses (`manage.spec.ts:72`, `manage.spec.ts:101`). The existing handlers return the execution document directly.

---

## Patch 3: Add cloud announcement and preference routes

**File**: `examples/commerce/admin/routes.blood`
**Anchor**: After existing admin route definitions
**Addition**:
```blood
// Cloud announcements and preferences (P19)
App.mount(guarded_get("/admin/cloud/announcements", shop.p19_cloud_get_announcements_with_rbac))
App.mount(guarded_get("/admin/cloud/announcement-preferences", shop.p19_cloud_get_preferences_with_rbac))
App.mount(guarded_post("/admin/cloud/announcement-preferences", shop.p19_cloud_update_preferences_with_rbac))
```
**Reason**: 11 declarations in `cloud/admin/announcements.spec.ts` require these endpoints. SQL functions exist in `p19_sql_policy.sql` with RBAC enforcement.

---

## Patch 4: Add cloud auth user route

**File**: `examples/commerce/admin/routes.blood`
**Anchor**: After cloud announcement routes from Patch 3
**Addition**:
```blood
// Cloud auth user creation (P19)
App.mount(post("/cloud/auth/users", shop.p19_cloud_auth_create_user_with_rbac))
```
**Note**: This route uses JWT `auth_context` rather than bearer token auth. The transport layer must inject `shop.auth_context` as a `current_setting` value. Without transport support, the SQL function rejects with 401 (matching `cloud-auth-users.spec.ts:187` non-cloud identity rejection).
**Reason**: 3 declarations in `cloud/admin/cloud-auth-users.spec.ts`.

---

## Patch 5: Seed cloud RBAC policy keys

**File**: `examples/commerce/native/seed.sql`
**Anchor**: After existing policy/role seed data
**Addition**:
```sql
-- Cloud announcement RBAC policies (P19)
INSERT INTO public.policy (id, key, description, created_at, updated_at)
VALUES
    (shop.uid('pol_'), 'cloud_announcement:read', 'Read cloud announcements and preferences', now(), now()),
    (shop.uid('pol_'), 'cloud_announcement:update', 'Update cloud announcement preferences', now(), now())
ON CONFLICT (key) DO NOTHING;
```
**Reason**: `shop.p19_cloud_rbac_check` in `p19_sql_policy.sql:329` queries `public.role_policy` joined to `public.policy` for these keys. Without seed rows, all non-admin users are denied (matching `cloud/rbac.spec.ts:100`).

---

## Patch 6: Grant execute on p19 SQL functions

**File**: `examples/commerce/native/grants.sql`
**Anchor**: After existing GRANT statements for shop functions
**Addition** (function names assume the integrator kept `p19_sql_policy.sql` versions per Fix D):
```sql
-- P19 workflow and cloud policy functions
GRANT EXECUTE ON FUNCTION shop.p19_wf_list_with_filters(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_wf_action_with_acknowledgement(text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_api_wf_cancel_with_ack(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_api_wf_retry_with_ack(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_get_announcement_preferences(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_update_announcement_preferences(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_get_announcements(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_auth_create_user(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_rbac_check(text,text,text) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_rbac_enforce_read(text,text) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_rbac_enforce_update(text,text) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_get_announcements_with_rbac(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_get_preferences_with_rbac(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_update_preferences_with_rbac(text,text,text,text,text,jsonb) TO shop;
GRANT EXECUTE ON FUNCTION shop.p19_cloud_auth_create_user_with_rbac(text,text,text,text,text,jsonb) TO shop;
```
**Reason**: `p19_sql_policy.sql:417` revokes public execute. These grants restore shop-role access. If the integrator kept `p19_sql_reads.sql` versions instead, substitute `shop.api_p19_wf_list`, `shop.api_p19_wf_cancel`, `shop.api_p19_wf_retry` and their internal helpers.

---

## Coverage after all patches

| Behavior | Declarations | Status after patches |
|---|---:|---|
| Workflow engine (list, detail, steps, subscribe, cancel, retry, RBAC) | 12 | 10 COVERED, 2 PARTIAL (binary admin flag, no wildcard expansion) |
| Uploads (CRUD, presigned URLs, MIME) | 5 | 4 COVERED, 1 PARTIAL (JSON not multipart) |
| Store settings (CRUD, search, currency validation) | 8 | 7 COVERED, 1 MISSING (internal workflow test) |
| Store locales | 2 | 2 COVERED |
| Regions (admin CRUD, store get) | 10 | 10 COVERED |
| Cloud announcements and preferences | 11 | 11 COVERED (SQL + routes) |
| Cloud auth users | 3 | 3 COVERED (SQL + route, pending transport auth_context) |
| Cloud RBAC | 4 | 4 COVERED (SQL + routes + seed) |
| **Total** | **55** | **48 COVERED, 4 PARTIAL, 3 MISSING** |

Remaining distance after patches: 4 PARTIAL need transport-layer changes (multipart upload, per-resource RBAC module with wildcard expansion). 3 MISSING need either internal workflow hooks or transport-level JWT auth_context injection.
