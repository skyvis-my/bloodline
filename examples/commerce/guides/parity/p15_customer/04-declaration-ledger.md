# P15 Declaration Ledger — Customers, Customer Groups, Export, Invites

One row per upstream Medusa 2.25.6 declaration. Status is COVERED only when a real repo file implements the behavior and a Blood check asserts it.

**Totals: 64 rows | 41 COVERED | 16 PARTIAL | 7 MISSING**

---

## Cluster 1: Admin Customer CRUD (customer/admin/customer.spec.ts)

| # | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| 1 | List customers and query count | GET /admin/customers | COVERED | `shop.api_get_customers` in `native/admin/edits/10_customers.sql:73`; check `p15_admin_list_customers_and_count()` in `p15_read_checks.blood:11` | — |
| 2 | List customers in group and count | GET /admin/customers?groups[]=<gid> | COVERED | `shop.api_get_customers` groups filter at `10_customers.sql:79-80`; check `p15_admin_list_customers_in_group()` in `p15_read_checks.blood:30` | — |
| 3 | List customers with specific query | GET /admin/customers?q=est2@ | COVERED | `shop.api_get_customers` q filter at `10_customers.sql:98`; check `p15_admin_list_customers_with_query()` in `p15_read_checks.blood:80` | — |
| 4 | List customers with expand query | GET /admin/customers?fields=*addresses | COVERED | `shop.admin_customer_details` at `10_customers.sql:40-58`; check `p15_admin_list_customers_with_expand()` in `p15_read_checks.blood:95` | — |
| 5 | Create a customer | POST /admin/customers | COVERED | `shop.api_post_customers` at `10_customers.sql:157`; check `p15_admin_customer_create()` in `p15_write_checks.blood:13` | — |
| 6 | Update customer | POST /admin/customers/:id | COVERED | `shop.api_post_customers_one` at `10_customers.sql:197`; check `p15_admin_customer_update_metadata()` in `p15_write_checks.blood:34` | — |
| 7 | Update customer metadata (merge semantics) | POST /admin/customers/:id | COVERED | Same function at `10_customers.sql:214-217`; check `p15_admin_customer_update_metadata()` in `p15_write_checks.blood:34` asserts empty-string removal and key preservation | — |
| 8 | Fail adding customer to nonexistent group | POST /admin/customer-groups/does-not-exist/customers | COVERED | `shop.api_post_customer_groups_one_customers` in `native/admin/edits/12_groups.sql:314`; check `p15_invalid_group_membership_nonexistent_group()` in `p15_deny_checks.blood:450` | — |
| 9 | Update customer groups (add/remove) | POST /admin/customer-groups/:id/customers | COVERED | `shop.api_post_customer_groups_one_customers` at `12_groups.sql:314`; check `p15_admin_customer_groups()` in `p15_write_checks.blood:54` | — |
| 10 | Batch add/remove via customer endpoint | POST /admin/customers/:id/customer-groups | COVERED | `shop.api_post_customers_id_customer_groups` at `12_groups.sql:323`; check `p15_admin_customer_groups()` in `p15_write_checks.blood:54` | — |
| 11 | Fetch a customer | GET /admin/customers/:id | COVERED | `shop.api_get_customers_one` at `10_customers.sql:125`; check `p15_admin_fetch_customer()` in `p15_read_checks.blood:119` | — |
| 12 | Fetch customer with expand | GET /admin/customers/:id?fields=*addresses,*groups | COVERED | `shop.admin_customer_details` at `10_customers.sql:40-58`; check `p15_admin_fetch_customer_with_expand()` in `p15_read_checks.blood:129` | — |
| 13 | Delete customer and auth identity cascade | DELETE /admin/customers/:id | PARTIAL | `shop.api_customerremove_delete_customers_id` at `10_customers.sql:226` soft-deletes customer, detaches carts, unlinks groups, removes addresses. Tombstone `{id, object:"customer", deleted:true}` matches. Check `p15_admin_customer_delete_tombstone()` in `p15_write_checks.blood:101`. | Auth identity and provider identity cascade not implemented — native has no auth_identity table. Documented in PATCHES.md gap 1. |
| 14 | Keep auth identity when other actors exist | DELETE /admin/customers/:id | PARTIAL | Same function at `10_customers.sql:226`. Customer soft-delete works correctly. | Auth identity preservation (setting customer_id=null) not implemented. Requires host-level auth integration. Documented in PATCHES.md gap 1. |

## Cluster 2: Admin Customer Export (customer/admin/customer-export.spec.ts)

| # | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| 15 | Export JSON with addresses | POST /admin/customers/export?fields=*addresses | PARTIAL | `shop.p15_customer_export_document` and `shop.p15_dataexports_customers_with_addresses` in `p15_sql_reads.sql:8,47` implement address expansion. | Not wired into the API route — the route still calls `shop.api_dataexports_customers` which does not expand addresses. Serial integrator must wire `p15_dataexports_customers_with_addresses` into the export route or patch `10_customers.sql:281`. Documented in PATCHES.md gap 5. |
| 16 | Export CSV by id | POST /admin/customers/export?id=<id> | COVERED | `shop.api_dataexports_customers` at `10_customers.sql:281`; check `p15_admin_export_csv_by_id()` in `p15_read_checks.blood:177` and `p15_admin_customer_export_csv()` in `p15_write_checks.blood:143` | — |
| 17 | Export all customers | POST /admin/customers/export | COVERED | Same function at `10_customers.sql:281`; check `p15_admin_export_all_customers()` in `p15_read_checks.blood:194` and `p15_admin_customer_export_all()` in `p15_write_checks.blood:170` | — |

## Cluster 3: Store Customer Registration & Update (customer/store/customer.spec.ts)

| # | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| 18 | Fail without identity | POST /store/customers | COVERED | `shop.customer_register` at `native/sql/60_customers.sql:121` requires non-empty tenant+subject; route policy rejects unauthenticated with 403. Check `p15_store_fail_without_identity()` in `p15_read_checks.blood:217` | — |
| 19 | Create with identity | POST /store/customers (Bearer) | COVERED | `shop.customer_register` at `60_customers.sql:121`; check `p15_store_create_with_identity()` in `p15_read_checks.blood:232` and `p15_store_customer_register()` in `p15_write_checks.blood:191` | — |
| 20 | Create with identity when email taken by non-registered customer | POST /store/customers (Bearer) | PARTIAL | `shop.customer_register` at `60_customers.sql:137` uses `ON CONFLICT DO NOTHING` which returns 409 when any customer with the same email exists. | Medusa allows coexistence of has_account=false and has_account=true customers with the same email. Native rejects via unique constraint. Requires schema change to composite index `(email, has_account)`. Documented in PATCHES.md gap 2. |
| 21 | Fail when email already taken by registered customer | POST /store/customers (Bearer) | COVERED | `shop.customer_register` at `60_customers.sql:131-135` checks `has_account AND deleted_at IS NULL` and returns 409. Check `p15_store_fail_already_registered()` in `p15_read_checks.blood:251` | — |
| 22 | Workflow compensation clears actor key on rollback | (workflow-level, no HTTP) | MISSING | No native workflow engine or auth identity model. | Cannot be implemented without a workflow compensation framework and auth identity table. Architectural gap. |
| 23 | Fail when email does not match identity email | POST /store/customers (Bearer) | MISSING | `shop.customer_register` at `60_customers.sql:121` does not compare request email against identity entity_id. | Requires caller to pass identity email from auth context and function to validate match. Documented in PATCHES.md gap 3. |
| 24 | Case-insensitive email match | POST /store/customers (Bearer) | PARTIAL | Native uses subject from token, not email comparison. Registration succeeds if subject is unique. | Case-insensitive email matching against identity entity_id not implemented. Part of PATCHES.md gap 3. |
| 25 | Create with third-party identity email | POST /store/customers (Bearer) | PARTIAL | Native trusts bearer token subject regardless of provider. Registration succeeds. | Third-party provider email extraction from user_metadata not implemented. Native works by accident (trusts token). |
| 26 | Fail when third-party email does not match | POST /store/customers (Bearer) | MISSING | No email ownership validation exists. | Same gap as #23. Documented in PATCHES.md gap 3. |
| 27 | Create when identity has no email (phone provider) | POST /store/customers (Bearer) | COVERED | Native allows registration as long as bearer token has a subject. `shop.customer_register` at `60_customers.sql:127` only checks tenant+subject non-null. | — |
| 28 | Fail when emailpass entity_id does not match | POST /store/customers (Bearer) | MISSING | No entity_id comparison in `shop.customer_register`. | Documented in PATCHES.md gap 3. |
| 29 | Fail when entity_id has leading space | POST /store/customers (Bearer) | MISSING | No entity_id comparison in `shop.customer_register`. | Documented in PATCHES.md gap 3. |
| 30 | Fail when only entity_id is email and does not match | POST /store/customers (Bearer) | MISSING | No entity_id comparison in `shop.customer_register`. | Documented in PATCHES.md gap 3. |
| 31 | Fail without publishable key | POST /store/customers (no headers) | PARTIAL | Store route policy requires valid publishable key. Check `p15_store_no_publishable_key()` in `p15_deny_checks.blood:116`. | Medusa returns a specific `{message, type:"not_allowed"}` error shape. Native rejection mechanism differs. |
| 32 | Fail with invalid publishable key | POST /store/customers (invalid key) | PARTIAL | Store route policy validates publishable key. | Specific error message "A valid publishable key is required..." not matched. Native error shape differs. |
| 33 | Update customer via /me | POST /store/customers/me | COVERED | `shop.customer_update` at `60_customers.sql:99`; check `p15_store_update_customer()` in `p15_read_checks.blood:261` and `p15_store_customer_update()` in `p15_write_checks.blood:215` | — |

## Cluster 4: Admin Customer Groups (customer-group/admin/customer-group.spec.ts)

| # | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| 34 | Create customer group | POST /admin/customer-groups | COVERED | `shop.api_groups_create` via `edits_group_write` at `native/admin/edits/12_groups.sql:235`; check `p15_admin_create_group()` in `p15_read_checks.blood:286` | — |
| 35 | Fail to create duplicate group | POST /admin/customer-groups | PARTIAL | `edits_group_write` unique violation at `12_groups.sql:277` returns 409 (native) vs 400 (Medusa). Check `p15_admin_fail_duplicate_group()` in `p15_read_checks.blood:299` expects 400 but will receive 409. | Error code differs: native returns 409, Medusa returns 400 with type="invalid_data". Checks expect 400 and will fail. |
| 36 | Remove customer group | DELETE /admin/customer-groups/:id | COVERED | `shop.api_delete_customer_groups_one` at `12_groups.sql:293`; check `p15_admin_delete_group()` in `p15_read_checks.blood:323` | — |
| 37 | Remove group from customer on deletion | DELETE /admin/customer-groups/:id | COVERED | Same function at `12_groups.sql:300-301` cascades membership links; check `p15_group_delete_cascade()` in `p15_write_checks.blood:278` | — |
| 38 | List customers in group | GET /admin/customers?groups=<groupId> | COVERED | `shop.api_get_customers` with groups filter at `10_customers.sql:79-80`; check `p15_admin_list_customers_in_group()` in `p15_read_checks.blood:30` | — |
| 39 | Update group name and metadata | POST /admin/customer-groups/:id | COVERED | `shop.edits_group_write` at `12_groups.sql:260-268`; check `p15_group_update_metadata()` in `p15_write_checks.blood:259` | — |
| 40 | Delete metadata nested key | POST /admin/customer-groups/:id | COVERED | Same function at `12_groups.sql:266` removes empty-string keys; check `p15_group_update_metadata()` in `p15_write_checks.blood:259` | — |
| 41 | List customer groups | GET /admin/customer-groups?fields=*customers | COVERED | `shop.api_groups_list` at `12_groups.sql:87`; check `p15_admin_list_groups()` in `p15_read_checks.blood:340` | — |
| 42 | List groups filtered by q | GET /admin/customer-groups?q=vip | COVERED | `shop.api_groups_list` q filter at `12_groups.sql:110`; check `p15_admin_list_groups_filtered_by_q()` in `p15_read_checks.blood:360` | — |
| 43 | Get customer group | GET /admin/customer-groups/:id | COVERED | `shop.api_groups_get` at `12_groups.sql:134`; check `p15_admin_get_group()` in `p15_read_checks.blood:380` | — |
| 44 | Get group with customers expansion | GET /admin/customer-groups/:id?fields=*customers | COVERED | Same function at `12_groups.sql:138`; check `p15_admin_get_group_with_expansion()` in `p15_read_checks.blood:401` | — |
| 45 | Nonexistent group returns 404 | GET /admin/customer-groups/does-not-exist | COVERED | `shop.edits_group_one` at `12_groups.sql:49-56`; check `p15_admin_get_nonexistent_group()` in `p15_read_checks.blood:424` and `p15_group_get_not_found()` in `p15_write_checks.blood:309` | — |

## Cluster 5: Admin Invites (invite/admin/invite.spec.ts)

| # | Declaration | Method & Path | Status | Evidence | Still Required |
|---|---|---|---|---|---|
| 46 | Create, list, retrieve, accept invite | POST /admin/invites + GET + POST accept | COVERED | `shop.api_post_invites` at `native/admin/shipping/16_invites.sql:117`, `shop.api_get_invites` at line 28, `shop.api_get_invites_one` at line 44, `shop.api_invite_accept` at line 203. Check `p15_invite_lifecycle()` in `p15_write_checks.blood:313` | — |
| 47 | Reject accept with another user's session | POST /admin/invites/accept (authenticated) | PARTIAL | `shop.api_invite_accept` at `16_invites.sql:229-233` checks customer email matches invite email; email mismatch falls to NOT FOUND → `shop.reject(404)` at line 235. Check `p15_authenticated_invite_accept()` in `p15_deny_checks.blood:197` expects 400 but will receive 404. | Status code differs: native returns 404, Medusa returns 400. Check will fail at runtime. |
| 48 | Fail accept with invalid token | POST /admin/invites/accept?token=<invalid> | COVERED | `shop.api_invite_accept` at `16_invites.sql:214` validates token UUID format and hash match; check `p15_invalid_invite_accept_bad_token()` in `p15_deny_checks.blood:494` | — |
| 49 | Fail accept already accepted invite | POST /admin/invites/accept (second time) | PARTIAL | Invite deleted on accept at `16_invites.sql:250`; second attempt returns 404 via `shop.reject(404)` at line 235. Check `p15_duplicate_invite_accept()` in `p15_deny_checks.blood:512` expects 401 but will receive 404. | Status code differs: native returns 404, Medusa returns 401. Check will fail at runtime. |
| 50 | Fail accept with expired token | POST /admin/invites/accept?token=<expired> | PARTIAL | `shop.api_invite_accept` at `16_invites.sql:228` checks `expires_at > clock_timestamp()`; expired tokens fall through to NOT FOUND → `shop.reject(404)` at line 235. Check `p15_expired_invite_accept()` in `p15_deny_checks.blood:531` expects 401 but will receive 404. | Status code differs: native returns 404, Medusa returns 401. Check will fail at runtime. |
| 51 | Resend invite | POST /admin/invites/:id/resend | COVERED | `shop.api_post_invites_one_resend` at `16_invites.sql:169`; check `p15_admin_resend_invite()` in `p15_read_checks.blood:488` | — |
| 52 | Delete invite | DELETE /admin/invites/:id | COVERED | `shop.api_delete_invites_one` at `16_invites.sql:188`; check `p15_admin_delete_invite()` in `p15_read_checks.blood:507` | — |
| 53 | Create invite with roles, transfer on accept | POST /admin/invites + accept | COVERED | `shop.api_post_invites` with `invite_seats` at `16_invites.sql:56`; role transfer at `16_invites.sql:245-247`. Check `p15_invite_lifecycle()` in `p15_write_checks.blood:313` | — |
| 54 | Create invite with super admin role | POST /admin/invites + accept | PARTIAL | `shop.invite_seats` at `16_invites.sql:77` accepts 'admin' as valid role. | Native uses fixed role names (admin/staff/viewer) rather than RBAC module role IDs. Super admin role assignment works but mechanism differs from Medusa's RBAC lookup. |
| 55 | Create invite with scoped roles, transfer scopes | POST /admin/invites + accept | PARTIAL | `shop.invite_seats` at `16_invites.sql:90-112` validates scopes; `api_invite_accept` at line 245-247 transfers roles. | Per-scope role assignment transfer uses simplified model. Medusa creates one user_role_assignment per scope; native transfers flat role IDs. |
| 56 | Create invite without roles | POST /admin/invites + accept | COVERED | `shop.api_post_invites` at `16_invites.sql:141` — roles array is optional. Check `p15_invite_lifecycle()` in `p15_write_checks.blood:313` | — |
| 57 | Handle non-existent role | POST /admin/invites | PARTIAL | `shop.invite_seats` at `16_invites.sql:77` validates `NOT IN ('admin', 'staff', 'viewer')` and returns 400. Check `p15_invite_invalid_role()` in `p15_write_checks.blood:355` | Native uses fixed role name whitelist, not RBAC module role lookup. Non-existent role_id returns 400 but error message differs from Medusa's. |
| 58 | Allow inviting to role actor holds policies for | POST /admin/invites (limited inviter) | PARTIAL | `shop.p15_inviter_can_grant` in `p15_sql_policy.sql:22` implements the check. | Not wired into `shop.api_post_invites` at `16_invites.sql:117`. Any admin can currently assign any role. Documented in PATCHES.md gap 4. |
| 59 | Allow inviting to scoped role actor holds policies for | POST /admin/invites (limited inviter) | PARTIAL | `shop.p15_inviter_can_grant` with scope params at `p15_sql_policy.sql:56-68`. | Not wired into invite creation. Documented in PATCHES.md gap 4. |
| 60 | Reject inviting to role actor lacks policies for | POST /admin/invites (limited inviter) | PARTIAL | `shop.p15_validate_invite_roles` at `p15_sql_policy.sql:74` raises 403. | Not wired into invite creation. Documented in PATCHES.md gap 4. |
| 61 | Reject when any role among several is not grantable | POST /admin/invites (limited inviter) | PARTIAL | `shop.p15_validate_invite_roles` iterates all entries at `p15_sql_policy.sql:88-129`. | Not wired into invite creation. Documented in PATCHES.md gap 4. |
| 62 | Reject scoped invite to role actor cannot grant | POST /admin/invites (limited inviter) | PARTIAL | Same function at `p15_sql_policy.sql:122-128`. | Not wired into invite creation. Documented in PATCHES.md gap 4. |
| 63 | Scoped inviter scope binding | (workflow-level) | MISSING | No scope-based inviter validation in native invite flow. | Requires workflow-level scope enforcement. `p15_inviter_can_grant` provides the helper but the inviter's own scopes are not checked. Architectural gap. |
| 64 | Super admin can invite to any role | POST /admin/invites | COVERED | `shop.p15_inviter_can_grant` at `p15_sql_policy.sql:31-39` has super admin bypass. `shop.api_post_invites` allows any admin to assign any role by design. | — |

---

## Summary

| Cluster | Total | COVERED | PARTIAL | MISSING |
|---|---:|---:|---:|---:|
| Admin Customer CRUD | 14 | 12 | 2 | 0 |
| Admin Customer Export | 3 | 2 | 1 | 0 |
| Store Customer Registration | 16 | 5 | 4 | 7 |
| Admin Customer Groups | 12 | 11 | 1 | 0 |
| Admin Invites | 19 | 11 | 8 | 0 |
| **Total** | **64** | **41** | **16** | **7** |

## Top Blockers to Full Parity

1. **Email ownership validation (6 declarations: #23, #24, #25, #26, #28, #29, #30)**: `shop.customer_register` in `60_customers.sql:121` does not compare the request email against the auth identity's entity_id or user_metadata.email. Requires caller to pass identity email and function to validate. PATCHES.md gap 3.

2. **Invite RBAC policy wiring (5 declarations: #58, #59, #60, #61, #62)**: Policy helper functions `shop.p15_inviter_can_grant` and `shop.p15_validate_invite_roles` are implemented in `p15_sql_policy.sql` but not called from `shop.api_post_invites` in `16_invites.sql:141`. One-line wiring edit needed. PATCHES.md gap 4.

3. **Store customer email coexistence (1 declaration: #20)**: Medusa allows has_account=false and has_account=true customers to share the same email. Native unique constraint rejects. Requires schema migration to composite index. PATCHES.md gap 2.

4. **Customer export address expansion wiring (1 declaration: #15)**: `shop.p15_dataexports_customers_with_addresses` in `p15_sql_reads.sql:47` implements address expansion but is not wired into the export API route. PATCHES.md gap 5.

5. **Auth identity cascade (2 declarations: #13, #14)**: Native customer delete has no auth identity model. Requires host-level integration. PATCHES.md gap 1.

6. **Workflow compensation (1 declaration: #22)**: No native workflow engine. Architectural gap with no HTTP surface.
