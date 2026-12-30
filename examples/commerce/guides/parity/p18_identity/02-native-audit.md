# p18 Identity & Ops -- Native Audit

Trace of the existing Bloodline commerce implementation against the Medusa 2.25.6 integration specs for users, API keys, publishable keys, audit logs, events, subscriber registration and notifications.

## 1. Users (user/admin/user.spec.ts)

### Routes registered in operations.blood

| Operation | Method + Path | Handler group | Line |
|---|---|---|---|
| GetUsers | GET /admin/users | Managed(.GetUsers) | 482 |
| GetUsersOne | GET /admin/users/{id} | Managed(.GetUsersOne) | 484 |
| PostUsers | POST /admin/users | Managed(.PostUsers) | 486 |
| PostUsersOne | POST /admin/users/{id} | Managed(.PostUsersOne) | 488 |
| DeleteUsersOne | DELETE /admin/users/{id} | Managed(.DeleteUsersOne) | 490 |
| StaffReset | POST /admin/users/{id}/reset-password | Extended(.Staffroles) | 396 |
| StaffrolesMe | GET /admin/users/me | Extended(.Staffroles) | 398 |
| StaffrolesMeRevise | POST /admin/users/me | Extended(.Staffroles) | 400 |
| StaffrolesRoles | GET /admin/users/{id}/roles | Extended(.Staffroles) | 402 |
| StaffrolesRolesGrant | POST /admin/users/{id}/roles | Extended(.Staffroles) | 404 |
| StaffrolesRolesDrop | DELETE /admin/users/{id}/roles | Extended(.Staffroles) | 406 |
| StaffrolesRoleDrop | DELETE /admin/users/{id}/roles/{child} | Extended(.Staffroles) | 408 |
| StaffrolesProviders | GET /admin/users/{id}/auth-providers | Extended(.Staffroles) | 410 |
| StaffrolesProvidersLink | POST /admin/users/{id}/auth-providers | Extended(.Staffroles) | 412 |

### SQL functions (shop schema)

- `shop.staff_user_id`, `shop.staff_user_email`, `shop.staff_user_name`, `shop.staff_user_avatar` -- validators (14_users.sql:1-23)
- `shop.staff_user_document` -- response projection (14_users.sql:25)
- `shop.api_get_users` -- list with q, email, first_name, last_name, id[] filters, limit/offset (14_users.sql:33)
- `shop.api_get_users_one` -- single user by tenant-qualified ID (14_users.sql:106)
- `shop.api_post_users` -- create with id, email, first_name, last_name, role (14_users.sql:117)
- `shop.api_post_users_one` -- patch fields including avatar_url, last_name null (14_users.sql:144)
- `shop.api_delete_users_one` -- soft delete returning receipt (14_users.sql:171)
- `shop.api_staff_reset` -- password reset token generation with rotation (14_users.sql:195)
- `shop.staffroles_user` -- tenant-scoped user lookup with row lock (15_roles.sql:3)
- `shop.staffroles_assignment`, `shop.staffroles_batch` -- role assignment validation (15_roles.sql:26, 49)
- `shop.staffroles_roster` -- role listing with scope/granter (15_roles.sql:71)
- `shop.api_staffroles_me`, `shop.api_staffroles_me_revise` -- self-read and self-update (15_roles.sql:83, 89)
- `shop.api_staffroles_roles` -- list roles for a user (15_roles.sql:101)
- `shop.api_staffroles_roles_grant` -- assign roles (15_roles.sql:109)
- `shop.staffroles_remove` -- batch removal helper (15_roles.sql:147)
- `shop.api_staffroles_roles_drop`, `shop.api_staffroles_role_drop` -- batch and single removal (15_roles.sql:160, 170)
- `shop.staffroles_providers`, `shop.staffroles_provider_view` -- auth provider listing (15_roles.sql:188, 197)
- `shop.api_staffroles_providers`, `shop.api_staffroles_providers_link` -- provider list and link (15_roles.sql:203, 216)

### Test coverage in native Blood files

- `shipping/users.blood` -- CRUD, search, avatar, reset-password rotation, auth-providers link, tenant isolation, role validation, anonymous denial (lines 1-84)

### What is COVERED

- GET /admin/users with q, id[], email, limit/offset, tenant isolation
- GET /admin/users/:id with tenant isolation
- POST /admin/users (create staff with id, email, name, role)
- POST /admin/users/:id (patch name, avatar_url, null-avatar, reject javascript: URLs, reject role=owner)
- DELETE /admin/users/:id (soft delete, receipt with id/object/deleted, subsequent 404)
- POST /admin/users/:id/reset-password (token generation, rotation, 404 for other tenant, 400 for empty body)
- GET /admin/users/:id/auth-providers (list providers)
- POST /admin/users/:id/auth-providers (add/remove providers)
- GET/POST/DELETE /admin/users/:id/roles (list, grant, batch drop, single drop)
- GET/POST /admin/users/me (self-read, self-update)
- Anonymous (403 for shoppers), cross-tenant (404)

### What is MISSING vs Medusa

1. **Auth identity cascade**: Medusa deletes the auth identity when the user is the last associated actor and keeps it when another actor type is still linked. Native deletion does not touch auth identities.
2. **Self-deletion prevention**: Medusa returns 400 when a user tries to delete itself. Native has no such check.
3. **RBAC grant validation**: Medusa refuses to create/update/delete a user with roles whose policies the actor does not hold. Native role assignment has no actor-policy comparison.
4. **Scoped role validation on routes**: Medusa rejects scope without scope_id and incomplete scope pairs. Native validates the assignment format but does not enforce scope-matching against the actor.
5. **User creation with roles via workflow**: Medusa's createUsersWorkflow accepts roles[]. Native POST /admin/users takes a flat role string.
6. **POST /admin/users/:id/reset-password RBAC**: Medusa refuses to issue a token for a user whose roles the actor cannot grant. Native only checks tenant ownership.
7. **Auth identity deletion on user delete**: Medusa cascade-deletes provider identities when the auth identity is removed. Native does not.

## 2. API Keys & Publishable Keys (api-key/admin/api-key.spec.ts, publishable-key.spec.ts)

### Routes registered in operations.blood

| Operation | Method + Path | Handler group | Line |
|---|---|---|---|
| KeyadminList | GET /admin/api-keys | Extended(.Keyadmin) | 320 |
| KeyadminCreate | POST /admin/api-keys | Extended(.Keyadmin) | 322 |
| KeyadminGet | GET /admin/api-keys/{id} | Extended(.Keyadmin) | 324 |
| KeyadminUpdate | POST /admin/api-keys/{id} | Extended(.Keyadmin) | 326 |
| KeyadminRevoke | POST /admin/api-keys/{id}/revoke | Extended(.Keyadmin) | 328 |
| KeyadminChannels | POST /admin/api-keys/{id}/sales-channels | Extended(.Keyadmin) | 330 |
| KeyadminDelete | DELETE /admin/api-keys/{id} | Extended(.Keyadmin) | 332 |

### SQL functions (shop schema)

- `shop.keyadmin_prefix`, `shop.keyadmin_id`, `shop.keyadmin_title` -- ID and title validation (13_keys.sql:3, 8, 17)
- `shop.keyadmin_document` -- response projection with sales channel expansion (13_keys.sql:29)
- `shop.keyadmin_lock` -- row lock for update/revoke/channels/delete (13_keys.sql:49)
- `shop.api_keyadmin_list` -- tenant-scoped list (13_keys.sql:63)
- `shop.api_keyadmin_create` -- create publishable key, 32-key cap, advisory lock (13_keys.sql:78)
- `shop.api_keyadmin_get` -- single key retrieval (13_keys.sql:103)
- `shop.api_keyadmin_update` -- title update (13_keys.sql:114)
- `shop.api_keyadmin_revoke` -- revoke with optional grace period (13_keys.sql:126)
- `shop.api_keyadmin_channels` -- add/remove sales channel associations (13_keys.sql:148)
- `shop.api_keyadmin_delete` -- soft delete with channel unlink (13_keys.sql:198)

### Test coverage in native Blood files

- `shipping/keys.blood` -- full lifecycle, replay, tenant isolation, channel association, publishable key scoping on Store routes, revocation, deletion (lines 1-183)

### What is COVERED

- POST /admin/api-keys (create publishable key, title validation, type must be publishable)
- GET /admin/api-keys (list, tenant isolation, count)
- GET /admin/api-keys/:id (single key, tenant isolation)
- POST /admin/api-keys/:id (update title)
- POST /admin/api-keys/:id/revoke (grace period, revoked_by, 409 on double-revoke)
- POST /admin/api-keys/:id/sales-channels (add/remove, validation, 32-channel cap)
- DELETE /admin/api-keys/:id (soft delete, receipt, subsequent 404)
- Publishable key scoping on Store routes (x-publishable-api-key header)
- Replay protection on key creation
- Private field suppression (token, salt, secret, redacted, last_used_at)
- Cross-tenant denial on all operations

### What is MISSING vs Medusa

1. **Secret key type**: Medusa supports both secret and publishable key types. Native only supports publishable (type=secret returns 400).
2. **Secret key authentication**: Medusa allows Basic auth with secret key tokens. Native has no secret key auth path.
3. **Free-text search (q=)**: Medusa supports searching keys by title. Native list has no q parameter.
4. **Default publishable API key**: Medusa seeds a default publishable key. Native does not.
5. **Token on create**: Medusa returns the raw token on creation so the caller can store it. Native returns the key card without the token.
6. **ID format**: Medusa uses pk_<hex> format. Native uses the same format but with tenant prefix.

## 3. Audit Logs (audit/admin/audit-logs.spec.ts)

### Routes registered in operations.blood

| Operation | Method + Path | Handler group | Line |
|---|---|---|---|
| GetAuditLogs | GET /admin/audit-logs | Extended(.Auditread) | 876 |
| GetAuditLogsId | GET /admin/audit-logs/{id} | Extended(.Auditread) | 878 |

### SQL functions (shop schema)

- `shop.ops_page` -- pagination helper (60_audit.sql:1)
- `shop.ops_audit_document` -- audit entry projection from Critical journal (60_audit.sql:12)
- `shop.ops_audit_filter` -- action/resource filter parsing (60_audit.sql:29)
- `shop.ops_audit_bound` -- timestamp bound validation (60_audit.sql:61)
- `shop.ops_audit_read` -- list/detail query with field selection (60_audit.sql:74)
- `shop.api_get_audit_logs` -- list handler (60_audit.sql:206)
- `shop.api_get_audit_logs_id` -- detail handler (60_audit.sql:211)

### Test coverage in native Blood files

- `ops/audit.blood` -- anonymous denial, field selection, action filter, single entry, tenant isolation, event queue window, event summary (lines 1-46)

### What is COVERED

- GET /admin/audit-logs (list with fields, action filter, limit, tenant isolation)
- GET /admin/audit-logs/:id (single entry, tenant isolation, 404 for other tenant)
- Field selection (projection narrows the record)
- Anonymous denial (403 for shoppers)
- Source: reads from the Critical journal (transaction log), not a separate audit module

### What is MISSING vs Medusa

1. **Automatic audit middleware**: Medusa records every mutation (create, update, delete) automatically via middleware. Native reads from the Critical command journal, which only records committed transactions.
2. **Denied/failed outcome recording**: Medusa records 401 and 400 outcomes as "denied" and "failed". Native only records succeeded operations.
3. **Auth event recording**: Medusa records auth.authenticate and auth.update events with actor metadata. Native does not.
4. **Secret API key actor**: Medusa records api-key actor_type for requests authenticated with secret keys. Native has no secret key auth.
5. **Application-controlled audit suppression**: Medusa lets routes opt out of audit or add request_data. Native does not.
6. **Full Medusa field set**: Medusa returns started_at, ended_at, actor_type, actor_id, impersonator_id, action, resource_type, resource_id, outcome, request {method, route, path, status_code, request_id, ip_address, user_agent}, request_data, response_data, metadata. Native returns id, subject, order_id, action, created_at, actor_type, actor_id, resource_type, resource_id, outcome.
7. **Sort order validation**: Medusa rejects invalid sort fields. Native does not validate sort order.
8. **audit_log:read policy**: Medusa requires a specific RBAC policy. Native uses the general Admin guard.

## 4. Events (event/admin/events.spec.ts, unsupported.spec.ts, subscriber-registration.spec.ts)

### Routes registered in operations.blood

| Operation | Method + Path | Handler group | Line |
|---|---|---|---|
| EventadminDeliveredList | GET /admin/events/delivered | Extended(.Eventadmin) | 292 |
| EventadminDeliveredGet | GET /admin/events/delivered/{id} | Extended(.Eventadmin) | 294 |
| EventadminDeliveredPayload | GET /admin/events/delivered/{id}/payload | Extended(.Eventadmin) | 296 |
| EventadminFailedList | GET /admin/events/failed | Extended(.Eventadmin) | 298 |
| EventadminFailedGet | GET /admin/events/failed/{id} | Extended(.Eventadmin) | 300 |
| EventadminFailedPayload | GET /admin/events/failed/{id}/payload | Extended(.Eventadmin) | 302 |
| EventadminSubscribers | GET /admin/events/subscribers | Extended(.Eventadmin) | 304 |
| EventadminFailedDiscard | POST /admin/events/failed/discard | Extended(.Eventadmin) | 306 |
| EventadminFailedRetry | POST /admin/events/failed/retry | Extended(.Eventadmin) | 308 |
| EventadminFailedRetryPreview | POST /admin/events/failed/retry/preview | Extended(.Eventadmin) | 310 |
| GetEventsQueue | GET /admin/events/queue | Extended(.Queueread) | 888 |
| GetEventsSummary | GET /admin/events/summary | Extended(.Queueread) | 890 |
| Events | GET /admin/events | Standard(.Events) | 992 |

### SQL functions (shop schema)

- `shop.event_subscriber_registry` -- static subscriber catalog (30_eventread.sql:1)
- `shop.event_admin_timestamp` -- timestamp formatting (30_eventread.sql:9)
- `shop.event_admin_read` -- delivered/failed list and detail with payload hiding (30_eventread.sql:14)
- `shop.api_eventadmin_delivered_list/get/payload` -- delivered handlers (30_eventread.sql:118-128)
- `shop.api_eventadmin_failed_list/get/payload` -- failed handlers (30_eventread.sql:133-143)
- `shop.api_eventadmin_subscribers` -- subscriber listing (30_eventread.sql:148)
- `shop.event_write_values`, `shop.event_write_bounds` -- retry/discard input validation (31_eventwrite.sql:2, 32)
- `shop.event_write_candidates` -- failed event selection (31_eventwrite.sql:61)
- `shop.api_eventadmin_failed_retry_preview` -- preview retry scope (31_eventwrite.sql:186)
- `shop.api_eventadmin_failed_retry` -- execute retry (31_eventwrite.sql:192)
- `shop.api_eventadmin_failed_discard` -- discard failed events (31_eventwrite.sql:198)
- `shop.ops_queue_entries` -- queue listing (60_audit.sql:216)
- `shop.api_get_events_queue` -- queue handler (60_audit.sql:241)
- `shop.api_get_events_summary` -- summary handler (60_audit.sql:269)

### Test coverage in native Blood files

- `ops/eventread.blood` -- delivered/failed detail, payload, subscriber listing, tenant isolation, anonymous denial (lines 1-86)
- `ops/eventwrite.blood` -- retry preview, retry, discard, validation, tenant isolation, idempotent retry (lines 1-109)
- `ops/audit.blood` -- queue window, summary states (lines 27-45)

### What is COVERED

- GET /admin/events/delivered (list, tenant isolation)
- GET /admin/events/delivered/:id (detail with hidden payload, subscriber status)
- GET /admin/events/delivered/:id/payload (reveal payload)
- GET /admin/events/failed (list, tenant isolation)
- GET /admin/events/failed/:id (detail with hidden payload, subscriber status, errors)
- GET /admin/events/failed/:id/payload (reveal payload)
- GET /admin/events/subscribers (list with id, events, registered, in_process, failed_count)
- POST /admin/events/failed/retry/preview (preview scope, validation)
- POST /admin/events/failed/retry (retry with filters, idempotent with key)
- POST /admin/events/failed/discard (discard by ids, validation, 409 on re-discard)
- GET /admin/events/queue (list with limit/offset, tenant isolation)
- GET /admin/events/summary (state counts: ready, delivering, retrying, scheduled, blocked, held)
- GET /admin/events (event feed)
- Anonymous denial (403 for shoppers)
- Cross-tenant denial (404 for other tenant)

### What is MISSING vs Medusa

1. **Retry preview response shape**: Medusa returns {count, retryable_count, missing_subscriber_ids, dropped_subscriber_ids, unverified_count}. Native returns {events, count}.
2. **Retry response shape**: Medusa returns {retried_count, skipped_count, error}. Native returns {ids, count}.
3. **Sensitive event suppression**: Medusa does not store delivered auth.password_reset or auth.verification_requested events. Native does not suppress any event types.
4. **Per-subscriber policy checks**: Medusa requires event:read policy for reading and a separate policy for payload reveal. Native uses the general Admin guard.
5. **Stack trace hiding**: Medusa hides stack traces from non-admin readers. Native shows stacks to all admin users.
6. **Subscriber source field**: Medusa includes source (file path) in subscriber listing. Native includes source in the registry but the response shape differs.
7. **Event retention**: Medusa has configurable delivered_retention_minutes. Native does not expose retention settings.
8. **Unsupported event bus mode**: Medusa's unsupported.spec.ts tests a non-storing event bus that returns null summary and 404 for stored events. Native always stores events.

## 5. Notifications (notification/admin/notification.spec.ts)

### Routes registered in operations.blood

| Operation | Method + Path | Handler group | Line |
|---|---|---|---|
| NotificationsList | GET /admin/notifications | Standard(.Notifications) | 1108 |
| NotificationsGet | GET /admin/notifications/{id} | Standard(.Notifications) | 1110 |
| NotificationsCreate | POST /admin/notifications | Standard(.Notifications) | 1112 |

### SQL functions (shop schema)

- `shop.notification_fields` -- field selection parser (10_notifications.sql:7)
- `shop.notification_doc` -- response projection (10_notifications.sql:34)
- `shop.notification_token` -- token validation (10_notifications.sql:46)
- `shop.api_notifications_get` -- single notification retrieval (10_notifications.sql:52)
- `shop.api_notifications_create` -- create feed notification (10_notifications.sql:75)
- `shop.notification_filter`, `shop.notification_search`, `shop.notification_groups`, `shop.notification_matches` -- filter parsing and matching (10_notifications.sql:98-155)
- `shop.api_notifications_list` -- list with filters, search, logical groups, field selection (10_notifications.sql:170)

### Test coverage in native Blood files

- `ops/notifications.blood` -- create, get, list with filters, search, logical groups ($or, $and), field selection, exclusion (-data, -message), pagination, tenant isolation, anonymous denial, validation (lines 1-72)

### What is COVERED

- GET /admin/notifications (list with id, channel, q, fields, order, limit, offset, tenant isolation)
- GET /admin/notifications/:id (single notification, field selection, tenant isolation)
- POST /admin/notifications (create feed notification with title and message, trimming, validation)
- Logical filter groups ($or, $and)
- Field exclusion (-data, -message)
- Anonymous denial (403 for shoppers)
- Cross-tenant denial (404 for other tenant)
- Validation (reject newlines in title, reject duplicate fields, reject provider_data in filters)

### What is MISSING vs Medusa

1. **Notification creation via HTTP**: Medusa creates notifications via the notification module (notificationModule.createNotifications), not via HTTP POST. Native adds an HTTP POST route for admin UI feed notices.
2. **Recipient filtering (to[])**: Medusa filters by recipient ID. Native filters by the requesting user's ID implicitly.
3. **Broadcast notifications**: Medusa supports notifications with to="" that are visible to all admins. Native supports this (to IN (who, '')) but the test coverage does not exercise broadcast visibility.
4. **Module-created notifications**: Medusa's notifications are created by the system (order events, exports). Native's HTTP-created notifications are for admin UI reminders.
5. **Free-text search scope**: Medusa searches within the requester's notifications. Native searches across all notifications visible to the tenant.

## Summary of existing shop SQL functions by area

### Users (14_users.sql, 15_roles.sql)
- shop.staff_user_id, shop.staff_user_email, shop.staff_user_name, shop.staff_user_avatar
- shop.staff_user_document
- shop.api_get_users, shop.api_get_users_one, shop.api_post_users, shop.api_post_users_one, shop.api_delete_users_one
- shop.api_staff_reset
- shop.staffroles_user, shop.staffroles_assignment, shop.staffroles_batch, shop.staffroles_roster, shop.staffroles_remove
- shop.api_staffroles_me, shop.api_staffroles_me_revise
- shop.api_staffroles_roles, shop.api_staffroles_roles_grant, shop.api_staffroles_roles_drop, shop.api_staffroles_role_drop
- shop.staffroles_providers, shop.staffroles_provider_view
- shop.api_staffroles_providers, shop.api_staffroles_providers_link

### API Keys (13_keys.sql)
- shop.keyadmin_prefix, shop.keyadmin_id, shop.keyadmin_title, shop.keyadmin_document, shop.keyadmin_lock
- shop.api_keyadmin_list, shop.api_keyadmin_create, shop.api_keyadmin_get, shop.api_keyadmin_update
- shop.api_keyadmin_revoke, shop.api_keyadmin_channels, shop.api_keyadmin_delete

### Audit Logs (60_audit.sql)
- shop.ops_page, shop.ops_audit_document, shop.ops_audit_filter, shop.ops_audit_bound, shop.ops_audit_read
- shop.api_get_audit_logs, shop.api_get_audit_logs_id
- shop.ops_queue_entries, shop.api_get_events_queue, shop.api_get_events_summary

### Events (30_eventread.sql, 31_eventwrite.sql)
- shop.event_subscriber_registry, shop.event_admin_timestamp, shop.event_admin_read
- shop.api_eventadmin_delivered_list, shop.api_eventadmin_delivered_get, shop.api_eventadmin_delivered_payload
- shop.api_eventadmin_failed_list, shop.api_eventadmin_failed_get, shop.api_eventadmin_failed_payload
- shop.api_eventadmin_subscribers
- shop.event_write_values, shop.event_write_bounds, shop.event_write_candidates
- shop.api_eventadmin_failed_retry_preview, shop.api_eventadmin_failed_retry, shop.api_eventadmin_failed_discard

### Notifications (10_notifications.sql)
- shop.notification_fields, shop.notification_doc, shop.notification_token
- shop.api_notifications_get, shop.api_notifications_create
- shop.notification_filter, shop.notification_search, shop.notification_groups, shop.notification_matches
- shop.api_notifications_list
