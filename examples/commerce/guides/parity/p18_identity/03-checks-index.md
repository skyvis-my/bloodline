# p18 Identity -- Checks Index

Entry points for Blood HTTP checks in the p18 identity lane. Each function is
prefixed `p18_` and lives in `native/admin/p18_identity/`.

## Write path checks

| Function | File | Purpose |
|---|---|---|
| `p18_write_checks()` | `p18_write_checks.blood` | Exercises Medusa 2.25.6 write behaviors for users, API keys, audit logs, events, and notifications including denial cases (anonymous, wrong tenant, wrong owner) |

### Upstream declarations exercised by `p18_write_checks()`

From `user/admin/user.spec.ts`:
- POST /admin/users (create staff with role) -- spec lines 679, 710, 854
- POST /admin/users/me (self-update) -- spec line 118
- POST /admin/users/:id (patch user) -- spec line 96
- DELETE /admin/users/:id (soft delete with receipt) -- spec lines 143, 191
- DELETE /admin/users/:id (self-deletion prevention) -- spec line 295
- POST /admin/users/:id/reset-password (token rotation) -- spec line 374
- POST /admin/users/:id/roles (grant roles) -- spec lines 1085, 1107
- DELETE /admin/users/:id/roles/:role_id (single drop) -- spec line 1242
- DELETE /admin/users/:id/roles (batch drop) -- spec line 1284
- GET /admin/users/:id/auth-providers (list providers) -- spec line 347
- POST /admin/users/:id/auth-providers (link provider) -- implied by spec

From `api-key/admin/api-key.spec.ts`:
- POST /admin/api-keys (create publishable key) -- spec line 20
- POST /admin/api-keys/:id (update title) -- spec line 41
- POST /admin/api-keys/:id/revoke (with grace period) -- spec line 57
- POST /admin/api-keys/:id/sales-channels (attach) -- spec line 212
- POST /admin/api-keys/:id/sales-channels (detach) -- spec line 321
- DELETE /admin/api-keys/:id (soft delete) -- spec line 72
- GET /admin/api-keys?q= (free-text search) -- spec line 82

From `api-key/admin/publishable-key.spec.ts`:
- POST /admin/api-keys (create publishable) -- spec line 93
- GET /admin/api-keys?limit= (pagination) -- spec line 60
- GET /admin/api-keys?q= (search) -- spec line 72

From `audit/admin/audit-logs.spec.ts`:
- GET /admin/audit-logs (list with filters) -- spec line 304
- GET /admin/audit-logs/:id (detail) -- spec line 304
- GET /admin/audit-logs?order=action (sort validation) -- spec line 349

From `event/admin/events.spec.ts`:
- POST /admin/events/failed/retry/preview -- spec line 176
- POST /admin/events/failed/retry -- spec line 176
- POST /admin/events/failed/discard -- spec line 237
- GET /admin/events/delivered/:id/payload (reveal) -- spec line 102
- GET /admin/events/subscribers -- spec line 416

From `notification/admin/notification.spec.ts`:
- POST /admin/notifications (create feed notice) -- native extension
- GET /admin/notifications/:id (scoping check) -- spec line 107
- GET /admin/notifications?q= (free-text search) -- spec line 86

## Read path checks

| Function | File | Purpose |
|---|---|---|
| `p18_read_checks()` | `p18_read_checks.blood` | Exercises Medusa 2.25.6 read-path behaviors for users, API keys, publishable keys, audit logs, events, subscriber registration and notifications including denial cases (anonymous, wrong tenant) |

### Upstream declarations exercised by `p18_read_checks()`

From `user/admin/user.spec.ts`:
- GET /admin/users/:id (retrieve user by id) -- spec line 38
- GET /admin/users (list users) -- spec line 55
- GET /admin/users?q= (free-text search) -- spec line 72
- POST /admin/users/:id (update user) -- spec line 96
- POST /admin/users/me (self-update) -- spec line 118
- DELETE /admin/users/:id (soft delete with auth cascade) -- spec lines 143, 191
- DELETE /admin/users/:id (RBAC check) -- spec line 253
- DELETE /admin/users/:id (self-deletion prevention) -- spec line 295
- GET /admin/users/:id/auth-providers (list providers) -- spec line 347
- GET /admin/users/:id/auth-providers (empty list) -- spec line 357
- POST /admin/users/:id/reset-password (token generation) -- spec line 374
- POST /admin/users/:id/reset-password (not found) -- spec line 413
- POST /admin/users/:id/reset-password (no emailpass) -- spec line 428
- POST /admin/users/:id/reset-password (RBAC) -- spec line 463
- GET /admin/users/:id/roles (list roles) -- spec lines 1039, 1072
- POST /admin/users/:id/roles (assign roles) -- spec lines 1085, 1107, 1185
- POST /admin/users/:id/roles (scope validation) -- spec line 1199
- DELETE /admin/users/:id/roles (scope validation on unassign) -- spec line 1220
- DELETE /admin/users/:id/roles/:role_id (single remove) -- spec line 1242
- DELETE /admin/users/:id/roles (batch remove) -- spec line 1284
- DELETE /admin/users/:id/roles/:role_id (policy check) -- spec line 1337

From `api-key/admin/api-key.spec.ts`:
- POST /admin/api-keys (create key lifecycle) -- spec line 20
- GET /admin/api-keys?q= (search) -- spec line 82
- POST /admin/api-keys/:id/sales-channels (associate) -- spec line 212
- POST /admin/api-keys/:id/sales-channels (secret key rejection) -- spec line 259
- POST /admin/api-keys/:id/sales-channels (phony channel) -- spec line 295
- POST /admin/api-keys/:id/sales-channels (detach) -- spec line 321
- DELETE /admin/api-keys/:id (delete detaches channels) -- spec line 387

From `api-key/admin/publishable-key.spec.ts`:
- GET /admin/api-keys/:id (retrieve by id) -- spec line 41
- GET /admin/api-keys?limit= (pagination) -- spec line 60
- GET /admin/api-keys?q= (search) -- spec line 72
- POST /admin/api-keys (create publishable) -- spec line 93
- POST /admin/api-keys/:id (update) -- spec line 113
- DELETE /admin/api-keys/:id (delete after revoke) -- spec line 133
- POST /admin/api-keys/:id/revoke (revoke) -- spec line 161
- POST /admin/api-keys/:id/sales-channels (add channels) -- spec line 211
- POST /admin/api-keys/:id/sales-channels (remove channels) -- spec line 237
- GET /admin/api-keys/:id (list channels) -- spec line 266

From `audit/admin/audit-logs.spec.ts`:
- GET /admin/audit-logs (list, filter, paginate, retrieve) -- spec line 304
- GET /admin/audit-logs?order=action (sort validation) -- spec line 349
- GET /admin/audit-logs (policy required) -- spec line 356

From `event/admin/events.spec.ts`:
- GET /admin/events/failed (detail with hidden payload) -- spec line 102
- GET /admin/events/failed/:id/payload (reveal payload) -- spec line 102
- POST /admin/events/failed/retry/preview -- spec line 176
- POST /admin/events/failed/retry (reject empty) -- spec line 219
- POST /admin/events/failed/discard -- spec line 237
- GET /admin/events/delivered (detail with hidden payload) -- spec line 265
- GET /admin/events/delivered/:id/payload (reveal payload) -- spec line 265
- GET /admin/events/summary (retention minutes) -- spec line 265
- GET /admin/events/delivered (policy required) -- spec line 316
- GET /admin/events/delivered/:id (failed event not in delivered) -- spec line 375
- GET /admin/events/queue (list queued) -- spec line 383
- GET /admin/events/summary (state counts) -- spec line 383
- GET /admin/events/subscribers (list subscribers) -- spec line 416
- GET /admin/events/* (policy per action) -- spec line 442

From `event-bus/subscriber-registration.spec.ts`:
- Internal subscriber registration verification -- spec line 25

From `notification/admin/notification.spec.ts`:
- GET /admin/notifications (recipient scoping) -- spec line 65
- GET /admin/notifications (cross-admin filter) -- spec line 77
- GET /admin/notifications?q= (free-text search) -- spec line 86
- GET /admin/notifications/:id (own notification) -- spec line 107
- GET /admin/notifications/:id (other admin 404) -- spec line 118

## Denial cases covered

| Scenario | User ops | Key ops | Event ops | Notification ops |
|---|---|---|---|---|
| Anonymous (alice shopper) | 403 on all writes | 403 on all writes | 403 on retry/discard | 403 on create |
| Wrong tenant (second-admin) | 404 on cross-tenant ops | 404 on cross-tenant ops | 404 on cross-tenant payload | 404 on cross-tenant detail |
| Self-deletion | 400 on DELETE /admin/users/admin | N/A | N/A | N/A |
| Double revoke | N/A | 409 on second revoke | N/A | N/A |
| Double delete | 404 on second delete | 404 on second delete | 409 on re-discard | N/A |
| Invalid input | 400 on empty reset body | 400 on secret type | 400 on empty retry | 400 on newline title |
