# Native RBAC audit (lane p01)

Auditor: p01. Source of truth: the repo as of 81cc0064. No server was run.

## Authorization model

- `admin.identity.Actor` (`admin/access/identity.blood:5-9`) carries only `tenant`, `subject`, `admin` (bool). No roles, no permissions list.
- `admin.admission.check_access` (`admin/admission.blood:32-39`) enforces a single rule: `policy.admin && !actor.admin => Denied`. There is no role/policy lookup, no scope matching, and no permission cache.
- Test identities are a hardcoded fixture (`storefront/auth.blood:3-11`): `admin`, `colleague`, `second-admin` map to `admin: true`; everyone else is `admin: false`.
- `admin/filters.blood` is a generic filter accumulator for query strings, not RBAC field filtering.

## What the native side already does

### /admin/users/me and self-revision

- `admin/access/staffroles.blood:288-298` dispatches `STAFFROLES_ME` to `admin.users.get` and `STAFFROLES_ME_REVISE` to `revise`.
- `revise` (`admin/access/staffroles.blood:260-280`) accepts only `first_name` and `last_name`, refuses `email` and `role`.
- SQL: `shop.api_staffroles_me`, `shop.api_staffroles_me_revise` (`native/admin/shipping/15_roles.sql:83-99`).
- HTTP check: `shipping_roles_me` (`native/admin/shipping/roles.blood:12-34`).

### /admin/users/{id}/roles grant/list/delete

- `admin/access/staffroles.blood:84-243` implements `listing`, `grant`, `strip`, `withdraw`.
- `grant` validates scope (`store` only), checks store existence, and caps total seats at 16.
- SQL: `shop.api_staffroles_roles`, `shop.api_staffroles_roles_grant`, `shop.api_staffroles_roles_drop`, `shop.api_staffroles_role_drop`, `shop.staffroles_roster`, `shop.staffroles_batch`, `shop.staffroles_assignment`, `shop.staffroles_user`, `shop.staffroles_remove` (`native/admin/shipping/15_roles.sql:1-186`).
- HTTP check: `shipping_roles_assignments` (`native/admin/shipping/roles.blood:36-68`).

### /admin/users/{id}/auth-providers link

- `admin/access/staffroles.blood:245-258` implements `link` with add/remove delta.
- SQL: `shop.api_staffroles_providers`, `shop.api_staffroles_providers_link`, `shop.staffroles_providers`, `shop.staffroles_provider_view` (`native/admin/shipping/15_roles.sql:188-289`).
- HTTP check: `shipping_roles_links` (`native/admin/shipping/roles.blood:70-97`).

### /admin/users CRUD

- `admin/access/users.blood` (573 lines) handles `GET /admin/users`, `GET /admin/users/{id}`, `POST /admin/users`, `POST /admin/users/{id}`, `DELETE /admin/users/{id}`.
- SQL: `shop.api_get_users`, `shop.api_get_users_one`, `shop.api_post_users`, `shop.api_post_users_one`, `shop.api_delete_users_one`, `shop.staff_user_document`, `shop.staff_user_id`, `shop.staff_user_name`, `shop.staff_user_email`, `shop.staff_user_avatar` (`native/admin/shipping/14_users.sql`).
- User creation accepts `role` as a single string (`native/admin/shipping/14_users.sql:123-138`), stored in `metadata->>'role'`. No role array, no policy attachment.

### /admin/invites CRUD, resend, accept

- `admin/access/invites.blood` (925 lines) handles all invite operations.
- Invite creation accepts a `roles` array with `role_id` and optional `scopes` (`admin/access/invites.blood:225-267`).
- Role validation is a closed set: `["admin", "staff", "viewer"]` (`admin/access/invites.blood:25, 148-151`).
- SQL: `shop.api_get_invites`, `shop.api_get_invites_one`, `shop.api_post_invites`, `shop.api_post_invites_one_resend`, `shop.api_delete_invites_one`, `shop.api_invite_accept`, `shop.invite_document`, `shop.invite_seats` (`native/admin/shipping/16_invites.sql`).
- Invite acceptance inserts into `public.user_rbac_role` (`native/admin/shipping/16_invites.sql:246-249`).
- HTTP check: `shipping_invites` (`native/admin/shipping/invites.blood:3-62`).

### /admin/api-keys CRUD

- `admin/access/keyadmin.blood` (401 lines) handles API key management.
- API keys are tied to the creator, but authorization is the admin boolean, not the creator's roles.

### /admin/users/{id}/reset-password

- `admin/access/staffroles.blood:443-480` implements `reset`.
- SQL: `shop.api_staff_reset` (`native/admin/shipping/15_roles.sql` — not shown in the excerpt, but referenced in `admin/operations.blood:396`).

### /admin query field selection (non-RBAC)

- `admin/admission.blood:41-112` accepts `?fields=` on a small set of routes (CREATE, DRAFTS_GET, CALCULATE, PUBLISH, CATALOG_EDIT, VARIANTS_CREATE, BACKOFFICE_GET, ORDEROPS_UPDATE, PAYADMIN_AUTHORIZE).
- The allowlist is per-route, not role-based. This is Medusa-style field selection, not RBAC field filtering.

## What the native side does NOT do versus Medusa

### 1. /rbac/roles CRUD (MISSING)

Medusa's `rbac-roles.spec.ts` tests POST/GET/GET-id/POST-id/DELETE-id on `/rbac/roles`, with policy attachment, wildcard permissions, and super-admin protection. Native has no `/rbac/*` routes at all. The `user_rbac_role` join table exists, but there is no `rbac_role` or `rbac_policy` table in the prototype schema (`prototype/medusa/schema.sql` only has `user_rbac_role` and `invite_rbac_role`).

### 2. /rbac/policies CRUD (MISSING)

Medusa's `rbac-policies.spec.ts` tests POST/GET/GET-id/POST-id/DELETE-id on `/rbac/policies`, with assignable policy expansion and wildcard matching. Native has no policy table, no route, no handler.

### 3. /rbac/me/permissions (MISSING)

Medusa's `rbac-me-permissions.spec.ts` tests GET `/rbac/me/permissions`, returning the actor's expanded permissions and covered roles. Native's `/admin/users/me` returns only user identity (`admin/access/staffroles.blood:291`), no permissions list.

### 4. Permission caching (MISSING)

Medusa's `rbac-permission-caching.spec.ts` tests that permission changes are reflected after role/policy mutations. Native has no permission cache layer. The actor's `admin` boolean is static per request.

### 5. RBAC-driven field filtering (MISSING)

Medusa's `rbac-field-filtering.spec.ts` tests that response fields are filtered based on the actor's read permissions. Native's field selection is a per-route allowlist (`admin/admission.blood:49-103`), not role-based.

### 6. Super-admin bootstrap on first user (MISSING)

Medusa's `rbac-bootstrap-super-admin.spec.ts` tests that the first user created gets the super-admin role. Native's user creation (`native/admin/shipping/14_users.sql:123-138`) accepts a single `role` string, stored in metadata. No super-admin detection, no automatic role assignment.

### 7. Invite token visibility based on assignable roles (MISSING)

Medusa's `rbac-invites.spec.ts` tests that invite tokens are listed only for invites whose roles the actor can assign. Native's invite listing (`admin/access/invites.blood`) returns all invites to any admin, with no role-based filtering.

### 8. Export filtering based on role permissions (MISSING)

Medusa's `rbac-exports.spec.ts` tests that exports exclude relations the actor cannot read. Native's exports (`admin/jobs/dataexports.blood:44-55`) are gated only by `actor.admin`, with no role-based column or relation filtering.

### 9. Role-based authorize middleware (MISSING)

Medusa's `rbac-authorize.spec.ts` tests that routes are guarded by policy checks, with scope matching and API key role resolution via creator. Native's `admin.admission.check_access` (`admin/admission.blood:32-39`) only checks the admin boolean. No scope matching, no policy lookup, no API key role resolution.

### 10. API key role resolution via creator (MISSING)

Medusa's `rbac-authorize.spec.ts` tests that secret API keys act with the roles of the user who created them. Native's API keys (`admin/access/keyadmin.blood`) are tied to the creator, but authorization is the admin boolean, not the creator's roles.

## Existing shop SQL function names (RBAC-related)

The following functions are already defined in the `shop` schema. Implementers must not duplicate them.

From `native/admin/shipping/15_roles.sql`:
- `shop.staffroles_user`
- `shop.staffroles_assignment`
- `shop.staffroles_batch`
- `shop.staffroles_roster`
- `shop.api_staffroles_me`
- `shop.api_staffroles_me_revise`
- `shop.api_staffroles_roles`
- `shop.api_staffroles_roles_grant`
- `shop.api_staffroles_roles_drop`
- `shop.api_staffroles_role_drop`
- `shop.staffroles_remove`
- `shop.staffroles_providers`
- `shop.staffroles_provider_view`
- `shop.api_staffroles_providers`
- `shop.api_staffroles_providers_link`

From `native/admin/shipping/14_users.sql`:
- `shop.api_get_users`
- `shop.api_get_users_one`
- `shop.api_post_users`
- `shop.api_post_users_one`
- `shop.api_delete_users_one`
- `shop.staff_user_document`
- `shop.staff_user_id`
- `shop.staff_user_name`
- `shop.staff_user_email`
- `shop.staff_user_avatar`

From `native/admin/shipping/16_invites.sql`:
- `shop.api_get_invites`
- `shop.api_get_invites_one`
- `shop.api_post_invites`
- `shop.api_post_invites_one_resend`
- `shop.api_delete_invites_one`
- `shop.api_invite_accept`
- `shop.invite_document`
- `shop.invite_seats`

From `native/sql/91_admin.sql`:
- `shop.admin_query`
- `shop.admin_request`

From `native/admin/shipping/14_users.sql` (reset password):
- `shop.api_staff_reset`

## Summary

The native commerce example implements user↔role assignment, invite redemption, and user directory CRUD, but lacks the entire RBAC module API (`/rbac/roles`, `/rbac/policies`, `/rbac/me/permissions`), permission caching, RBAC-driven field filtering, super-admin bootstrap, invite token visibility filtering, export filtering, and role-based authorization middleware. The authorization model is a single admin boolean, not a role/policy system. The prototype schema lacks `rbac_role` and `rbac_policy` tables. Implementers will need to create these tables in the `shop` schema with the `p01_` prefix, add the `/rbac/*` routes to `admin/operations.blood`, implement the handlers in `native/admin/p01_rbac/`, and extend the authorization middleware to check roles and policies.
