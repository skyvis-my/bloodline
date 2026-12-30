# P19 Upstream Contracts — Workflow Engine, Uploads, Store Settings, Regions, Cloud Surface

Source: Medusa 2.25.6 pinned integration specs and route handlers.
Spec root: `/tmp/medusa-ref/integration-tests/http/__tests__`
Route root: `/tmp/medusa-ref/packages/medusa/src/api`

## Declaration Count

| Spec file | Declarations |
|---|---:|
| workflow-engine/admin/index.spec.ts | 4 |
| workflow-engine/admin/manage.spec.ts | 4 |
| workflow-engine/admin/rbac.spec.ts | 4 |
| upload/admin/upload.spec.ts | 3 |
| upload/admin/presigned-urls.spec.ts | 2 |
| store/admin/store.spec.ts | 8 |
| store/store/locale.spec.ts | 2 |
| region/admin/region.spec.ts | 9 |
| region/store/region.spec.ts | 1 |
| cloud/admin/announcements.spec.ts | 11 |
| cloud/admin/cloud-auth-users.spec.ts | 3 |
| cloud/admin/rbac.spec.ts | 4 |
| **Total** | **55** |

---

## Cluster 1: Workflow Engine Executions (12 declarations)

### 1.1 List and filter executions

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 1 | index.spec.ts:33 | should filter using q | GET | /admin/workflows-executions?q={term} | — | `{ workflow_executions: [{transaction_id, ...}], count, offset, limit }` | 200 |
| 8 | manage.spec.ts:117 | rejects a status that does not exist | GET | /admin/workflows-executions?status=nope | — | error body | 400 |

**Route handler**: `admin/workflows-executions/route.ts` — GET uses remote query with `filters`, `pagination`, `fields`.
**Validator**: `AdminGetWorkflowExecutionsParams` extends `createFindParams({offset:0, limit:100})` with `q`, `transaction_id`, `workflow_id`, `state`, `status` (enum: pending/running/waiting/compensating/succeeded/compensated/cancelled/failed), `parent_run_id`, `created_at`.
**DB invariant**: q filter matches against transaction_id text.

### 1.2 Get execution detail

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| — | (used in index.spec.ts:139) | get workflow execution detail | GET | /admin/workflows-executions/:workflow_id/:transaction_id | — | `{ workflow_execution: {state, ...} }` | 200 |

**Route handler**: `admin/workflows-executions/[id]/route.ts` — GET by id via remote query.

### 1.3 Step failure

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 2 | index.spec.ts:104 | should set step as failed | POST | /admin/workflows-executions/:workflow_id/steps/failure | `{ transaction_id, step_id }` | `{ success: true }` | 200 |

**Route handler**: `admin/workflows-executions/[workflow_id]/steps/failure/route.ts` — calls `setStepFailure` with idempotency key.
**Validator**: `AdminCreateWorkflowsAsyncResponse` — `{ transaction_id: str, step_id: str, response?: any, compensate_input?: any, action?: "invoke"|"save"|"resume" }`.
**DB invariant**: After setting step failure on an async step, workflow state transitions to REVERTED.

### 1.4 Step success

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 3 | index.spec.ts:179 | should set step as successful | POST | /admin/workflows-executions/:workflow_id/steps/success | `{ transaction_id, step_id }` | `{ success: true }` | 200 |

**Route handler**: `admin/workflows-executions/[workflow_id]/steps/success/route.ts` — calls `setStepSuccess`.
**DB invariant**: After setting step success on an async step, workflow state transitions to DONE.

### 1.5 Cancel execution

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 5 | manage.spec.ts:72 | cancels a waiting execution | POST | /admin/workflows-executions/:workflow_id/cancel | `{ transaction_id }` | `{ acknowledgement: { hasFailed: bool } }` | 200 |
| 6 | manage.spec.ts:94 | responds with 404 when there is nothing to cancel | POST | /admin/workflows-executions/:workflow_id/cancel | `{ transaction_id }` | error | 404 |

**Route handler**: `admin/workflows-executions/[workflow_id]/cancel/route.ts` — calls `workflowEngineService.cancel()`. Returns 404 if `!acknowledgement.exists`.
**DB invariant**: After cancel, execution state is "reverted", status is "cancelled", finished_at is set.

### 1.6 Retry compensation

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 7 | manage.spec.ts:101 | retries failed compensations | POST | /admin/workflows-executions/:workflow_id/compensation/retry | `{ transaction_id }` | `{ acknowledgement: { hasFailed: bool } }` | 200 |

**Route handler**: `admin/workflows-executions/[workflow_id]/compensation/retry/route.ts` — calls `retryCompensation`. Requires workflow_engine_v2 feature flag.
**DB invariant**: After retry, execution status becomes "compensated".

### 1.7 Run workflow

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 10 | rbac.spec.ts:96 | forbids a role holding workflow_execution:read | POST | /admin/workflows-executions/:workflow_id/run | `{ transaction_id?, input? }` | error | 403 |
| 11 | rbac.spec.ts:100 | forbids a role holding every operation wildcard but not *:* | POST | /admin/workflows-executions/:workflow_id/run | `{}` | error | 403 |
| 12 | rbac.spec.ts:104 | lets a super admin past the policy check | POST | /admin/workflows-executions/:workflow_id/run | `{}` | not 403 | not 403 |

**Route handler**: `admin/workflows-executions/[workflow_id]/run/route.ts` — calls `workflowEngineService.run()`.
**Validator**: `AdminCreateWorkflowsRun` — `{ input?: any, transaction_id?: str }`.

### 1.8 RBAC on cancel and retry

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 9 | rbac.spec.ts:86 | forbids a read-only role on cancel/retry | POST | /admin/workflows-executions/nope/cancel, /admin/workflows-executions/nope/compensation/retry | `{ transaction_id }` | error | 403 for reader, not 403 for allOps |

### 1.9 Subscribe (SSE)

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 4 | index.spec.ts:254 | should subscribe to a workflow and receive the response when it finishes | GET (SSE) | /admin/workflows-executions/:workflow_id/subscribe | — | text/event-stream | 200 |

**Route handler**: `admin/workflows-executions/[workflow_id]/subscribe/route.ts` — opens SSE stream, subscribes to workflow events, writes `event: {eventType}\ndata: {json}\n\n`.

---

## Cluster 2: Uploads (5 declarations)

### 2.1 Multipart upload

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 13 | upload.spec.ts:43 | uploads a single file successfully | POST | /admin/uploads | multipart form-data `files[]` | `{ files: [{ id: string, url: string }] }` | 200 |

**Route handler**: `admin/uploads/route.ts` — reads `req.files`, runs `uploadFilesWorkflow` with base64 content.
**Notes**: No files returns "No files were uploaded" INVALID_DATA error.

### 2.2 Get file URL

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 14 | upload.spec.ts:74 | gets a URL to the requested file successfully | GET | /admin/uploads/:id | — | `{ file: { url: string } }` | 200 |

**Route handler**: `admin/uploads/[id]/route.ts` — remote query for file entry, 404 if not found.
**Response shape**: `file.url` contains `/static/{fileKey}`.

### 2.3 Delete file

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 15 | upload.spec.ts:98 | deletes the specified file successfully | DELETE | /admin/uploads/:id | — | `{ id, object: "file", deleted: true }` | 200 |

**Route handler**: `admin/uploads/[id]/route.ts` — runs `deleteFilesWorkflow`.
**DB invariant**: After delete, GET /admin/uploads/:id returns 404 with message "File with key {key} not found".

### 2.4 Presigned URL generation

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 16 | presigned-urls.spec.ts:38 | should generate a signed URL to upload a file | POST | /admin/uploads/presigned-urls | `{ mime_type, originalname, size, access? }` | `{ filename, extension, mime_type, size, url, originalname }` | 200 |
| 17 | presigned-urls.spec.ts:66 | should return error when mime type is invalid | POST | /admin/uploads/presigned-urls | `{ mime_type: "" }` | `{ code: "invalid_data", type: "invalid_data", message: 'Invalid file type ""' }` | 400 |

**Route handler**: `admin/uploads/presigned-urls/route.ts` — validates MIME type, generates ULID filename, calls `fileProvider.getUploadFileUrls`.
**Validator**: `AdminUploadPreSignedUrl` — `{ originalname: str, mime_type: str, size: num, access: "public"|"private" (optional) }`.

---

## Cluster 3: Store Settings (8 declarations)

### 3.1 List stores

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 18 | store.spec.ts:49 | has created store with default currency | GET | /admin/stores | — | `{ stores: [{ id, name, default_sales_channel_id, supported_currencies: [{currency_code, is_default?}], created_at, updated_at }] }` | 200 |
| 25 | store.spec.ts:244 | supports searching of stores | GET | /admin/stores?q={term} | — | `{ stores: [...] }` | 200 |

**Route handler**: `admin/stores/route.ts` — remote query with filters and pagination.
**Validator**: `AdminGetStoresParams` — `q`, `id`, `name`, limit 50 default.

### 3.2 Update store

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 20 | store.spec.ts:108 | should update store | POST | /admin/stores/:id | `{ name, supported_currencies: [{currency_code, is_default?}] }` | `{ store: { name, supported_currencies } }` | 200 |
| 21 | store.spec.ts:136 | fails to update default currencies if there is no default one | POST | /admin/stores/:id | `{ supported_currencies: [{currency_code}] }` (no is_default) | `{ type: "invalid_data", message: "There should be a default currency set for the store" }` | 400 |
| 22 | store.spec.ts:157 | fails to remove default currency from currencies without replacing it | POST | /admin/stores/:id | `{ supported_currencies: [{currency_code: "dkk"}] }` | same as above | 400 |
| 23 | store.spec.ts:177 | successfully updates currencies and default currency | POST | /admin/stores/:id | `{ supported_currencies: [{currency_code, is_default?}] }` | `{ store: { id, name, supported_currencies, created_at, updated_at } }` | 200 |
| 24 | store.spec.ts:209 | successfully updates and store currencies | POST | /admin/stores/:id | `{ supported_currencies: [{currency_code, is_default?}] }` | `{ store: { id, default_sales_channel_id, name, supported_currencies, ... } }` | 200 |

**Route handler**: `admin/stores/[id]/route.ts` — POST runs `updateStoresWorkflow`.
**Validator**: `AdminUpdateStore` — `{ name?, supported_currencies?, supported_locales?, default_sales_channel_id?, default_region_id?, default_location_id?, metadata? }`.

### 3.3 Internal workflow test

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 19 | store.spec.ts:76 | should not call listPricePreferences when supported_currencies is empty | — | (internal createStoresWorkflow) | — | — | — |

**Notes**: This tests internal workflow behavior, not an HTTP endpoint. Verifies that `listPricePreferences` is not called when `supported_currencies` is empty.

---

## Cluster 4: Store Locales (2 declarations)

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 26 | locale.spec.ts:43 | should return store supported locales | GET | /store/locales | — | `{ locales: [{ code: "en-US", name: string }, ...] }` | 200 |
| 27 | locale.spec.ts:66 | should return empty array when no locales configured | GET | /store/locales | — | `{ locales: [] }` | 200 |

**Route handler**: `store/locales/route.ts` — queries store graph for `supported_locales.*` and `supported_locales.locale.*`, maps to `{ code, name }`.
**Auth**: Uses publishable key (store headers), not admin auth.

---

## Cluster 5: Regions (10 declarations)

### 5.1 Admin region list

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 28 | region.spec.ts:47 | should list regions | GET | /admin/regions | — | `{ regions: [{ name, id, currency_code, automatic_taxes, countries: [] }] }` | 200 |
| 29 | region.spec.ts:69 | should list the regions with q and order params | GET | /admin/regions?q=united&order=-currency_code | — | `{ regions: [...] }` ordered by currency_code desc | 200 |

**Validator**: `AdminGetRegionsParams` — `q`, `id`, `currency_code`, `name`, `created_at`, `updated_at`, `deleted_at`, limit 50.

### 5.2 Admin region get

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 30 | region.spec.ts:91 | should retrieve the region from ID | GET | /admin/regions/:id | — | `{ region: { id, ... } }` | 200 |
| 31 | region.spec.ts:105 | should throw an error when region ID is invalid | GET | /admin/regions/:id | — | `{ type: "not_found", message: "Region with id: {id} not found" }` | 404 |

### 5.3 Admin region create

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 32 | region.spec.ts:119 | should create a region | POST | /admin/regions | `{ name, currency_code }` | `{ region: { name, currency_code } }` | 200 |
| 33 | region.spec.ts:139 | should create a region with tax inclusivity setting | POST | /admin/regions | `{ name, currency_code, is_tax_inclusive: true }` | `{ region }` + price_preference created | 200 |
| 34 | region.spec.ts:166 | should fails to create when countries exists in different region | POST | /admin/regions | `{ name, currency_code, countries: ["us"] }` | `{ message: 'Countries with codes: "us" are already assigned to a region' }` | 400 |

**Validator**: `AdminCreateRegion` — `{ name: str, currency_code: str, countries?: str[], automatic_taxes?: bool, is_tax_inclusive?: bool, payment_providers?: str[], metadata? }`.
**DB invariant**: Tax inclusive create also creates a `price_preference` row with `attribute: "region_id"`, `value: region.id`, `is_tax_inclusive: true`.

### 5.4 Admin region update

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 35 | region.spec.ts:187 | should update a region | POST | /admin/regions/:id | `{ name, currency_code }` | `{ region: { name, currency_code } }` | 200 |
| 36 | region.spec.ts:207 | should update a region with tax inclusivity setting | POST | /admin/regions/:id | `{ is_tax_inclusive: true }` | updates price_preference | 200 |

**Validator**: `AdminUpdateRegion` — `{ name?, currency_code?, countries?, automatic_taxes?, is_tax_inclusive?, payment_providers?, metadata? }`.

### 5.5 Store region get

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 37 | region/store.spec.ts:39 | should list payment providers | GET | /store/regions/:id?fields=*payment_providers | — | `{ region: { payment_providers: [{ id }] } }` | 200 |

**Route handler**: `store/regions/[id]/route.ts` — remote query with fields from queryConfig.
**Auth**: Publishable key (store headers).
**DB invariant**: Payment providers are linked via remote link between region and payment modules.

---

## Cluster 6: Cloud Announcements and Preferences (11 declarations)

### 6.1 Authentication requirement

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 38 | announcements.spec.ts:81 | should require authentication (announcements) | GET | /admin/cloud/announcements | — | error | 401 |
| 42 | announcements.spec.ts:156 | should require authentication (preferences) | GET | /admin/cloud/announcement-preferences | — | error | 401 |

### 6.2 Get announcements

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 39 | announcements.spec.ts:89 | should return the published announcements from Medusa Cloud | GET | /admin/cloud/announcements | — | `{ announcements: [{ id, title, subtitle?, content?, image_url, type, link_url?, admin_path?, published_at }] }` | 200 |
| 40 | announcements.spec.ts:128 | should return no announcements when the Cloud API responds with an error | GET | /admin/cloud/announcements | — | `{ announcements: [] }` | 200 |
| 41 | announcements.spec.ts:140 | should return no announcements when the Cloud API can't be reached | GET | /admin/cloud/announcements | — | `{ announcements: [] }` | 200 |

**Notes**: Announcements are proxied from Medusa Cloud API. Cloud failures return empty list gracefully. The cloud API is called with `x-medusa-organization` header.

### 6.3 Announcement preferences

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 43 | announcements.spec.ts:164 | should enable every category by default | GET | /admin/cloud/announcement-preferences | — | `{ announcement_preferences: { security: true, feature: true, cloud: true } }` | 200 |
| 44 | announcements.spec.ts:178 | should update a category and keep the others | POST | /admin/cloud/announcement-preferences | `{ cloud: false }` | `{ announcement_preferences: { security: true, feature: true, cloud: false } }` | 200 |
| 45 | announcements.spec.ts:199 | should share the preferences between users | POST + GET (different users) | /admin/cloud/announcement-preferences | `{ security: false }` | preferences shared across org | 200 |
| 46 | announcements.spec.ts:218 | should reject unknown categories | POST | /admin/cloud/announcement-preferences | `{ marketing: false }` | error | 400 |
| 47 | announcements.spec.ts:230 | should only request the announcement types of the enabled categories | GET | /admin/cloud/announcements (after preference update) | — | cloud API called with `type[]` params matching enabled categories | 200 |
| 48 | announcements.spec.ts:249 | should not request announcements when every category is disabled | GET | /admin/cloud/announcements (all disabled) | — | `{ announcements: [] }`, no cloud API call | 200 |

**Notes**: Preferences are org-scoped (shared between users). Known categories: security, feature, cloud. When all disabled, no upstream call is made.

---

## Cluster 7: Cloud Auth Users (3 declarations)

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 49 | cloud-auth-users.spec.ts:42 | should create a new user when user doesn't exist | POST | /cloud/auth/users | `{}` (empty, uses auth_context from JWT) | `{ user: { id, email, first_name, last_name } }` | 200 |
| 50 | cloud-auth-users.spec.ts:120 | should link existing user to auth identity when email matches | POST | /cloud/auth/users | `{}` | `{ user: { id, email } }` (existing user) | 200 |
| 51 | cloud-auth-users.spec.ts:187 | should not allow non-cloud identities to create a user | POST | /cloud/auth/users | `{}` | error | 401 |

**Route handler**: `cloud/auth/users/route.ts` — checks auth_context for actor_id (reject if exists), email (required), provider (must be "cloud"). Creates user or links existing by email.
**DB invariant**: After creation, token refresh includes `actor_id` = new user id. After linking, existing auth identity's `app_metadata.user_id` is updated.

---

## Cluster 8: Cloud RBAC (4 declarations)

| # | Spec | Declaration | HTTP | Path | Body | Response | Status |
|---|---|---|---|---|---|---|---|
| 52 | cloud/rbac.spec.ts:88 | creates the cloud policies once | — | (internal policy script) | — | policies: `cloud_announcement:read`, `cloud_announcement:update` | — |
| 53 | cloud/rbac.spec.ts:100 | forbids the admin routes to an actor without cloud policies | GET | /admin/cloud/announcements, GET/POST /admin/cloud/announcement-preferences | — | error | 403 |
| 54 | cloud/rbac.spec.ts:118 | lets a reader read but not update the preferences | GET /admin/cloud/announcements, GET /admin/cloud/announcement-preferences | 200; POST /admin/cloud/announcement-preferences | `{ cloud: false }` | 403 |
| 55 | cloud/rbac.spec.ts:141 | lets a super admin update the preferences | POST | /admin/cloud/announcement-preferences | `{ cloud: false }` | success | 200 |

**Notes**: Cloud RBAC uses two policy keys: `cloud_announcement:read` and `cloud_announcement:update`. Reader role can GET but not POST. Outsider role (no cloud policies) gets 403 on all cloud routes.

---

## Response Shape Notes

### Workflow Execution common shapes

- **List response**: `{ workflow_executions: [...], count, offset, limit }` — paginated
- **Detail response**: `{ workflow_execution: { id, workflow_id, transaction_id, state, status, context, input, output, created_at, updated_at, deleted_at, finished_at } }`
- **Step action response**: `{ success: true }`
- **Cancel/Run/Retry response**: `{ acknowledgement: { exists?, hasFailed, hasFinished } }`
- **SSE subscribe**: `text/event-stream` with `event: {eventType}\ndata: {json}\n\n` frames

### Upload common shapes

- **Multipart upload**: `{ files: [{ id, url, mime_type?, access? }] }`
- **Get file**: `{ file: { id, url, ... } }`
- **Delete file**: `{ id, object: "file", deleted: true }`
- **Presigned URL**: `{ filename, extension, mime_type, size, url, originalname }`

### Store common shapes

- **List stores**: `{ stores: [{ id, name, default_sales_channel_id, supported_currencies, supported_locales, default_region_id, default_location_id, metadata, created_at, updated_at }], count, offset, limit }`
- **Update store**: `{ store: { ...same fields } }`
- **Supported currencies**: `[{ currency_code, is_default?, is_tax_inclusive? }]`

### Locale common shapes

- **Store locales**: `{ locales: [{ code, name }] }`

### Region common shapes

- **List regions**: `{ regions: [{ id, name, currency_code, automatic_taxes, countries, is_tax_inclusive, payment_providers, metadata, created_at, updated_at }], count, offset, limit }`
- **Get region**: `{ region: { ...same fields } }`
- **Create/Update region**: `{ region: { ...same fields } }`
- **Delete region**: `{ id, object: "region", deleted: true }`

### Cloud common shapes

- **Announcements**: `{ announcements: [{ id, title, subtitle?, content?, image_url?, type, link_url?, admin_path?, published_at }] }`
- **Announcement preferences**: `{ announcement_preferences: { security: bool, feature: bool, cloud: bool } }`
- **Cloud auth user**: `{ user: { id, email, first_name, last_name } }`
