# P15 Native Audit -- Customers, Customer Groups, Export, Invites

## Scope

Five Medusa 2.25.6 integration specs, 63 total declarations:

| Spec | Declarations |
|---|---:|
| customer/admin/customer.spec.ts | 14 |
| customer/admin/customer-export.spec.ts | 3 |
| customer/store/customer.spec.ts | 15 |
| customer-group/admin/customer-group.spec.ts | 12 |
| invite/admin/invite.spec.ts | 19 |

## Existing SQL functions (shop schema)

Implementers must not duplicate these:

### Customer admin (native/admin/edits/10_customers.sql)
- `shop.admin_customer_find(t, rid)` -- resolve by ID or subject within tenant
- `shop.admin_customer_lock(t, rid)` -- row-locking variant
- `shop.admin_customer_document(c)` -- base JSON document
- `shop.admin_customer_details(c, fields)` -- projected document with optional groups/addresses expansion
- `shop.admin_customer_query(body, single)` -- field validation and selection
- `shop.api_get_customers(t, who, rid, sub_id, third_id, body)` -- list with q, groups, has_account, pagination
- `shop.api_get_customers_one(t, who, rid, sub_id, third_id, body)` -- single customer get
- `shop.admin_customer_profile(body)` -- validate create/update body
- `shop.admin_customer_write_fields()` -- resolve write-time field selection
- `shop.api_post_customers(t, who, rid, sub_id, third_id, body)` -- create with optional subject
- `shop.api_post_customers_one(t, who, rid, sub_id, third_id, body)` -- update/patch
- `shop.api_customerremove_delete_customers_id(t, who, rid, sub_id, third_id, body)` -- soft delete with cart detach, group unlink, address cleanup
- `shop.customer_export_csv(cells)` -- CSV row formatter
- `shop.api_dataexports_customers(t, who, rid, sub_id, third_id, body)` -- CSV/JSON export to artifact

### Customer admin addresses (native/admin/edits/11_addresses.sql)
- `shop.admin_address_document(a, customer)` -- address JSON with customer_id
- `shop.admin_address_fields(query)` -- address field selection
- `shop.admin_address_parent_fields()` -- parent customer fields after address ops
- `shop.admin_address_save(t, rid, target, body)` -- create or update with legacy support, default management
- `shop.api_get_customers_id_addresses(...)` -- list with filters, pagination, q
- `shop.api_get_customers_id_addresses_address(...)` -- single address get
- `shop.api_post_customers_id_addresses(...)` -- create address
- `shop.api_post_customers_id_addresses_address(...)` -- update address
- `shop.api_delete_customers_id_addresses_address(...)` -- soft delete with parent return

### Customer groups (native/admin/edits/12_groups.sql)
- `shop.edits_group_storage_name(t, label)` -- tenant-scoped unique name
- `shop.edits_group_lock(t)` -- advisory lock
- `shop.edits_group_document(t, gid, expand)` -- group JSON with members and optional customers
- `shop.edits_group_one(t, gid, expand)` -- single group wrapper
- `shop.edits_group_fields(body, searching)` -- field validation
- `shop.edits_group_project(doc, fields)` -- project group document
- `shop.edits_group_response(doc, fields)` -- response wrapper
- `shop.api_groups_list(...)` -- list with q, customer filter, pagination
- `shop.api_groups_get(...)` -- single group get
- `shop.edits_group_handles(data, cap)` -- validate member handle array
- `shop.edits_group_insert_links(t, gid, ids)` -- insert membership links
- `shop.edits_group_change_members(t, gid, body)` -- add/remove/replace members
- `shop.edits_group_write(t, who, gid, body, creating, fields)` -- create or update group
- `shop.api_groups_create(...)` -- create group
- `shop.api_post_customer_groups_one(...)` -- update group
- `shop.api_delete_customer_groups_one(...)` -- soft delete group with link cascade
- `shop.api_get_customer_groups_one_customers(...)` -- list members
- `shop.api_post_customer_groups_one_customers(...)` -- change members via group endpoint
- `shop.api_post_customers_id_customer_groups(...)` -- change groups via customer endpoint

### Invites (native/admin/shipping/16_invites.sql)
- `shop.invite_document(row_data, fresh_token)` -- invite JSON with roles
- `shop.api_get_invites(...)` -- list invites (limit 50)
- `shop.api_get_invites_one(...)` -- single invite get
- `shop.invite_seats(t, entries)` -- validate role/scope entries
- `shop.api_post_invites(...)` -- create invite with optional roles and scopes
- `shop.api_post_invites_one_resend(...)` -- regenerate token
- `shop.api_delete_invites_one(...)` -- delete invite
- `shop.api_invite_accept(...)` -- accept invite, create user, transfer roles

### Store customers (native/sql/60_customers.sql)
- `shop.customer_select_fields(selection, defaults, allowed)` -- store field selection
- `shop.customer_pick(document, fields)` -- project to allowed fields
- `shop.customer_get(t, who, rid, body)` -- get profile with addresses
- `shop.customer_profile_patch(body, creating)` -- validate store profile body
- `shop.customer_update(t, who, rid, body)` -- patch profile
- `shop.customer_register(t, who, rid, body)` -- register new customer

### Store addresses (native/sql/61_addresses.sql)
- `shop.address_document(a)` -- base address JSON
- `shop.address_fields()` -- allowed address fields
- `shop.store_address_document(a, fields)` -- projected store address
- `shop.address_list(t, who, rid, body)` -- list addresses
- `shop.address_get(t, who, rid, body)` -- single address
- `shop.address_owner(t, who)` -- resolve customer from auth subject
- `shop.address_save(t, who, target, body)` -- create/update address
- `shop.address_create(t, who, rid, body)` -- create entry point
- `shop.address_update(t, who, rid, body)` -- update entry point
- `shop.address_delete(t, who, rid, body)` -- delete entry point

### Cart customer link (native/sql/66_contacts.sql)
- `shop.link_customer(t, who, rid, body)` -- link cart to authenticated customer

## Per-capability audit

### 1. Admin customer CRUD (12 of 14 declarations COVERED, 2 PARTIAL)

**COVERED:**
- List customers with count, q search, groups filter, has_account filter, pagination, ordering, field selection -- `shop.api_get_customers` in `native/admin/edits/10_customers.sql:73`
- List customers in group -- same function, groups filter at line 105-111
- List with expand (*addresses, *groups) -- `shop.admin_customer_details` at line 40-58
- Create customer -- `shop.api_post_customers` at line 157, with subject, email validation, 409 on duplicate
- Update customer -- `shop.api_post_customers_one` at line 197, metadata merge, nullable fields
- Update metadata with merge/delete semantics -- same function, lines 214-217
- Fetch customer with expansions -- `shop.api_get_customers_one` at line 125
- Batch add/remove customer groups via customer endpoint -- `shop.api_post_customers_id_customer_groups` in `12_groups.sql:323`
- Group membership via group endpoint -- `shop.api_post_customer_groups_one_customers` in `12_groups.sql:314`
- Tenant isolation (second-admin gets 404) -- all functions filter by `metadata->>'tenant' = t`
- Reject non-admin (alice gets 403) -- operation policy in `admin/operations.blood`

**PARTIAL:**
- Delete customer and auth identity (spec line 515-567): `shop.api_customerremove_delete_customers_id` at `10_customers.sql:226` soft-deletes the customer, detaches carts, unlinks groups, removes addresses. It does NOT touch the auth identity or provider identity because the host manages authentication separately. Medusa cascades to `IAuthModuleService.retrieveAuthIdentity` and `listProviderIdentities`.
- Keep auth identity when other actors exist (spec line 569-633): Same function. Medusa nulls `customer_id` in `app_metadata` when another actor type remains. Native has no auth identity model to manipulate.

**Response fields:** `{id, object: "customer", deleted: true}` matches Medusa tombstone.

**Rejects:** 403 for non-admin, 404 for cross-tenant, 409 when customer has credit, 409 when cart lock contended.

### 2. Admin customer export (2 of 3 COVERED, 1 PARTIAL)

**COVERED:**
- CSV export with field projection -- `shop.api_dataexports_customers` at `10_customers.sql:281`, supports fields, filter (id/subject/email), batch_size, CSV format
- Export all customers without filter -- same function, empty filter matches all tenant customers

**PARTIAL:**
- JSON export with *addresses expansion (spec line 81-137): The native function supports `format: 'json'` and stores the result as an artifact. However, it only exports flat customer fields (`id, subject, email, first_name, last_name, phone, created_at, updated_at`). It does NOT support `*addresses` expansion. The Medusa test checks `addresses: expect.arrayContaining([expect.objectContaining({address_1: ...})])`. The native export also uses a different delivery mechanism (artifact stored in uploads table vs. Medusa's notification with file URL on disk).

**Response fields:** `{transaction_id, export: {id, resource, subject, format, fields, filter, batch_size, row_count, bytes, artifact_id, created_at}}`.

**Rejects:** 403 for non-admin (alice), 400 for duplicate fields, 400 for conflicting query/body fields, 409 when batch exceeds limit, 404 for cross-tenant artifact access.

### 3. Store customer registration and profile (5 of 15 COVERED, 4 PARTIAL, 6 MISSING)

**COVERED:**
- Fail without identity (spec line 62-76): `shop.customer_register` at `60_customers.sql:121` requires non-empty tenant and subject (line 127), which the bearer token provides. Unauthenticated requests get 403 from the route policy.
- Fail when email already taken by registered customer (spec line 202-255): Same function, 409 at line 135 when `has_account AND deleted_at IS NULL` exists for same tenant+subject.
- Publishable key required (spec line 547-591): Store route policy requires valid publishable key.
- Update customer (spec line 596-626): `shop.customer_update` at `60_customers.sql:99`, patches first_name, last_name, phone, metadata.

**PARTIAL:**
- Create with identity (spec line 78-123): `shop.customer_register` works but does not validate email against identity entity_id. Medusa checks that the request email matches the auth identity's entity_id or user_metadata.email. Native trusts the bearer token subject.
- Email case-insensitive match (spec line 365-393): Native uses subject from token, not email comparison.
- Third-party identity (spec line 395-424): Native trusts token subject regardless of provider.
- Identity with no email (spec line 453-481): Native allows registration as long as bearer token has a subject.

**MISSING:**
- Coexistence of registered and non-registered customers with same email (spec line 125-200): Medusa allows a `has_account: false` customer and a `has_account: true` customer to share the same email. Native `customer_register` uses `ON CONFLICT DO NOTHING` on the unique email index, which rejects the second registration.
- Workflow compensation for actor key rollback (spec line 257-299): Medusa tests that a failed `linkCustomerThenFailWorkflow` clears the `customer_id` from auth identity `app_metadata`. Native has no workflow engine or auth identity model.
- Email ownership validation against identity entity_id (spec line 330-363, 426-451, 483-516 x2, 518-543): Medusa validates that the request email matches the identity's entity_id for emailpass or user_metadata.email for third-party providers. Native does not perform this check; it trusts the bearer token's subject-to-customer mapping.

**Response fields:** `{customer: {id, email, first_name, last_name, phone, metadata, has_account, created_at, updated_at, addresses}}`.

**Rejects:** 403 for unknown identity, 400 for email change or subject change attempts, 400 for invalid field types, 409 for duplicate registration.

### 4. Admin customer groups (12 of 12 COVERED)

**COVERED:**
- Create group -- `shop.api_groups_create` via `edits_group_write` at `12_groups.sql:235`, with name validation, tenant-scoped storage name, metadata
- Fail on duplicate name -- same function, unique violation at line 277 returns 409
- Delete group -- `shop.api_delete_customer_groups_one` at line 293, cascades membership links
- Delete removes group from customer -- same function, line 300-301 updates `customer_group_customer` links
- List customers in group -- `shop.api_get_customers` with groups filter
- Update group name and metadata -- `shop.api_post_customer_groups_one` via `edits_group_write`, metadata merge
- Delete metadata nested key -- same function, empty-string removal at line 266
- List groups -- `shop.api_groups_list` at line 87, with q, pagination, customer filter
- List groups filtered by q -- same function, line 110
- Get group -- `shop.api_groups_get` at line 134
- Get group with *customers expansion -- same function, fields check at line 138
- 404 for nonexistent group -- `edits_group_one` at line 49-56

**Response fields:** `{customer_group/group: {id, name, metadata, created_by, created_at, updated_at, members, customers?}}`.

**Rejects:** 403 for non-admin, 404 for cross-tenant, 400 for empty members replacement, 400 for >1000 members, 409 for duplicate name.

### 5. Admin invites (12 of 19 COVERED, 1 PARTIAL, 6 MISSING)

**COVERED:**
- Create invite -- `shop.api_post_invites` at `16_invites.sql:117`, with email validation, token generation, expiry
- List invites -- `shop.api_get_invites` at line 28
- Get invite by ID -- `shop.api_get_invites_one` at line 44
- Accept invite -- `shop.api_invite_accept` at line 203, creates user, transfers roles, deletes invite
- Reject accepting with wrong session -- same function, line 229-233 checks customer email matches invite email
- Reject invalid token -- same function, token hash mismatch returns 404
- Reject already-accepted invite -- invite deleted on accept, returns 404
- Reject expired token -- same function, line 228 `expires_at > clock_timestamp()`
- Resend invite -- `shop.api_post_invites_one_resend` at line 169, regenerates token
- Delete invite -- `shop.api_delete_invites_one` at line 188
- Create invite with roles (admin/staff/viewer) -- `shop.api_post_invites` with `invite_seats` validation at line 56
- Create invite with scoped roles -- same function, store scope validation at lines 90-112
- Create invite without roles -- same function, roles array optional
- Handle non-existent role -- `invite_seats` returns 400 for roles not in (admin, staff, viewer) at line 78

**PARTIAL:**
- Create invite with super admin role (spec line 347-389): Native supports `admin` as a role value in `invite_seats`, but Medusa uses arbitrary RBAC role IDs from the RBAC module. The native implementation maps role names to fixed strings rather than looking up role records.

**MISSING:**
- RBAC policy checks on inviter (spec line 636-692): Medusa checks that the inviter holds the policies for every role they assign. Native has no per-policy RBAC validation; any admin can assign any role.
- Reject when any role among several is not grantable (spec line 694-710): Same missing check.
- Reject scoped invite to role actor cannot grant (spec line 712-730): Same.
- Scoped inviter scope validation (spec line 732-783): Medusa validates that a scoped inviter can only assign roles within their scope. Native has no scope-based inviter validation.
- Super admin can invite to any role via RBAC (spec line 785-796): While native admin can assign any role, the mechanism differs (fixed role names vs. RBAC module lookup).
- Invite role transfer to user with scope preservation (spec line 391-494): Native transfers roles at `api_invite_accept` line 245-247 but uses a simpler model without per-scope role assignments on the user.

**Response fields:** `{invite: {id, object: "invite", email, role, created_at, sent_at, expires_at, metadata, roles: [{role, scope?, scope_id?}], token?}}`.

**Rejects:** 403 for non-admin (alice), 404 for cross-tenant, 400 for invalid email, 400 for invalid role, 400 for non-existent store scope, 404 for invalid/expired token, 400 for already-authenticated user accepting.

## Summary of existing Blood test functions

- `edits_customers()` in `native/admin/edits/customers.blood` -- exercises admin customer CRUD, pagination, export, field selection, tenant isolation
- `edits_groups()` in `native/admin/edits/groups.blood` -- exercises group CRUD, membership, field selection, tenant isolation
- `edits_addresses()` in `native/admin/edits/addresses.blood` -- exercises admin address CRUD, legacy format, default management, pagination
- `shipping_invites()` in `native/admin/shipping/invites.blood` -- exercises invite lifecycle, roles, scopes, resend, accept, tenant isolation
- `native_profile()` in `native/http/profile.blood` -- exercises store customer profile patch, address CRUD, field selection, cross-tenant denial

## Five concrete absent behaviors

1. **Auth identity cascade on customer delete**: Medusa deletes the auth identity and provider identities when the customer is the last associated actor. Native customer removal has no auth identity model.
2. **Store customer coexistence with same email**: Medusa allows a registered and non-registered customer to share the same email address. Native rejects duplicate emails via unique constraint.
3. **Email ownership validation against identity entity_id**: Medusa validates that the registration email matches the auth identity's entity_id or user_metadata.email. Native trusts the bearer token subject without email comparison.
4. **Invite RBAC policy checks on inviter**: Medusa validates that the inviter holds the policies for every role they assign, including scope-based restrictions. Native allows any admin to assign any role.
5. **Customer export with address expansion**: Medusa supports `*addresses` expansion in customer exports. Native export only supports flat customer fields without relational expansion.
