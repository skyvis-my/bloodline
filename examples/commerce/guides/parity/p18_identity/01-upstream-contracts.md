# p18 Identity -- Upstream Contracts (Medusa 2.25.6)

Exhaustive extraction of every `it`/`test`/`it.each` declaration in the eight
spec files assigned to lane p18. Each row records the spec file, line,
declaration name, HTTP method and path, request body shape, asserted response
fields and status codes, and any database or workflow invariant.

Source revision: `099ee0fc6e36300f7b5d654fbfd157ab573014e9` (Medusa 2.25.6).

## Cluster 1 -- Users (user/admin/user.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status | Invariants |
|---|------|-------------|---------------|--------------|----------------|--------|------------|
| 1 | 38 | should return user by id | GET /admin/users/:id | -- | `{ user: { id, email, created_at, updated_at } }` | 200 | User exists from beforeAll |
| 2 | 55 | should list users | GET /admin/users | -- | `{ users: [{ id, email, created_at, updated_at }] }` | 200 | At least the admin user |
| 3 | 72 | should list users that match the free text search | GET /admin/users?q=member, then ?q=user | -- | `{ users: [...] }` | 200 | q=member returns 0; q=user returns 1 |
| 4 | 96 | should update a user | POST /admin/users/:id | `{ first_name, last_name }` | `{ user: { id, created_at, updated_at, first_name, last_name } }` | 200 | Name fields persisted |
| 5 | 118 | should update the authenticated user | POST /admin/users/me | `{ first_name, last_name }` | `{ user: { id, first_name, last_name } }` | 200 | GET /admin/users/me confirms update |
| 6 | 143 | Deletes a user and its auth identity when the user is the only associated actor | DELETE /admin/users/:id | -- | `{ id, object: "user", deleted: true }` | 200 | Auth identity cascade-deleted; emailpass auth returns 401; provider identities empty |
| 7 | 191 | Keeps the auth identity when another non-null actor type is still associated | DELETE /admin/users/:id | -- | `{ id, object: "user", deleted: true }` | 200 | Auth identity kept; user_id set to null; customer_id preserved; provider identity still exists |
| 8 | 253 | refuses to delete a user whose roles the actor can't grant | DELETE /admin/users/:id | -- | error or `{ id, object, deleted }` | 403/200 | RBAC: deleter with user:delete can delete withoutRoles but not superAdmin |
| 9 | 295 | throws if you attempt to delete your own user | DELETE /admin/users/:id | -- | `{ message: "A user cannot delete itself" }` | 400 | Self-delete refused |
| 10 | 307 | (skipped) Deletes a user and their analytics config | DELETE /admin/users/:id | -- | `{ id, object, deleted }` | 200 | Skipped -- analytics not in 2.0 |
| 11 | 347 | lists the auth providers the user can authenticate with | GET /admin/users/:id/auth-providers | -- | `{ providers: ["emailpass"] }` | 200 | emailpass provider listed |
| 12 | 357 | returns an empty list for a user without an auth identity | GET /admin/users/:id/auth-providers | -- | `{ providers: [] }` | 200 | No auth identity means empty providers |
| 13 | 374 | returns a token that the user can use to reset their password | POST /admin/users/:id/reset-password | `{}` | `{ token: <string> }` | 200 | Token usable at /auth/user/emailpass/update; new password logs in |
| 14 | 413 | throws when the user does not exist | POST /admin/users/:id/reset-password | `{}` | `{ message: "User with id: usr_does-not-exist was not found" }` | 404 | Non-existent user |
| 15 | 428 | refuses to issue a token for another actor's login that shares the user's email | POST /admin/users/:id/reset-password | `{}` | `{ message: "User with id: <id> has no emailpass login" }` | 400 | Customer emailpass exists but user has no emailpass provider |
| 16 | 463 | refuses to issue a token for a user whose roles the actor can't grant | POST /admin/users/:id/reset-password | `{}` | `{ token }` or 403 | 403/200 | RBAC: updater with user:update can reset withoutRoles but not superAdmin |
| 17 | 531 | (skipped) Doesn't fail to fetch user when resetting password for an unknown email | POST /admin/users/password-token | `{ email }` | `""` | 204 | Skipped -- legacy V1 |
| 18 | 539 | (skipped) Doesn't fail when generating password reset token | POST /admin/users/password-token | `{ email }` | `""` | 204 | Skipped -- legacy V1 |
| 19 | 551 | (skipped) Resets the password given a valid token | POST /admin/users/reset-password | `{ token, email, password }` | `{ user }` | 200 | Skipped -- legacy V1 |
| 20 | 596 | (skipped) Resets the password given a valid token without including email | POST /admin/users/reset-password | `{ token, password }` | `{ user }` | 200 | Skipped -- legacy V1 |
| 21 | 639 | (skipped) Fails to Reset the password given an invalid token | POST /admin/users/reset-password | `{ token, email, password }` | `{ message: "invalid token" }` | 400 | Skipped -- legacy V1 |
| 22 | 658 | should fail to create user with non-existent role | workflow (create-users-workflow) | `{ users: [{ email, roles: [{ role_id }] }] }` | error message contains role_id | throws | Non-existent role rejected |
| 23 | 679 | should create user with valid role | workflow (create-users-workflow) | `{ users: [{ email, roles: [{ role_id }] }] }` | users array of length 1 | success | Super admin role exists |
| 24 | 710 | should create user with scoped roles | workflow (create-users-workflow) | `{ users: [{ email, roles: [{ role_id, scopes }] }] }` | 2 role assignments | success | One assignment per scope |
| 25 | 854 | should allow creating a user with roles whose policies the actor holds | workflow | `{ users, rbac_context }` | result length 1 | success | Actor holds required policies |
| 26 | 864 | should reject creating a user with roles whose policies the actor does not hold | workflow | `{ users, rbac_context }` | error "You do not have permission to assign these roles" | throws | User not created |
| 27 | 880 | should only allow a scoped actor to assign roles within the scope they act in | workflow | `{ users, rbac_context }` | result or error | mixed | Scoped actor limited to own scope |
| 28 | 907 | should skip the validation when no rbac_context is provided | workflow | `{ users }` | result length 1 | success | No context bypasses validation |
| 29 | 1039 | should list roles for a user | GET /admin/users/:id/roles | -- | `{ roles: [{ id }, ...], count: 2 }` | 200 | Two assigned roles listed |
| 30 | 1072 | should return empty array for user with no roles | GET /admin/users/:id/roles | -- | `{ roles: [], count: 0 }` | 200 | No assignments |
| 31 | 1085 | should assign roles to a user when actor has all required policies | POST /admin/users/:id/roles | `{ assignments: [{ role_id }, ...] }` | `{ roles: [{ id }, ...] }` | 200 | Roles assigned |
| 32 | 1107 | should fail to assign roles when actor lacks required policies | POST /admin/users/:id/roles | `{ assignments: [{ role_id }] }` | error | 403 | Limited actor cannot assign admin role |
| 33 | 1185 | should return 404 for non-existent user | POST /admin/users/:id/roles | `{ assignments: [{ role_id }] }` | error | 404 | User not found |
| 34 | 1199 | rejects a scope without a scope_id when assigning | POST /admin/users/:id/roles | `{ assignments: [{ role_id, scope }] }` | error | 400 | Incomplete scope pair rejected |
| 35 | 1220 | rejects an incomplete scope pair when unassigning | DELETE /admin/users/:id/roles (batch) and DELETE /admin/users/:id/roles/:id | `{ assignments: [{ role_id, scope_id }] }` or `{ scope }` | error | 400 | Both batch and single unassign require complete scope |
| 36 | 1242 | should remove a role from a user | DELETE /admin/users/:id/roles/:role_id | -- | `{ id, object: "user_role", deleted: true }` | 200 | Role removed; count goes to 0 |
| 37 | 1284 | should remove multiple roles from a user | DELETE /admin/users/:id/roles | `{ assignments: [{ role_id }, ...] }` | `{ ids: [...], object: "user_role", deleted: true }` | 200 | Multiple roles removed |
| 38 | 1337 | should fail to remove a role when actor lacks required policies | DELETE /admin/users/:id/roles/:role_id | -- | error | 403 | Limited actor cannot remove admin role |

## Cluster 2 -- API Keys (api-key/admin/api-key.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status | Invariants |
|---|------|-------------|---------------|--------------|----------------|--------|------------|
| 39 | 20 | should correctly implement the entire lifecycle of an api key | POST /admin/api-keys, POST /admin/api-keys/:id, POST /admin/api-keys/:id/revoke, DELETE /admin/api-keys/:id, GET /admin/api-keys | create: `{ title, type: "secret" }`; update: `{ title }`; revoke: `{}` | create: `{ api_key: { id, title, created_by, token } }`; update: `{ api_key: { id, title } }`; revoke: `{ api_key: { id, revoked_by, revoked_at } }`; delete: `{ id, object, deleted }` | 200 | Token contains "sk_"; revoked_by matches user_; after delete, list has 1 (default publishable) |
| 40 | 82 | should allow searching for api keys | GET /admin/api-keys?q=Secret, GET /admin/api-keys?q=Publish | -- | `{ api_keys: [...] }` | 200 | q=Secret returns 1; q=Publish returns 2 (including default) |
| 41 | 126 | can use a secret api key for authentication | POST /admin/api-keys then POST /admin/regions with Basic auth | region: `{ name, currency_code, countries }` | `{ region: { name } }` | 200 | Secret key authenticates like a bearer token |
| 42 | 154 | falls back to other mode of authentication when an api key is not valid | POST /admin/regions with revoked key in Basic auth + valid bearer override | region: `{ name, currency_code, countries }` | error then `{ region: { name } }` | 401 then 200 | Revoked key fails; bearer fallback succeeds |
| 43 | 212 | should associate sales channels with a publishable API key | POST /admin/api-keys/:id/sales-channels | `{ add: [channel_id] }` | `{ api_key: { sales_channels: [{ id, name }] } }` | 200 | Channel linked to key |
| 44 | 259 | should throw if API key is not a publishable key | POST /admin/api-keys/:id/sales-channels (secret key) | `{ add: [channel_id] }` | `{ message: "Sales channels can only be associated with publishable API keys" }` | 400 | Secret key rejected |
| 45 | 295 | should throw if sales channel does not exist | POST /admin/api-keys/:id/sales-channels | `{ add: ["phony"] }` | `{ message: "Sales channels with IDs phony do not exist" }` | 400 | Non-existent channel |
| 46 | 321 | should detach sales channels from a publishable API key | POST /admin/api-keys/:id/sales-channels | `{ remove: [channel_id] }` | `{ api_key: { sales_channels: [] } }` | 200 | Channel detached |
| 47 | 387 | should detach sales channels from a publishable API key on delete | POST /admin/api-keys/:id/revoke, DELETE /admin/api-keys/:id, GET /admin/api-keys?id=, GET /admin/sales-channels/:id | revoke: `{}` | delete: `{ id, object, deleted }`; list: `{ api_keys: [] }`; channel: `{ publishable_api_keys: [] }` | 200 | Key soft-deleted; channel link removed |

## Cluster 3 -- Publishable Keys (api-key/admin/publishable-key.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status | Invariants |
|---|------|-------------|---------------|--------------|----------------|--------|------------|
| 48 | 41 | retrieve a publishable key by id | GET /admin/api-keys/:id | -- | `{ api_key: { id, created_at, created_by, revoked_by: null, revoked_at: null } }` | 200 | created_by starts with "user_" |
| 49 | 60 | list publishable keys | GET /admin/api-keys?limit=2 | -- | `{ count: 3, limit: 2, offset: 0, api_keys: [2 items] }` | 200 | Pagination: 3 total, 2 returned |
| 50 | 72 | list publishable keys with query search | GET /admin/api-keys?q=sample | -- | `{ count: 1, limit: 20, offset: 0, api_keys: [{ title: "sample key" }] }` | 200 | Free-text search |
| 51 | 93 | create a publishable key | POST /admin/api-keys | `{ title, type: "publishable" }` | `{ api_key: { created_by, id, title, revoked_by: null, revoked_at: null, created_at } }` | 200 | Key created with all fields |
| 52 | 113 | update a publishable key | POST /admin/api-keys/:id | `{ title: "Changed title" }` | `{ api_key: { id, title, revoked_by: null, revoked_at: null, created_at, updated_at } }` | 200 | Title updated |
| 53 | 133 | delete a publishable key | POST /admin/api-keys/:id/revoke, DELETE /admin/api-keys/:id, GET /admin/api-keys/:id | revoke: `{}` | delete: `{ id, object: "api_key", deleted: true }`; GET: 404 | 200/404 | Key gone after delete |
| 54 | 161 | revoke a publishable key | POST /admin/api-keys/:id/revoke | `{}` | `{ api_key: { id, created_at, updated_at, revoked_by, revoked_at } }` | 200 | revoked_by starts with "user_" |
| 55 | 211 | add sales channels to the publishable api key scope | POST /admin/api-keys/:id/sales-channels | `{ add: [id1, id2] }` | `{ api_key: { sales_channels: [{ id }, ...] } }` | 200 | Two channels linked |
| 56 | 237 | remove sales channels from the publishable api key scope | POST /admin/api-keys/:id/sales-channels | `{ remove: [id1] }` | `{ api_key: { sales_channels: [{ id: remaining }] } }` | 200 | One channel removed |
| 57 | 266 | list sales channels from the publishable api key | GET /admin/api-keys/:id | -- | `{ api_key: { sales_channels: [{ id, name }, ...] } }` | 200 | Sales channels embedded in key detail |

## Cluster 4 -- Audit Logs (audit/admin/audit-logs.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status | Invariants |
|---|------|-------------|---------------|--------------|----------------|--------|------------|
| 58 | 51 | records a create with the ID of the created resource | POST /admin/customers (triggers audit) | `{ email }` | audit_log: `{ id (audlog_), started_at, ended_at, actor_type: "user", actor_id, impersonator_id: null, action: "customer.create", resource_type: "customer", resource_id, outcome: "succeeded", request: { method, route, path, status_code, request_id, ip_address, user_agent }, request_data: null, response_data: null, metadata: null }` | 200 | Email not in serialized audit log |
| 59 | 91 | records a mutation with the default action and resource | POST /admin/customers, POST /admin/customers/:id | `{ email }`, `{ first_name }` | audit_logs actions: `["customer.update", "customer.create"]` | 200 | Actions derived from route |
| 60 | 116 | records a request rejected by authentication as denied | DELETE /admin/products/prod_123 (no auth) | -- | audit_log: `{ action: "product.delete", actor_type: "anonymous", actor_id: null, resource_type: "product", resource_id: "prod_123", request.status_code: 401 }` | 401 | Anonymous denied entry recorded |
| 61 | 136 | records a validation failure as failed | POST /admin/customers | `{ unknown_field: true }` | audit_log: `{ action: "customer.create", actor_id, resource_type: "customer", resource_id: null }` | 400 | outcome "failed" |
| 62 | 154 | records who logged in in the metadata of an anonymous login | POST /auth/user/emailpass | `{ email, password }` | audit_log: `{ actor_type: "anonymous", actor_id: null, outcome: "succeeded", resource_type: "auth", resource_id: "emailpass", metadata: { logged_in_actor_type, logged_in_actor_id, auth_identity_id } }` | 200 | Email not in serialized log; failed login also recorded as denied |
| 63 | 193 | records the actor, not the email, of a password update with a reset token | POST /auth/user/emailpass/update | `{ password }` with Bearer token | audit_log: `{ actor_type: "user", actor_id, outcome: "succeeded", resource_type: "auth", resource_id: "emailpass" }` | 200 | Email not in serialized log |
| 64 | 225 | records a secret API key as the actor | POST /admin/sales-channels and /admin/stock-locations with Basic auth | `{ name }` | audit_log: `{ action: "stock_location.create", actor_id: apiKey.id, metadata: { api_key_created_by } }` | 200 | Token not in serialized log |
| 65 | 268 | lets the application change what is recorded | POST /admin/sales-channels (audit: false), POST /admin/regions | `{ name }`, `{ name, currency_code }` | audit_log: `{ action: "region.create", resource_type, resource_id, request_data: { name } }` | 200 | Sales channel creation not audited; region has request_data |
| 66 | 294 | does not record GET requests | GET /admin/customers, GET /admin/audit-logs | -- | `{ count: 0 }` | 200 | No audit entries for reads |
| 67 | 304 | lists, filters, paginates and retrieves audit logs | GET /admin/audit-logs (various params), GET /admin/audit-logs/:id | limit, offset, order, action, started_at, fields | `{ audit_logs, count, limit, offset }`; single: `{ audit_log }` | 200/404 | Pagination, filtering by action and date, field selection, retrieve by ID, 404 for missing |
| 68 | 349 | rejects an invalid sort order | GET /admin/audit-logs?order=action | -- | error | 400 | Only started_at allowed |
| 69 | 356 | requires the audit_log:read policy | GET /admin/audit-logs (no-roles user) | -- | error | 403 | RBAC enforced |

## Cluster 5 -- Events (event/admin/events.spec.ts + event/admin/unsupported.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status | Invariants |
|---|------|-------------|---------------|--------------|----------------|--------|------------|
| 70 | 102 | shows a failed event with its subscribers, and hides its payload until it's revealed | GET /admin/events/failed, GET /admin/events/failed/:id, GET /admin/events/failed/:id/payload | -- | list: `{ events: [{ id, name, can_retry, missing_subscriber_ids }], count, offset, limit }`; detail: `{ event: { id, data: { "[hidden]" }, subscribers: [{ id, registered, source, status, error }] } }`; payload: `{ payload: { data: <real> } }` | 200 | Payload hidden in list and detail; revealed in /payload; audit entry "event.reveal_payload" created; secret not in serialized responses |
| 71 | 176 | retries failed events, running only the subscriber that failed | POST /admin/events/failed/retry/preview, POST /admin/events/failed/retry | preview: `{ all: true }` or `{ filters: { id: [...] } }`; retry: same | preview: `{ count, retryable_count, missing_subscriber_ids, dropped_subscriber_ids, unverified_count }`; retry: `{ retried_count, skipped_count, error }` | 200 | Preview shows counts; retry dispatches only failed subscriber; all-retry clears queue |
| 72 | 219 | rejects a retry that selects nothing | POST /admin/events/failed/retry | `{}` or `{ filters: {} }` | error | 400 | Empty selection rejected |
| 73 | 237 | discards failed events | POST /admin/events/failed/discard | `{ ids: [...] }` | `{ ids: [matched], object: "event", deleted: true }` | 200 | Discarded event returns 404 on GET |
| 74 | 265 | shows a delivered event with its subscribers, and hides its payload | GET /admin/events/delivered, GET /admin/events/delivered/:id, GET /admin/events/delivered/:id/payload, GET /admin/events/summary | -- | list: `{ events: [{ name, failed_attempts, completed_subscriber_ids, delivered_at }] }`; detail: `{ event: { data: { "[hidden]" }, subscribers } }`; payload: `{ payload: { data } }`; summary: `{ summary: { delivered_retention_minutes: 60 } }` | 200 | Hidden until /payload; audit entry created; subscriber_id filter works |
| 75 | 316 | needs the policies to read them and their payload | GET /admin/events/delivered, /:id, /:id/payload | -- | 200 for reader; 403 for no-roles on list and detail; 403 for reader on payload | mixed | event:read policy for list/detail; event:payload for payload |
| 76 | 329 | (it.each) doesn't keep a delivered auth.password_reset | POST /auth/user/emailpass/reset-password then GET /admin/events/delivered | `{ identifier }` | delivered count: 0 | 200 | Sensitive events excluded from delivered store |
| 77 | 329 | (it.each) doesn't keep a delivered auth.verification_requested | POST /auth/verification/request then GET /admin/events/delivered | `{ entity_id, entity_type, code_provider }` | delivered count: 0 | 200 | Verification codes excluded |
| 78 | 375 | doesn't find a failed event | GET /admin/events/delivered/:id (of a failed event) | -- | error | 404 | Failed event not in delivered store |
| 79 | 383 | lists queued events and summarizes them | GET /admin/events/queue, GET /admin/events/summary | params: name, state | queue: `{ events: [{ name, state, attempts, max_attempts, due_at }], count, offset, limit }`; summary: `{ summary: { failed, states: { scheduled } } }` | 200 | Scheduled events visible; summary counts |
| 80 | 416 | lists subscribers with their source and failures | GET /admin/events/subscribers | -- | `{ subscribers: [{ id, events, source, in_process, registered, failed_count }] }` | 200 | Includes built-in payment-webhook-handler |
| 81 | 442 | needs a policy for each action | Multiple event routes | various | reader: 200 on reads; 403 on payload, retry, discard; no-roles: 403 on all; admin: stacks visible; reader: stacks null | mixed | event:read for reads; event:payload for payload reveal and stack traces |
| 82 | 16 (unsupported) | has no summary, and still lists the subscribers | GET /admin/events/summary, GET /admin/events/subscribers | -- | summary: `{ summary: null }`; subscribers: `[{ id, failed_count }]` | 200 | Non-storing bus returns null summary |
| 83 | 34 (unsupported) | responds with 404 for stored events | GET /admin/events/failed, POST /admin/events/failed/retry | `{ all: true }` | `{ message: "doesn't store events" }` | 404 | Non-storing bus returns 404 |

## Cluster 6 -- Event Bus Subscriber Registration (event-bus/subscriber-registration.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status | Invariants |
|---|------|-------------|---------------|--------------|----------------|--------|------------|
| 84 | 25 | should register subscribers, queue events with subscribers, and skip events without subscribers | Internal (eventBus.subscribe, eventBus.emit) | `{ name, data }` | N/A (no HTTP) | N/A | Server worker mode: subscribers map populated; events with subscribers queued; events without subscribers skipped; BullMQ worker undefined in server mode |

## Cluster 7 -- Notifications (notification/admin/notification.spec.ts)

| # | Line | Declaration | Method & Path | Request Body | Response Shape | Status | Invariants |
|---|------|-------------|---------------|--------------|----------------|--------|------------|
| 85 | 65 | should only return feed notifications addressed to the requester or to everyone | GET /admin/notifications | -- | `{ notifications: [{ id }, ...] }` | 200 | Returns own + broadcast; not other admin's |
| 86 | 77 | should not return another admin's feed notification when filtering by its recipient | GET /admin/notifications?channel=feed&to[]= | -- | `{ notifications: [] }` | 200 | Cross-admin filter returns empty |
| 87 | 86 | should apply free-text search within the requester's notifications | GET /admin/notifications?q= | -- | `{ notifications: [...] }` | 200 | Own notification found; other admin's not found |
| 88 | 107 | should return the requester's feed notification | GET /admin/notifications/:id | -- | `{ notification: { id } }` | 200 | Own notification accessible |
| 89 | 118 | should return 404 for another admin's feed notification | GET /admin/notifications/:id | -- | error | 404 | Other admin's notification hidden |

## Cluster 8 -- Workflow-level user creation with roles (user/admin/user.spec.ts, nested)

These are workflow-level tests (not direct HTTP), but they exercise the same
user creation path that the admin routes use internally.

| # | Line | Declaration | Trigger | Input | Expected | Notes |
|---|------|-------------|---------|-------|----------|-------|
| 22 | 658 | should fail to create user with non-existent role | create-users-workflow | `{ users: [{ email, roles: [{ role_id: "non_existent" }] }] }` | Error contains role_id | No HTTP route |
| 23 | 679 | should create user with valid role | create-users-workflow | super admin role | 1 user created | |
| 24 | 710 | should create user with scoped roles | createUsersWorkflow | `{ roles: [{ role_id, scopes: [{ type, id }] }] }` | 2 role assignments | One per scope |
| 25 | 854 | should allow creating a user with roles whose policies the actor holds | createUsersWorkflow with rbac_context | `{ users, rbac_context: { actor_id } }` | 1 user | |
| 26 | 864 | should reject creating a user with roles whose policies the actor does not hold | createUsersWorkflow with rbac_context | `{ users, rbac_context }` | Error; user not created | |
| 27 | 880 | should only allow a scoped actor to assign roles within the scope they act in | createUsersWorkflow | scoped rbac_context | Mixed success/error | |
| 28 | 907 | should skip the validation when no rbac_context is provided | createUsersWorkflow | no rbac_context | 1 user | |

---

## Response Shape Notes

### User object
```
{ id, email, first_name, last_name, avatar_url, created_at, updated_at }
```
V2 breaking: no `role` or `api_token` fields. The `role` field was replaced by
scoped RBAC role assignments.

### User deletion receipt
```
{ id, object: "user", deleted: true }
```

### User role assignment
```
POST /admin/users/:id/roles -> { roles: [{ id, name, description, ... }] }
DELETE /admin/users/:id/roles/:role_id -> { id, object: "user_role", deleted: true }
DELETE /admin/users/:id/roles -> { ids: [...], object: "user_role", deleted: true }
GET /admin/users/:id/roles -> { roles: [...], count, offset, limit }
```

### API Key object (create response includes token)
```
{ id, title, type, token (only on create), created_by, created_at, updated_at,
  revoked_by, revoked_at, sales_channels: [{ id, name }] }
```
Secret keys have `token` starting with `sk_`; publishable keys with `pk_`.
The token is only returned on creation and never again.

### API Key deletion receipt
```
{ id, object: "api_key", deleted: true }
```

### Audit Log object
```
{ id (audlog_), started_at, ended_at, actor_type, actor_id, impersonator_id,
  action, resource_type, resource_id, outcome (succeeded|failed|denied),
  request: { method, route, path, status_code, request_id, ip_address, user_agent },
  request_data, response_data, metadata }
```
List response: `{ audit_logs, count, offset, limit }`.
Single: `{ audit_log }`.
Only `started_at` is a valid sort order.

### Event objects (failed/delivered/queue)
Failed list item: `{ id, name, can_retry, missing_subscriber_ids, errors: [{ subscriber_id, message, stack }] }`
Failed detail: `{ event: { id, data (hidden), subscribers: [{ id, registered, source, status, error }] } }`
Failed payload: `{ payload: { data, metadata } }`
Delivered list item: `{ id, name, failed_attempts, completed_subscriber_ids, delivered_at }`
Delivered detail: `{ event: { data (hidden), subscribers, ... } }`
Queue item: `{ name, state, attempts, max_attempts, due_at }`
Summary: `{ summary: { failed, delivered_retention_minutes, states: { ready, delivering, retrying, scheduled, blocked, held } } }`
Subscribers: `{ subscribers: [{ id, events, source, in_process, registered, failed_count }] }`

Retry preview: `{ count, retryable_count, missing_subscriber_ids, dropped_subscriber_ids, unverified_count }`
Retry: `{ retried_count, skipped_count, error }`
Discard: `{ ids: [...], object: "event", deleted: true }`

### Notification object
```
{ id, channel, template, to, data: { title, message, ... }, trigger_type, receiver_id, created_at, updated_at }
```
List: `{ notifications, count, offset, limit }`.
Single: `{ notification }`.
Scoped to the requesting actor's ID or broadcast (empty `to`).

### Auth providers list
```
{ providers: ["emailpass"] }
```

### Reset password token
```
{ token: <jwt-string> }
```
