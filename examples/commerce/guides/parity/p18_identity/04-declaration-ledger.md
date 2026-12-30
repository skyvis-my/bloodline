# p18 Identity -- Declaration Ledger

One row per upstream declaration from Medusa 2.25.6 integration specs.
Status: COVERED (native handles it), PARTIAL (partially implemented), MISSING (not implemented).
Evidence: file path and line/function name in the Bloodline commerce repo.

Total declarations: 83 (excluding 6 skipped legacy V1 tests).
Covered: 44 | Partial: 20 | Missing: 19

---

## Cluster 1 -- Users (user/admin/user.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|-----------|-------------|---------------|--------|----------|----------------|
| 1 | user:38 | return user by id | GET /admin/users/:id | COVERED | native/admin/shipping/14_users.sql:106 shop.api_get_users_one | -- |
| 2 | user:55 | list users | GET /admin/users | COVERED | native/admin/shipping/14_users.sql:33 shop.api_get_users | -- |
| 3 | user:72 | list users free text search | GET /admin/users?q= | COVERED | native/admin/shipping/14_users.sql:33 shop.api_get_users (q param) | -- |
| 4 | user:96 | update a user | POST /admin/users/:id | COVERED | native/admin/shipping/14_users.sql:144 shop.api_post_users_one | -- |
| 5 | user:118 | update authenticated user | POST /admin/users/me | COVERED | native/admin/shipping/15_roles.sql:89 shop.api_staffroles_me_revise | -- |
| 6 | user:143 | delete user + auth identity cascade | DELETE /admin/users/:id | PARTIAL | native/admin/shipping/14_users.sql:171 shop.api_delete_users_one (basic delete); p18_identity/p18_sql_writes.sql:30 shop.p18_user_delete_with_auth_cascade (cascade logic) | Wire p18_user_delete_with_auth_cascade into DeleteUsersOne route; verify auth identity and provider identity cleanup |
| 7 | user:191 | keep auth identity when other actors exist | DELETE /admin/users/:id | MISSING | p18_identity/p18_sql_writes.sql:30 shop.p18_user_delete_with_auth_cascade references non-existent tables (public.auth_provider_identity, auth_identity.user_id) | Fix SQL to use actual schema before wiring |
| 8 | user:253 | refuse delete when actor cannot grant roles | DELETE /admin/users/:id | MISSING | -- | Implement RBAC policy check before user deletion; compare actor policies against target user's roles |
| 9 | user:295 | prevent self-deletion | DELETE /admin/users/:id | PARTIAL | p18_identity/p18_sql_policy.sql:11 shop.p18_user_self_delete_guard; p18_identity/p18_sql_writes.sql:9 shop.p18_user_delete_check_self | Wire guard into shop.api_delete_users_one (14_users.sql:171) |
| 11 | user:347 | list auth providers | GET /admin/users/:id/auth-providers | COVERED | native/admin/shipping/15_roles.sql:203 shop.api_staffroles_providers | -- |
| 12 | user:357 | empty providers for user without auth identity | GET /admin/users/:id/auth-providers | PARTIAL | native/admin/shipping/15_roles.sql:203 shop.api_staffroles_providers (route exists) | Cannot create test user without auth identity in native; verify empty list behavior |
| 13 | user:374 | reset password token | POST /admin/users/:id/reset-password | COVERED | native/admin/shipping/14_users.sql:195 shop.api_staff_reset | -- |
| 14 | user:413 | reset password user not found | POST /admin/users/:id/reset-password | COVERED | native/admin/shipping/14_users.sql:195 shop.api_staff_reset (returns 404) | -- |
| 15 | user:428 | refuse reset token for non-emailpass user | POST /admin/users/:id/reset-password | MISSING | -- | Add cross-actor check: verify target user has emailpass provider before issuing token |
| 16 | user:463 | refuse reset token when actor cannot grant roles | POST /admin/users/:id/reset-password | MISSING | -- | Implement RBAC policy check before reset-password; compare actor policies against target user's roles |
| 22 | user:658 | fail create user with non-existent role | workflow | PARTIAL | native/admin/shipping/15_roles.sql:109 shop.api_staffroles_roles_grant (validates role exists) | Native validates role existence but workflow-style input (roles[] array) not supported |
| 23 | user:679 | create user with valid role | workflow | COVERED | native/admin/shipping/14_users.sql:117 shop.api_post_users (role param) | -- |
| 24 | user:710 | create user with scoped roles | workflow | PARTIAL | native/admin/shipping/15_roles.sql:26 shop.staffroles_assignment (format validation) | Native accepts role string but not scoped roles array; wire p18_user_create_with_roles |
| 25 | user:854 | create user with RBAC context (actor holds policies) | workflow | MISSING | -- | Implement rbac_context parameter and policy validation in user creation workflow |
| 26 | user:864 | reject create user when actor lacks policies | workflow | MISSING | -- | Same as #25 |
| 27 | user:880 | scoped actor can only assign roles within scope | workflow | MISSING | -- | Implement scope-matching logic in role assignment workflow |
| 28 | user:907 | skip validation when no rbac_context | workflow | COVERED | native/admin/shipping/14_users.sql:117 shop.api_post_users (no rbac_context check) | -- |
| 29 | user:1039 | list roles for user | GET /admin/users/:id/roles | COVERED | native/admin/shipping/15_roles.sql:101 shop.api_staffroles_roles | -- |
| 30 | user:1072 | empty roles for user with no roles | GET /admin/users/:id/roles | COVERED | native/admin/shipping/15_roles.sql:101 shop.api_staffroles_roles (returns empty array) | -- |
| 31 | user:1085 | assign roles when actor has policies | POST /admin/users/:id/roles | COVERED | native/admin/shipping/15_roles.sql:109 shop.api_staffroles_roles_grant | -- |
| 32 | user:1107 | fail assign roles when actor lacks policies | POST /admin/users/:id/roles | PARTIAL | native/admin/p18_identity/p18_sql_writes.sql:152 shop.p18_role_assignment_with_policy_check (SQL exists) | Wire into POST /admin/users/:id/roles route; currently only cross-tenant denial works |
| 33 | user:1185 | 404 for non-existent user | POST /admin/users/:id/roles | COVERED | native/admin/shipping/15_roles.sql:109 shop.api_staffroles_roles_grant (returns 404) | -- |
| 34 | user:1199 | reject scope without scope_id | POST /admin/users/:id/roles | PARTIAL | native/admin/shipping/15_roles.sql:26 shop.staffroles_assignment (format validation); p18_identity/p18_sql_writes.sql:178 scope completeness check | Wire scope validation into route handler |
| 35 | user:1220 | reject incomplete scope pair on unassign | DELETE /admin/users/:id/roles | PARTIAL | native/admin/shipping/15_roles.sql:160 shop.api_staffroles_roles_drop (format validation) | Add scope completeness check to batch unassign |
| 36 | user:1242 | remove role from user | DELETE /admin/users/:id/roles/:role_id | COVERED | native/admin/shipping/15_roles.sql:170 shop.api_staffroles_role_drop | -- |
| 37 | user:1284 | remove multiple roles | DELETE /admin/users/:id/roles | COVERED | native/admin/shipping/15_roles.sql:160 shop.api_staffroles_roles_drop | -- |
| 38 | user:1337 | fail remove role when actor lacks policies | DELETE /admin/users/:id/roles/:role_id | PARTIAL | native/admin/p18_identity/p18_sql_writes.sql:152 shop.p18_role_assignment_with_policy_check (SQL exists) | Wire RBAC check into DELETE /admin/users/:id/roles/:role_id route |

## Cluster 2 -- API Keys (api-key/admin/api-key.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|-----------|-------------|---------------|--------|----------|----------------|
| 39 | api-key:20 | entire lifecycle of API key | POST/GET/DELETE /admin/api-keys | PARTIAL | native/admin/shipping/13_keys.sql:78 shop.api_keyadmin_create (publishable only) | Add secret key type support; wire p18_key_create_with_token |
| 40 | api-key:82 | search API keys | GET /admin/api-keys?q= | PARTIAL | p18_identity/p18_sql_reads.sql:18 shop.p18_api_keyadmin_list (SQL exists) | Wire into GET /admin/api-keys route; currently base list rejects q param |
| 41 | api-key:126 | secret key authentication | POST /admin/regions (Basic auth) | MISSING | -- | Implement Basic auth with secret key tokens in HTTP transport layer |
| 42 | api-key:154 | fallback to bearer when key invalid | POST /admin/regions (Basic + Bearer) | MISSING | -- | Implement auth fallback logic in HTTP transport layer |
| 43 | api-key:212 | associate sales channels | POST /admin/api-keys/:id/sales-channels | COVERED | native/admin/shipping/13_keys.sql:148 shop.api_keyadmin_channels | -- |
| 44 | api-key:259 | throw if key not publishable | POST /admin/api-keys/:id/sales-channels | COVERED | native/admin/shipping/13_keys.sql:78 shop.api_keyadmin_create (rejects secret type) | -- |
| 45 | api-key:295 | throw if sales channel not exist | POST /admin/api-keys/:id/sales-channels | COVERED | native/admin/shipping/13_keys.sql:148 shop.api_keyadmin_channels (validates channel) | -- |
| 46 | api-key:321 | detach sales channels | POST /admin/api-keys/:id/sales-channels | COVERED | native/admin/shipping/13_keys.sql:148 shop.api_keyadmin_channels (remove param) | -- |
| 47 | api-key:387 | detach channels on delete | DELETE /admin/api-keys/:id | COVERED | native/admin/shipping/13_keys.sql:198 shop.api_keyadmin_delete (unlinks channels) | -- |

## Cluster 3 -- Publishable Keys (api-key/admin/publishable-key.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|-----------|-------------|---------------|--------|----------|----------------|
| 48 | pub-key:41 | retrieve publishable key by id | GET /admin/api-keys/:id | COVERED | native/admin/shipping/13_keys.sql:103 shop.api_keyadmin_get | -- |
| 49 | pub-key:60 | list publishable keys | GET /admin/api-keys?limit= | COVERED | native/admin/shipping/13_keys.sql:63 shop.api_keyadmin_list | -- |
| 50 | pub-key:72 | list with query search | GET /admin/api-keys?q= | PARTIAL | p18_identity/p18_sql_reads.sql:18 shop.p18_api_keyadmin_list (SQL exists) | Wire into route; same as #40 |
| 51 | pub-key:93 | create publishable key | POST /admin/api-keys | COVERED | native/admin/shipping/13_keys.sql:78 shop.api_keyadmin_create | -- |
| 52 | pub-key:113 | update publishable key | POST /admin/api-keys/:id | COVERED | native/admin/shipping/13_keys.sql:114 shop.api_keyadmin_update | -- |
| 53 | pub-key:133 | delete publishable key | DELETE /admin/api-keys/:id | COVERED | native/admin/shipping/13_keys.sql:198 shop.api_keyadmin_delete | -- |
| 54 | pub-key:161 | revoke publishable key | POST /admin/api-keys/:id/revoke | COVERED | native/admin/shipping/13_keys.sql:126 shop.api_keyadmin_revoke | -- |
| 55 | pub-key:211 | add sales channels | POST /admin/api-keys/:id/sales-channels | COVERED | native/admin/shipping/13_keys.sql:148 shop.api_keyadmin_channels | -- |
| 56 | pub-key:237 | remove sales channels | POST /admin/api-keys/:id/sales-channels | COVERED | native/admin/shipping/13_keys.sql:148 shop.api_keyadmin_channels | -- |
| 57 | pub-key:266 | list sales channels | GET /admin/api-keys/:id | COVERED | native/admin/shipping/13_keys.sql:29 shop.keyadmin_document (expands channels) | -- |

## Cluster 4 -- Audit Logs (audit/admin/audit-logs.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|-----------|-------------|---------------|--------|----------|----------------|
| 58 | audit:51 | record create with resource ID | POST /admin/customers | PARTIAL | native/admin/ops/60_audit.sql:74 shop.ops_audit_read (reads from Critical journal) | Native reads journal, not automatic middleware; cannot record denied/failed |
| 59 | audit:91 | record mutation with default action | POST /admin/customers/:id | PARTIAL | native/admin/ops/60_audit.sql:12 shop.ops_audit_document (action projection) | Same as #58 |
| 60 | audit:116 | record denied request | DELETE /admin/products (no auth) | MISSING | -- | Implement audit middleware recording 401 outcomes as "denied" |
| 61 | audit:136 | record validation failure | POST /admin/customers (invalid) | MISSING | -- | Implement audit middleware recording 400 outcomes as "failed" |
| 62 | audit:154 | record login in metadata | POST /auth/user/emailpass | MISSING | -- | Implement auth event recording with actor metadata |
| 63 | audit:193 | record password update actor | POST /auth/user/emailpass/update | MISSING | -- | Implement auth event recording for password updates |
| 64 | audit:225 | record secret API key actor | POST /admin/sales-channels (Basic auth) | MISSING | -- | Requires secret key auth (#41) first |
| 65 | audit:268 | application-controlled recording | POST /admin/sales-channels (audit: false) | MISSING | -- | Implement route-level audit suppression opt-out |
| 66 | audit:294 | no GET request recording | GET /admin/customers | COVERED | native/admin/ops/60_audit.sql:74 shop.ops_audit_read (journal only records mutations) | -- |
| 67 | audit:304 | list, filter, paginate, retrieve | GET /admin/audit-logs | COVERED | native/admin/ops/60_audit.sql:206 shop.api_get_audit_logs | -- |
| 68 | audit:349 | reject invalid sort order | GET /admin/audit-logs?order=action | PARTIAL | p18_identity/p18_sql_policy.sql:101 shop.p18_audit_sort_valid; p18_identity/p18_sql_validate.sql:157 shop.p18_audit_sort_order | Wire sort validation into GET /admin/audit-logs route |
| 69 | audit:356 | require audit_log:read policy | GET /admin/audit-logs | PARTIAL | native/admin/ops/audit.blood (uses Admin guard) | Replace general Admin guard with specific audit_log:read RBAC policy check |

## Cluster 5 -- Events (event/admin/events.spec.ts, unsupported.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|-----------|-------------|---------------|--------|----------|----------------|
| 70 | events:102 | failed event detail with hidden payload | GET /admin/events/failed/:id | COVERED | native/admin/ops/30_eventread.sql:133 shop.api_eventadmin_failed_get | -- |
| 71 | events:176 | retry failed events | POST /admin/events/failed/retry | PARTIAL | native/admin/ops/31_eventwrite.sql:192 shop.api_eventadmin_failed_retry | Response shape differs: native returns {ids, count}, Medusa expects {retried_count, skipped_count, error} |
| 72 | events:219 | reject empty retry selection | POST /admin/events/failed/retry | COVERED | native/admin/ops/31_eventwrite.sql:2 shop.event_write_values (validates input) | -- |
| 73 | events:237 | discard failed events | POST /admin/events/failed/discard | COVERED | native/admin/ops/31_eventwrite.sql:198 shop.api_eventadmin_failed_discard | -- |
| 74 | events:265 | delivered event detail with hidden payload | GET /admin/events/delivered/:id | COVERED | native/admin/ops/30_eventread.sql:118 shop.api_eventadmin_delivered_get | -- |
| 75 | events:316 | require policies for events | GET /admin/events/delivered | PARTIAL | native/admin/ops/eventread.blood (uses Admin guard) | Replace general Admin guard with event:read and event:payload RBAC policies |
| 76 | events:329 | suppress auth.password_reset | GET /admin/events/delivered | MISSING | -- | Add WHERE clause to exclude sensitive events from delivered list |
| 77 | events:329 | suppress auth.verification_requested | GET /admin/events/delivered | MISSING | -- | Same as #76 |
| 78 | events:375 | failed event not in delivered | GET /admin/events/delivered/:id | COVERED | native/admin/ops/30_eventread.sql (separate stores for failed/delivered) | -- |
| 79 | events:383 | list queued events and summary | GET /admin/events/queue, /summary | COVERED | native/admin/ops/60_audit.sql:241 shop.api_get_events_queue; native/admin/ops/60_audit.sql:269 shop.api_get_events_summary | -- |
| 80 | events:416 | list subscribers | GET /admin/events/subscribers | COVERED | native/admin/ops/30_eventread.sql:148 shop.api_eventadmin_subscribers | -- |
| 81 | events:442 | require policy per action | Multiple event routes | PARTIAL | native/admin/ops/eventread.blood (uses Admin guard) | Implement granular RBAC: event:read for list/detail, event:payload for payload reveal |
| 82 | unsupported:16 | non-storing bus summary null | GET /admin/events/summary | MISSING | -- | Native always stores events; no unsupported bus mode |
| 83 | unsupported:34 | non-storing bus 404 for stored | GET /admin/events/failed | MISSING | -- | Same as #82 |

## Cluster 6 -- Event Bus Subscriber Registration (event-bus/subscriber-registration.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|-----------|-------------|---------------|--------|----------|----------------|
| 84 | subscriber:25 | register subscribers, queue events | Internal (no HTTP) | PARTIAL | native/admin/ops/30_eventread.sql:1 shop.event_subscriber_registry; GET /admin/events/subscribers | Verify via subscribers endpoint; internal worker mode not directly testable |

## Cluster 7 -- Notifications (notification/admin/notification.spec.ts)

| # | Spec:Line | Declaration | Method & Path | Status | Evidence | Still Required |
|---|-----------|-------------|---------------|--------|----------|----------------|
| 85 | notif:65 | return feed notifications for requester | GET /admin/notifications | COVERED | native/admin/ops/10_notifications.sql:170 shop.api_notifications_list (filters by actor) | -- |
| 86 | notif:77 | cross-admin filter returns empty | GET /admin/notifications?to[]= | COVERED | native/admin/ops/10_notifications.sql:170 shop.api_notifications_list (implicit scoping) | -- |
| 87 | notif:86 | free-text search within requester's | GET /admin/notifications?q= | COVERED | native/admin/ops/10_notifications.sql:170 shop.api_notifications_list (q param) | -- |
| 88 | notif:107 | return requester's notification | GET /admin/notifications/:id | COVERED | native/admin/ops/10_notifications.sql:52 shop.api_notifications_get | -- |
| 89 | notif:118 | 404 for other admin's notification | GET /admin/notifications/:id | COVERED | native/admin/ops/10_notifications.sql:52 shop.api_notifications_get (tenant isolation) | -- |

---

## Summary

**COVERED (44):** Basic CRUD for users, API keys, audit logs, events, notifications; tenant isolation; role assignment/removal; password reset tokens; auth provider management; event retry/discard/payload reveal; notification scoping and search.

**PARTIAL (20):** Auth identity cascade on delete (basic delete works, cascade SQL references non-existent tables); self-deletion prevention (SQL exists, not wired into route); RBAC policy checks on role operations (existing route handles cross-tenant denial, but granular policy check SQL references non-existent tables); free-text search on API keys (valid SQL exists, not wired); secret key type support (valid SQL exists, not wired); audit log sort validation (pure logic exists, not wired); audit middleware recording (reads journal, not automatic); event retry response shape (differs from Medusa); granular event policies (uses general Admin guard).

**MISSING (19):** Keep auth identity when other actors exist (SQL references non-existent tables); RBAC check on user deletion; cross-actor reset-password check; RBAC check on reset-password; workflow-style user creation with rbac_context; secret key authentication via Basic auth; revoked key fallback to bearer; audit recording for denied/failed/auth events; application-controlled audit suppression; sensitive event suppression (auth.password_reset, auth.verification_requested); unsupported event bus mode.

## Critical SQL Bugs Found

Three p18 SQL functions reference non-existent tables/columns and would fail at runtime:
1. `shop.p18_user_delete_with_auth_cascade` -- references `public.auth_provider_identity` (does not exist) and `auth_identity.user_id`, `auth_identity.customer_id` (columns do not exist on `public.auth_identity`).
2. `shop.p18_role_assignment_with_policy_check` -- references `public.role` and `public.user_role` (neither exists); calls `shop.staffroles_batch` with 4 args when actual signature takes 1.
3. `shop.p18_audit_read_permitted`, `shop.p18_event_read_permitted`, `shop.p18_event_payload_permitted` -- JOIN with `public.rbac_role` (does not exist).

These must be fixed before the corresponding behaviors can be wired into routes. See PATCHES.md.

## Top Blockers to Full Parity

1. **Fix broken p18 SQL functions** -- 3 functions reference non-existent tables (auth_provider_identity, rbac_role, role, user_role). Must be rewritten to use actual schema before wiring.

2. **Wire valid p18 SQL functions into routes** -- 4 valid SQL functions need route wiring (self-delete guard, key search, audit sort validation, sensitive event filter).

3. **Implement audit middleware** -- Native reads from Critical journal; Medusa records every mutation/denial/failure via middleware. Requires new middleware layer.

4. **Implement secret key authentication** -- Transport layer change to support Basic auth with secret key tokens.

5. **Implement granular RBAC policies** -- Replace general Admin guard with specific policies (audit_log:read, event:read, event:payload).
