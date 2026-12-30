# P19 Declaration Ledger

One row per upstream declaration from 12 Medusa 2.25.6 integration spec files.
Status is honest: COVERED means a working HTTP route and cited native file implement the behavior; PARTIAL means the route exists but differs in mechanism or response shape; MISSING means no HTTP route exercises the behavior.

## Summary

| Status | Count |
|---|---:|
| COVERED | 27 |
| PARTIAL | 6 |
| MISSING | 22 |
| **Total** | **55** |

---

## Cluster 1: Workflow Engine Executions (12 declarations)

| # | Spec and line | Declaration | Method and path | Status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 1 | index.spec.ts:33 | Filter executions using q text search | GET /admin/workflows-executions?q={term} | MISSING | SQL: `native/admin/p19_workflow/p19_sql_reads.sql:15` `shop.p19_wf_list_filtered` and `p19_sql_policy.sql:11` `shop.p19_wf_list_with_filters` implement q filter. Not wired into dispatch. | Patch 1 in PATCHES.md: swap `shop.api_wf_list` to `shop.p19_wf_list_with_filters` in operations.blood for the workflow list route. |
| 2 | index.spec.ts:104 | Set step as failed | POST /admin/workflows-executions/:id/steps/failure | COVERED | `native/admin/ops/wfwrite.blood:51` calls `$flow/steps/failure` with 200, transitions to compensated. SQL: `native/admin/ops/51_wfwrite.sql` `shop.wf_action`. | None. |
| 3 | index.spec.ts:179 | Set step as successful | POST /admin/workflows-executions/:id/steps/success | COVERED | `native/admin/ops/wfwrite.blood:40` calls `$flow/steps/success` with 200, transitions to succeeded. SQL: `native/admin/ops/51_wfwrite.sql` `shop.wf_action`. | None. |
| 4 | index.spec.ts:254 | Subscribe to workflow SSE stream | GET /admin/workflows-executions/:id/subscribe | COVERED | `native/admin/ops/wfread.blood:59-74` opens SSE, verifies event-stream content type, cursor replay via Last-Event-ID. SQL: `native/admin/ops/50_wfread.sql` `shop.wf_replay_events`. | None. |
| 5 | manage.spec.ts:72 | Cancel a waiting execution | POST /admin/workflows-executions/:id/cancel | PARTIAL | `native/admin/ops/wfwrite.blood:46` cancels and verifies state=failed. Medusa expects state=reverted, status=cancelled, and `{acknowledgement:{hasFailed}}` wrapper. SQL: `p19_sql_reads.sql:114` `shop.p19_wf_cancel_response` adds wrapper but is not wired. | Patch 2 in PATCHES.md: swap cancel handler to `shop.api_p19_wf_cancel` or `shop.p19_api_wf_cancel_with_ack` in operations.blood. |
| 6 | manage.spec.ts:94 | 404 when nothing to cancel | POST /admin/workflows-executions/:id/cancel | COVERED | `native/admin/ops/wfwrite.blood:45` `call("second-admin", .Post, "$flow/cancel", 404, first)` verifies cross-tenant cancel returns 404. | None. |
| 7 | manage.spec.ts:101 | Retry failed compensations | POST /admin/workflows-executions/:id/compensation/retry | PARTIAL | `native/admin/ops/wfwrite.blood:53` retries and transitions to cancelled. Medusa expects `{acknowledgement:{hasFailed}}` wrapper. SQL: `p19_sql_reads.sql:144` `shop.p19_wf_retry_response` adds wrapper but is not wired. | Patch 2 in PATCHES.md: swap retry handler to `shop.api_p19_wf_retry` or `shop.p19_api_wf_retry_with_ack` in operations.blood. |
| 8 | manage.spec.ts:117 | Reject invalid status filter | GET /admin/workflows-executions?status=nope | MISSING | SQL: `p19_sql_reads.sql:8` `shop.p19_wf_valid_status` validates enum. `p19_sql_validate.sql:14` `shop.p19_wf_list_params` validates all params. Not wired into dispatch. | Patch 1 in PATCHES.md: wire `shop.p19_wf_list_with_filters` which validates status before querying. |
| 9 | rbac.spec.ts:86 | Forbid read-only role on cancel/retry | POST /admin/workflows-executions/:id/cancel, /compensation/retry | PARTIAL | `native/admin/ops/wfwrite.blood:24,38` shoppers get 403 via binary admin flag. Medusa uses scoped `workflow_execution:read` vs `workflow_execution:update` policies. SQL: `p19_sql_policy.sql:329` `shop.p19_cloud_rbac_check` implements policy lookup but only for cloud routes. | Native RBAC needs per-resource policy module. Binary admin flag is insufficient for Medusa parity. |
| 10 | rbac.spec.ts:96 | Forbid workflow_execution:read on run | POST /admin/workflows-executions/:id/run | PARTIAL | `native/admin/ops/wfwrite.blood:24` `call("alice", .Post, "$flow/run", 403, start)` denies shopper. Uses binary admin flag, not scoped `workflow_execution:read` policy. | Same as #9: per-resource RBAC module needed. |
| 11 | rbac.spec.ts:100 | Forbid wildcard-but-not-*:* on run | POST /admin/workflows-executions/:id/run | MISSING | No wildcard policy expansion exists in native. | Requires RBAC module with wildcard expansion (e.g. `workflow_execution:*` matches `workflow_execution:read`). |
| 12 | rbac.spec.ts:104 | Super admin passes policy check | POST /admin/workflows-executions/:id/run | COVERED | `native/admin/ops/wfwrite.blood:28` admin token successfully runs workflow. | None. |

---

## Cluster 2: Uploads (5 declarations)

| # | Spec and line | Declaration | Method and path | Status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 13 | upload.spec.ts:43 | Upload single file via multipart | POST /admin/uploads | PARTIAL | `native/admin/shipping/uploads.blood:6-11` accepts JSON `{"id","name","media_type","content"}`, not multipart form-data. Response uses `artifact` wrapper, not Medusa's `files` array. SQL: `native/admin/shipping/17_uploads.sql` `shop.upload_artifact_create`. | Multipart form-data parsing at transport layer. Response shape alignment to `{files:[{id,url}]}`. |
| 14 | upload.spec.ts:74 | Get file URL | GET /admin/uploads/:id | COVERED | `native/admin/shipping/uploads.blood:14-15` reads artifact with content. SQL: `native/admin/shipping/17_uploads.sql` `shop.upload_artifact`. | None. |
| 15 | upload.spec.ts:98 | Delete file | DELETE /admin/uploads/:id | COVERED | `native/admin/shipping/uploads.blood:25-27` deletes artifact, subsequent GET returns 404. | None. |
| 16 | presigned-urls.spec.ts:38 | Generate presigned URL | POST /admin/uploads/presigned-urls | PARTIAL | `native/admin/shipping/uploads.blood:31-45` generates one-time PUT URL. Response: `{url, filename}`. Medusa returns `{filename, extension, mime_type, size, url}`. SQL: `native/admin/shipping/17_uploads.sql:137` `shop.api_upload_grant`. | Response shape alignment to include extension, mime_type, size fields. |
| 17 | presigned-urls.spec.ts:66 | Reject invalid MIME type | POST /admin/uploads/presigned-urls | COVERED | `native/admin/shipping/17_uploads.sql:16` `shop.upload_valid_media` validates media_type format. `uploads.blood:31-45` exercises rejection. Validation helper: `p19_sql_validate.sql:176` `shop.p19_presigned_url_params`. | None. |

---

## Cluster 3: Store Settings (8 declarations)

| # | Spec and line | Declaration | Method and path | Status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 18 | store.spec.ts:49 | List stores with default currency | GET /admin/stores | COVERED | `native/admin/pricing/stores.blood:24-29` lists stores with supported_currencies. SQL: `native/admin/pricing/stores.sql` `shop.api_get_stores`, `shop.pricing_stores_document`. | None. |
| 19 | store.spec.ts:76 | Internal: skip listPricePreferences when currencies empty | (internal workflow) | MISSING | Not an HTTP endpoint. Tests internal `createStoresWorkflow` behavior. | Internal workflow hook; not testable via HTTP checks. |
| 20 | store.spec.ts:108 | Update store name and currencies | POST /admin/stores/:id | COVERED | `native/admin/pricing/stores.blood:23-29` updates name and currencies. SQL: `native/admin/pricing/stores.sql` `shop.api_post_stores_one`, `shop.pricing_stores_write`. | None. |
| 21 | store.spec.ts:136 | Fail update with no default currency | POST /admin/stores/:id | COVERED | `native/admin/pricing/stores.sql:438` `defaults <> 1 THEN PERFORM shop.reject(400)`. Validation helper: `p19_sql_validate.sql:233` `shop.p19_store_currencies_validate`. | None. |
| 22 | store.spec.ts:157 | Fail removing default currency without replacement | POST /admin/stores/:id | COVERED | Same check at `native/admin/pricing/stores.sql:438`. | None. |
| 23 | store.spec.ts:177 | Update currencies and default currency | POST /admin/stores/:id | COVERED | `native/admin/pricing/stores.sql:489-498` handles currency replacement with new default. | None. |
| 24 | store.spec.ts:209 | Update store currencies (jpy default) | POST /admin/stores/:id | COVERED | `native/admin/pricing/stores.blood:23` same update path. | None. |
| 25 | store.spec.ts:244 | Search stores with q | GET /admin/stores?q={term} | COVERED | `native/admin/pricing/stores.blood:24-29` `call("admin", .Get, "$stores?q=Renamed%20pricing%20store&limit=1", 200)` with count. SQL: `native/admin/pricing/stores.sql` `shop.pricing_stores_page`. | None. |

---

## Cluster 4: Store Locales (2 declarations)

| # | Spec and line | Declaration | Method and path | Status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 26 | locale.spec.ts:43 | Return store supported locales | GET /store/locales | COVERED | `native/sql/69_support.sql:46-57` `shop.locale_list` returns locales linked to tenant store with `{code, name}` shape. | None. |
| 27 | locale.spec.ts:66 | Empty array when no locales configured | GET /store/locales | COVERED | `native/sql/69_support.sql:49` `coalesce(jsonb_agg(...), '[]'::jsonb)` returns empty array when no locales. | None. |

---

## Cluster 5: Regions (10 declarations)

| # | Spec and line | Declaration | Method and path | Status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 28 | region/admin.spec.ts:47 | List regions | GET /admin/regions | COVERED | `native/admin/pricing/stores.blood:31-59` lists regions with name, currency_code, automatic_taxes, countries. SQL: `native/admin/pricing/stores.sql` `shop.api_get_regions`. | None. |
| 29 | region/admin.spec.ts:69 | List regions with q and order | GET /admin/regions?q=united&order=-currency_code | COVERED | `native/admin/pricing/stores.sql:540-557` `pricing_stores_page` supports q and order parameters. | None. |
| 30 | region/admin.spec.ts:91 | Get region by ID | GET /admin/regions/:id | COVERED | `native/admin/pricing/stores.sql:559-568` `shop.api_get_regions_one` returns region document. | None. |
| 31 | region/admin.spec.ts:105 | 404 on invalid region ID | GET /admin/regions/:id | COVERED | `native/admin/pricing/stores.blood:59` `call("admin", .Get, region_path, 404)` after delete. | None. |
| 32 | region/admin.spec.ts:119 | Create region | POST /admin/regions | COVERED | `native/admin/pricing/stores.blood:35-36` creates with name, currency_code. SQL: `native/admin/pricing/stores.sql` `shop.api_post_regions`, `shop.pricing_stores_region_write`. Validation: `p19_sql_validate.sql:314` `shop.p19_region_params`. | None. |
| 33 | region/admin.spec.ts:139 | Create region with tax inclusivity | POST /admin/regions | COVERED | `native/admin/pricing/stores.blood:42-49` sets `is_tax_inclusive:true`. SQL: `native/admin/pricing/stores.sql` `shop.pricing_stores_preference` creates price_preference row. | None. |
| 34 | region/admin.spec.ts:166 | Fail create with duplicate country | POST /admin/regions | COVERED | `native/admin/pricing/stores.sql:631-640` advisory lock + conflict detection raises BCREG. | None. |
| 35 | region/admin.spec.ts:187 | Update region | POST /admin/regions/:id | COVERED | `native/admin/pricing/stores.blood:42-49` updates countries, automatic_taxes, payment_providers, is_tax_inclusive. | None. |
| 36 | region/admin.spec.ts:207 | Update region tax inclusivity | POST /admin/regions/:id | COVERED | `native/admin/pricing/stores.blood:42-49` same update path with `is_tax_inclusive`. SQL: `native/admin/pricing/stores.sql` `shop.pricing_stores_preference`. | None. |
| 37 | region/store.spec.ts:39 | Store region get with payment_providers | GET /store/regions/:id?fields=*payment_providers | COVERED | `native/sql/63_regions.sql:140-149` `shop.store_region_document` expands payment_providers when requested in fields. | None. |

---

## Cluster 6: Cloud Announcements and Preferences (11 declarations)

| # | Spec and line | Declaration | Method and path | Status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 38 | announcements.spec.ts:81 | Require authentication for announcements | GET /admin/cloud/announcements | MISSING | SQL: `p19_sql_policy.sql:382` `shop.p19_cloud_get_announcements_with_rbac` enforces RBAC. No HTTP route registered. | Patch 3 in PATCHES.md: add route to routes.blood. |
| 39 | announcements.spec.ts:89 | Return published announcements from Medusa Cloud | GET /admin/cloud/announcements | MISSING | SQL: `p19_sql_policy.sql:209` `shop.p19_cloud_get_announcements` returns empty array (no cloud API integration). | Patch 3 in PATCHES.md: add route. Also needs real cloud API proxy for non-empty responses. |
| 40 | announcements.spec.ts:128 | Empty announcements when Cloud API errors | GET /admin/cloud/announcements | MISSING | SQL: `p19_sql_writes.sql:88` `shop.p19_cloud_announcements_list` returns empty gracefully. Not wired. | Patch 3 in PATCHES.md: add route. |
| 41 | announcements.spec.ts:140 | Empty announcements when Cloud unreachable | GET /admin/cloud/announcements | MISSING | Same as #40. SQL exists but route absent. | Patch 3 in PATCHES.md: add route. |
| 42 | announcements.spec.ts:156 | Require authentication for preferences | GET /admin/cloud/announcement-preferences | MISSING | SQL: `p19_sql_policy.sql:390` `shop.p19_cloud_get_preferences_with_rbac`. No route. | Patch 3 in PATCHES.md: add route. |
| 43 | announcements.spec.ts:164 | Default preferences all enabled | GET /admin/cloud/announcement-preferences | MISSING | SQL: `p19_sql_policy.sql:129` `shop.p19_cloud_get_announcement_preferences` returns `{security:true, feature:true, cloud:true}` when no rows. Also `p19_sql_writes.sql:26` `shop.p19_cloud_preferences_get`. Not wired. | Patch 3 in PATCHES.md: add route. |
| 44 | announcements.spec.ts:178 | Update single category keeping others | POST /admin/cloud/announcement-preferences | MISSING | SQL: `p19_sql_policy.sql:158` `shop.p19_cloud_update_announcement_preferences` upserts with merge. Also `p19_sql_writes.sql:54` `shop.p19_cloud_preferences_update`. Not wired. | Patch 3 in PATCHES.md: add route. |
| 45 | announcements.spec.ts:199 | Share preferences between users (org-scoped) | POST + GET /admin/cloud/announcement-preferences | MISSING | SQL: `p19_sql_policy.sql:115` `shop.p19_announcement_preferences` table is tenant-scoped (single row per tenant). Not wired. | Patch 3 in PATCHES.md: add route. |
| 46 | announcements.spec.ts:218 | Reject unknown categories | POST /admin/cloud/announcement-preferences | MISSING | SQL: `p19_sql_policy.sql:171` `body - known_categories <> '{}'::jsonb THEN PERFORM shop.reject(400)`. Also `p19_sql_validate.sql` validates categories. Not wired. | Patch 3 in PATCHES.md: add route. |
| 47 | announcements.spec.ts:230 | Only request enabled announcement types | GET /admin/cloud/announcements (after preference update) | MISSING | SQL: `p19_sql_policy.sql:224-232` builds enabled_types from preferences. Not wired. | Patch 3 in PATCHES.md: add route. |
| 48 | announcements.spec.ts:249 | No announcements when all categories disabled | GET /admin/cloud/announcements (all disabled) | MISSING | SQL: `p19_sql_policy.sql:235` `cardinality(enabled_types) = 0` returns empty. Also `p19_sql_writes.sql:101`. Not wired. | Patch 3 in PATCHES.md: add route. |

---

## Cluster 7: Cloud Auth Users (3 declarations)

| # | Spec and line | Declaration | Method and path | Status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 49 | cloud-auth-users.spec.ts:42 | Create new user when user does not exist | POST /cloud/auth/users | MISSING | SQL: `p19_sql_policy.sql:250` `shop.p19_cloud_auth_create_user` validates auth_context and creates user. No route. | Patch 4 in PATCHES.md: add route. Also needs JWT auth_context injection at transport layer. |
| 50 | cloud-auth-users.spec.ts:120 | Link existing user by email | POST /cloud/auth/users | MISSING | SQL: `p19_sql_policy.sql:294-302` checks for existing user by email and returns link response. No route. | Patch 4 in PATCHES.md: add route. Needs auth_context transport support. |
| 51 | cloud-auth-users.spec.ts:187 | Reject non-cloud identities | POST /cloud/auth/users | MISSING | SQL: `p19_sql_policy.sql:282` `provider IS DISTINCT FROM 'cloud' THEN PERFORM shop.reject(401)`. Also `p19_sql_writes.sql:113` `shop.p19_cloud_auth_user_create` always rejects 401. No route. | Patch 4 in PATCHES.md: add route. |

---

## Cluster 8: Cloud RBAC (4 declarations)

| # | Spec and line | Declaration | Method and path | Status | Evidence file and line | Still required |
|---|---|---|---|---|---|---|
| 52 | cloud/rbac.spec.ts:88 | Create cloud policies once | (internal policy seed) | MISSING | SQL: `p19_sql_policy.sql:329` `shop.p19_cloud_rbac_check` queries `public.role_policy` and `public.policy` for `cloud_announcement:read`/`update`. Policy seed data not inserted. | Patch 5 in PATCHES.md: INSERT policy rows into seed.sql. |
| 53 | cloud/rbac.spec.ts:100 | Forbid admin routes without cloud policies | GET /admin/cloud/announcements, GET/POST /admin/cloud/announcement-preferences | MISSING | SQL: `p19_sql_policy.sql:364` `shop.p19_cloud_rbac_enforce_read` rejects 403. No route wired. | Patches 3+5 in PATCHES.md: add routes and seed policies. |
| 54 | cloud/rbac.spec.ts:118 | Reader can read but not update preferences | GET 200, POST 403 /admin/cloud/announcement-preferences | MISSING | SQL: `p19_sql_policy.sql:373` `shop.p19_cloud_rbac_enforce_update` rejects 403 for non-policy holders. No route. | Patches 3+5 in PATCHES.md: add routes and seed policies. |
| 55 | cloud/rbac.spec.ts:141 | Super admin can update preferences | POST /admin/cloud/announcement-preferences | MISSING | SQL: `p19_sql_policy.sql:339` `COALESCE(is_admin, false) THEN RETURN true`. No route. | Patches 3+5 in PATCHES.md: add routes and seed policies. |

---

## Blockers to Full Parity

1. **Cloud routes not registered (18 declarations: #38-#55).** SQL functions exist in `p19_sql_policy.sql` and `p19_sql_writes.sql` but no HTTP routes in `operations.blood` or `routes.blood` dispatch to them. PATCHES.md Patches 3-5 document exact changes needed.

2. **Workflow q/status filters not wired (2 declarations: #1, #8).** SQL functions `shop.p19_wf_list_with_filters` and `shop.p19_wf_list_filtered` implement filtering but the dispatch table still points to `shop.api_wf_list`. PATCHES.md Patch 1.

3. **Cancel/retry acknowledgement wrappers not wired (2 declarations: #5, #7).** SQL functions `shop.p19_wf_cancel_response` and `shop.p19_wf_retry_response` add the Medusa-shaped `{acknowledgement:{hasFailed,hasFinished}}` wrapper. PATCHES.md Patch 2.

4. **No per-resource RBAC module (3 declarations: #9, #10, #11).** Native uses a binary admin flag. Medusa uses scoped policies like `workflow_execution:read`/`update` with wildcard expansion. Cloud RBAC SQL exists (`p19_sql_policy.sql:329`) but only for cloud routes.

5. **Upload format mismatch (1 declaration: #13).** Native accepts JSON artifacts, Medusa expects multipart form-data. Transport-layer change needed.

6. **No cloud identity provider (3 declarations: #49-#51).** Native manages login directly. Cloud auth user creation requires JWT auth_context injection at the transport layer.

7. **Internal workflow test (1 declaration: #19).** `store.spec.ts:76` tests internal `createStoresWorkflow` behavior, not an HTTP endpoint. Not testable via HTTP checks.
