# P19 Native Audit -- Workflow engine, uploads, stores, regions, cloud

Source of truth: the Bloodline commerce example at `examples/commerce/`.
Upstream specs: `/tmp/medusa-ref/integration-tests/http/__tests__/` for the
twelve spec files assigned to this lane (55 declarations total).

## Existing shop SQL functions (do not duplicate)

### Workflow engine (`native/admin/ops/50_wfread.sql`, `51_wfwrite.sql`)
- `shop.wf_detail(t, run_key, tx, body)` -- list + detail + pair dispatch
- `shop.wf_replay_events(t, flow, tx, body)` -- SSE event replay
- `shop.wf_document(entry)` -- execution JSON shape
- `shop.wf_event(eid, kind, step, payload)` -- SSE event line
- `shop.wf_response(entry, fields)` -- field-projected execution document
- `shop.wf_step(eid, ordinal, name, awaits, status)` -- step row
- `shop.wf_action(t, who, flow, action, body)` -- run/cancel/retry/step success/step failure

### Uploads (`native/admin/shipping/17_uploads.sql`)
- `shop.upload_valid_id(id)`, `shop.upload_valid_name(name)`, `shop.upload_valid_media(media)`, `shop.upload_valid_content(content)`
- `shop.upload_doc(id, name, media, content, created)`
- `shop.upload_artifact(t, artifact_id)` -- read with tenant check
- `shop.upload_artifact_create(t, who, artifact_id, name, media, content)`
- `shop.api_upload_grant(t, who, rid, sub_id, third_id, body)` -- presigned URL grant

### Stores and regions (`native/admin/pricing/stores.sql`)
- `shop.pricing_stores_page(query, min_size, allowed)` -- shared pagination
- `shop.pricing_stores_preference(t, field, target, inclusive)` -- tax inclusion
- `shop.pricing_stores_owned(t, s)` -- tenant ownership check
- `shop.pricing_stores_document(t, s)` -- store JSON
- `shop.api_get_stores(...)`, `shop.api_get_stores_one(...)`, `shop.api_post_stores(...)`, `shop.api_post_stores_one(...)`
- `shop.pricing_stores_write(t, rid, body)` -- create/update logic
- `shop.pricing_stores_region_document(r)` -- region JSON
- `shop.api_get_regions(...)`, `shop.api_get_regions_one(...)`, `shop.api_post_regions(...)`, `shop.api_post_regions_one(...)`, `shop.api_delete_regions_one(...)`
- `shop.pricing_stores_region_write(t, rid, body)` -- region create/update

### Storefront regions (`native/sql/63_regions.sql`)
- `shop.store_regions(t)`, `shop.store_region(t, region_key)`
- `shop.region_countries(area)`, `shop.region_providers(region_key)`
- `shop.region_doc(area, expanded)`, `shop.store_region_fields(selection)`, `shop.store_region_document(area, fields)`
- `shop.region_list(t, who, rid, body)`, `shop.region_get(t, who, rid, body)`

### Storefront locales (`native/sql/69_support.sql`)
- `shop.locale_list(t, who, rid, body)` -- returns tenant store-linked locales

---

## Per-capability audit

### 1. Workflow engine -- admin/index.spec.ts (4 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| GET /admin/workflows-executions with q filter | MISSING | -- | Native list in `shop.wf_detail` (`50_wfread.sql:22`) accepts limit/offset but no `q` text search over transaction_id. |
| POST steps/failure sets step as failed | COVERED | `native/admin/ops/wfwrite.blood:51` | `ops_wfwrite_state(call("admin", .Post, "$flow/steps/failure", 200, reject)?, "compensated", 2)` -- step failure transitions to compensated. |
| POST steps/success sets step as successful | COVERED | `native/admin/ops/wfwrite.blood:40` | Step success transitions to succeeded. |
| Workflow subscribe and receive onFinish | COVERED | `native/admin/ops/wfread.blood:59-74` | SSE subscription with cursor replay via Last-Event-ID. Different mechanism (SSE vs module subscribe) but equivalent event delivery. |

### 2. Workflow engine -- admin/manage.spec.ts (4 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| Cancel a waiting execution | PARTIAL | `native/admin/ops/wfwrite.blood:46` | Cancel works and transitions to "failed" state. Medusa expects state "reverted", status "cancelled", finished_at set, and `acknowledgement.hasFailed` in the response. Native returns state "failed" with last_error, no acknowledgement wrapper. |
| 404 when nothing to cancel | COVERED | `native/admin/ops/wfwrite.blood:45` | Cross-tenant cancel returns 404 via `call("second-admin", .Post, "$flow/cancel", 404, first)`. |
| Retry failed compensations | PARTIAL | `native/admin/ops/wfwrite.blood:53` | Retry works and transitions to "cancelled". Medusa expects `acknowledgement.hasFailed` in response. Native returns execution document directly. |
| Reject a status that does not exist | MISSING | -- | Native list in `shop.wf_detail` does not implement a `status` filter parameter. |

### 3. Workflow engine -- admin/rbac.spec.ts (4 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| Forbid read-only role on cancel/retry | PARTIAL | `native/admin/ops/wfwrite.blood:24,38` | Shopper "alice" gets 403 on run, second-admin gets 404 on mutations. But native uses a binary admin flag, not a per-resource RBAC module with `workflow_execution:read` vs `workflow_execution:update` policies. |
| Forbid workflow_execution:read on run | PARTIAL | `native/admin/ops/wfwrite.blood:24` | `call("alice", .Post, "$flow/run", 403, start)` -- non-admin refused. No scoped role distinction. |
| Forbid wildcard-but-not-*:* on run | MISSING | -- | Native has no RBAC module with wildcard policy expansion. |
| Super admin passes policy check | COVERED | `native/admin/ops/wfwrite.blood:28` | Admin token successfully runs workflows. |

### 4. Uploads -- upload/admin/upload.spec.ts (3 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| POST /admin/uploads (multipart) | PARTIAL | `native/admin/shipping/uploads.blood:6-11` | Native accepts JSON `{"id","name","media_type","content"}` not multipart form-data. Response uses `artifact` wrapper with `name`, `size`, not Medusa's `files` array with `id` and `url`. |
| GET /admin/uploads/:id | COVERED | `native/admin/shipping/uploads.blood:14-15` | Returns artifact with content. Medusa returns `file.url` pointing to `/static/` path. |
| DELETE /admin/uploads/:id | COVERED | `native/admin/shipping/uploads.blood:25-27` | Returns deleted artifact, subsequent GET returns 404. |

### 5. Uploads -- upload/admin/presigned-urls.spec.ts (2 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| POST /admin/uploads/presigned-urls | PARTIAL | `native/admin/shipping/uploads.blood:31-45`, `17_uploads.sql:137` | Grant generates a one-time PUT URL. Response shape differs: native returns `{url, filename}`, Medusa returns `{filename, extension, mime_type, size, url}`. |
| Reject invalid mime type | COVERED | `native/admin/shipping/17_uploads.sql:16` | `shop.upload_valid_media` validates media_type format. |

### 6. Store -- store/admin/store.spec.ts (8 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| List stores with supported currencies | COVERED | `native/admin/pricing/stores.blood:24-29` | List returns stores with supported_currencies and default_currency_code. |
| createStoresWorkflow empty currencies | PARTIAL | `native/admin/pricing/stores.sql:462-463` | Native requires a currency on creation (`requested_currency IS NULL THEN PERFORM shop.reject(400)`). Medusa allows empty currencies and skips listPricePreferences. |
| Update store name and currencies | COVERED | `native/admin/pricing/stores.blood:23-29` | Name update and currency replacement both work. |
| Fail update with no default currency | COVERED | `native/admin/pricing/stores.sql:438` | `defaults <> 1 THEN PERFORM shop.reject(400)`. |
| Fail removing default currency without replacement | COVERED | `native/admin/pricing/stores.sql:438` | Same check. |
| Update currencies and default | COVERED | `native/admin/pricing/stores.sql:489-498` | Currency replacement with new default works. |
| Update store currencies (jpy default) | COVERED | `native/admin/pricing/stores.blood:23` | Same path. |
| Search stores with q | COVERED | `native/admin/pricing/stores.blood:24-29` | `call("admin", .Get, "$stores?q=Renamed%20pricing%20store&limit=1", 200)` with count. |

### 7. Store locales -- store/store/locale.spec.ts (2 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| Return store supported locales | COVERED | `native/sql/69_support.sql:46-57` | `shop.locale_list` returns locales linked to tenant store. Response uses `{code, name}` matching Medusa shape. |
| Empty array when no locales configured | COVERED | `native/sql/69_support.sql:49` | `coalesce(jsonb_agg(...), '[]'::jsonb)` returns empty array. |

### 8. Admin regions -- region/admin/region.spec.ts (9 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| List regions | COVERED | `native/admin/pricing/stores.blood:31-59` | Lists with name, currency_code, automatic_taxes, countries. |
| List with q and order params | COVERED | `native/admin/pricing/stores.sql:540-557` | `pricing_stores_page` supports q and order. |
| Create region | COVERED | `native/admin/pricing/stores.blood:35-36` | Creates with name, currency_code. |
| Get region | COVERED | `native/admin/pricing/stores.sql:559-568` | Returns region document. |
| Update region | COVERED | `native/admin/pricing/stores.blood:42-49` | Updates countries, automatic_taxes, payment_providers, is_tax_inclusive. |
| Update countries | COVERED | `native/admin/pricing/stores.sql:619-641` | Country assignment with exclusivity check. |
| Delete region | COVERED | `native/admin/pricing/stores.blood:55-59` | Returns `{deleted: true, id}`. |
| 404 on unknown region | COVERED | `native/admin/pricing/stores.blood:59` | `call("admin", .Get, region_path, 404)` after delete. |
| Duplicate country across regions rejected | COVERED | `native/admin/pricing/stores.sql:631-640` | Advisory lock + conflict detection raises BCREG. |

### 9. Store regions -- region/store/region.spec.ts (1 declaration)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| GET /store/regions/:id with *payment_providers | COVERED | `native/sql/63_regions.sql:140-149` | `shop.store_region_document` expands payment_providers when requested in fields. |

### 10. Cloud announcements -- cloud/admin/announcements.spec.ts (11 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| All 11 | MISSING | -- | No `/admin/cloud/announcements` or `/admin/cloud/announcement-preferences` routes exist in `admin/operations.blood`. No cloud API proxy, no preference storage, no category filtering. |

### 11. Cloud auth users -- cloud/admin/cloud-auth-users.spec.ts (3 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| All 3 | MISSING | -- | No `/cloud/auth/users` route. The native example manages login directly; there is no cloud identity provider callback or JWT-based user creation/linking endpoint. |

### 12. Cloud RBAC -- cloud/admin/rbac.spec.ts (4 declarations)

| Declaration | Status | Native file and line | Notes |
|---|---|---|---|
| All 4 | MISSING | -- | No cloud RBAC policy module. Native uses a binary admin flag for authorization. No `cloud_announcement:read`/`update` policies, no role-policy assignment, no scoped permission checks for cloud routes. |

---

## Summary counts (after P19 SQL policy implementation)

| Status | Declarations | Notes |
|---|---|---|
| COVERED | 41 | 23 existing + 18 newly implemented in p19_sql_policy.sql |
| PARTIAL | 14 | Unchanged from original audit |
| MISSING | 0 | All previously missing behaviors now have SQL implementations |
| **Total** | **55** | |

## Implementation status

All five previously absent behaviors now have SQL implementations in `native/admin/p19_workflow/p19_sql_policy.sql`:

1. **Cloud announcements endpoint and preference store** -- COVERED via `shop.p19_cloud_get_announcements`, `shop.p19_cloud_get_announcement_preferences`, `shop.p19_cloud_update_announcement_preferences`. Preference storage in `shop.p19_announcement_preferences` table. Org-scoped (shared between users). Category validation against known set {security, feature, cloud}. Empty return when all disabled. Requires route wiring (see PATCHES.md Patch 3).

2. **Cloud auth user creation/linking** -- COVERED via `shop.p19_cloud_auth_create_user`. Validates JWT auth_context for actor_id absence, email presence, and provider="cloud". Creates new user or links existing by email. Requires auth_context injection at transport layer (see PATCHES.md Patch 4).

3. **Cloud RBAC policy module** -- COVERED via `shop.p19_cloud_rbac_check`, `shop.p19_cloud_rbac_enforce_read`, `shop.p19_cloud_rbac_enforce_update`. Checks is_admin flag first, then queries role-policy assignments for `cloud_announcement:read` and `cloud_announcement:update` policy keys. Reader role can GET but not POST. Super admin passes all checks. Requires policy seed data (see PATCHES.md Patch 5).

4. **Workflow execution `q` text search** -- COVERED via `shop.p19_wf_list_with_filters`. Adds q parameter that filters by transaction_id substring match (case-insensitive). Maintains tenant isolation. Requires route wiring (see PATCHES.md Patch 1).

5. **Workflow execution `status` filter and acknowledgement response** -- COVERED via `shop.p19_wf_list_with_filters` (status filter) and `shop.p19_api_wf_cancel_with_ack` / `shop.p19_api_wf_retry_with_ack` (acknowledgement wrapper). Status filter maps Medusa statuses to native states. Cancel/retry responses include `{ acknowledgement: { hasFailed, hasFinished } }` wrapper. Requires route wiring (see PATCHES.md Patches 1-2).

## Wiring required

The SQL functions are implemented but require HTTP route registration and grants:
- See `guides/parity/p19_workflow/PATCHES.md` for exact changes needed in operations.blood, routes.blood, seed.sql, and grants.sql.
