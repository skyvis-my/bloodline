# P15 Upstream Contracts — Customers, Customer Groups, Export, Invites

Medusa 2.25.6 ground truth. 63 declarations across 5 spec files (one `it.each` with 2 parameterized values is shown as 2 rows, yielding 64 table rows).

## Cluster 1: Admin Customer CRUD (customer/admin/customer.spec.ts — 14 declarations)

| # | Declaration | Method & Path | Request Body | Status | Asserted Response Fields | Invariants |
|---|---|---|---|---|---|---|
| 1 | should list customers and query count | `GET /admin/customers` | — | 200 | `count`=4, `customers[]` with email | Returns all seeded customers with count |
| 2 | should list customers in group and count | `GET /admin/customers?groups[]=<groupId>` | — | 200 | `count`=3, `customers[]` with id | Filters by customer group membership via groups[] query param |
| 3 | should list customers with specific query | `GET /admin/customers?q=est2@` | — | 200 | `count`=1, `customers[]` contains email match | Text search on email via q param |
| 4 | should list customers with expand query | `GET /admin/customers?q=test1@email.com&fields=*addresses` | — | 200 | `count`=1, `customers[].addresses[]` with first_name, last_name | Field expansion via fields=*addresses |
| 5 | should create a customer | `POST /admin/customers` | `{email, first_name, last_name, metadata}` | 200 | `customer` with first_name, last_name, email, metadata | Creates customer with all provided fields |
| 6 | should correctly update customer | `POST /admin/customers/:id` | `{first_name, last_name, email, metadata}` | 200 | `customer` with updated fields | Full update of name, email, metadata |
| 7 | should correctly update customer metadata | `POST /admin/customers/:id` (twice) | `{metadata: {foo:"", bar:"bar2", baz2:"baz2"}}` | 200 | `customer.metadata` merges: null-value keys removed, new keys added, existing keys updated | Metadata merge semantics: empty string removes key, others merge |
| 8 | should fail when adding a customer group which doesn't exist | `POST /admin/customer-groups/does-not-exist/customers` | `{add: [customerId]}` | 404 | `type`="not_found", `message` contains entity reference | Non-existent group returns 404 not_found |
| 9 | should correctly update customer groups | `POST /admin/customer-groups/:id/customers` + `GET /admin/customers/:id?fields=*groups` | `{add:[id]}` / `{remove:[id]}` | 200 | `customer.groups[]` with id, length changes | Add/remove customers to/from groups; groups empty after all removals |
| 10 | should batch add and remove customer to/from customer groups | `POST /admin/customers/:id/customer-groups?fields=groups.id` | `{add:[...], remove:[...]}` | 200 | `customer.groups.length`=2, groups contain added ids | Batch link via customer-side endpoint; simultaneous add and remove |
| 11 | should fetch a customer | `GET /admin/customers/:id` | — | 200 | `customer` with id | Basic fetch by id |
| 12 | should fetch a customer with expand query | `GET /admin/customers/:id?fields=*addresses,*groups` | — | 200 | `customer.addresses[]` with is_default_billing, first_name, last_name; `customer.groups`=[] | Multi-field expansion; empty groups array |
| 13 | should delete a customer and its auth identity when the customer is the only associated actor | `DELETE /admin/customers/:id` | — | 200 | `id`, `deleted`=true, `object`="customer" | Auth identity and provider identities cascade-deleted when customer was sole actor |
| 14 | should keep the auth identity when another non-null actor type is still associated | `DELETE /admin/customers/:id` | — | 200 | (status only) | Auth identity preserved; customer_id set to null; other actor (user_id) kept; provider identities preserved |

## Cluster 2: Admin Customer Export (customer/admin/customer-export.spec.ts — 3 declarations)

| # | Declaration | Method & Path | Request Body | Status | Asserted Response Fields | Invariants |
|---|---|---|---|---|---|---|
| 15 | should export a JSON file with the customer's PII and addresses | `POST /admin/customers/export?id=<id>&fields=*addresses` | `{format:"json"}` | 200 (route sends 202) | `transaction_id` truthy; notification with title="Customer export", file.url ends with "-customer-exports.json", mimeType="application/json"; file contents array of 1 with id, email, first_name, last_name, company_name, addresses[] | Asynchronous export via workflow; notification created on completion; file contains expanded addresses |
| 16 | should export a CSV file when the format is csv | `POST /admin/customers/export?id=<id>` | `{format:"csv"}` | 200 (route sends 202) | `transaction_id` truthy; notification file mimeType="text/csv", url ends with "-customer-exports.csv"; CSV has 1 row with id, email | CSV format export; single customer by id filter |
| 17 | should export a file containing all customers when no id is provided | `POST /admin/customers/export` | `{format:"csv"}` | 200 (route sends 202) | `transaction_id` truthy; notification file mimeType="text/csv"; CSV has 2 rows with both customers | Export all customers when no id filter; row count matches total |

## Cluster 3: Store Customer Registration & Update (customer/store/customer.spec.ts — 15 declarations, 16 table rows)

| # | Declaration | Method & Path | Request Body | Status | Asserted Response Fields | Invariants |
|---|---|---|---|---|---|---|
| 18 | should fails to create a customer without an identity | `POST /store/customers` | `{email, first_name, last_name}` | 401 | — | No auth token → 401 |
| 19 | should successfully create a customer with an identity | `POST /store/customers` (with Bearer) | `{email, first_name, last_name, metadata}` | 200 | `customer` with email, first_name, last_name, has_account=true, metadata | Auth identity linked; has_account=true; metadata preserved (nested objects) |
| 20 | should successfully create a customer with an identity even if the email is already taken by a non-registered customer | `POST /store/customers` (with Bearer) | `{email, first_name, last_name}` | 200 | `customer` with email, first_name="Jane", has_account=true; admin list shows 2 customers (one has_account=true, one false) | Non-registered admin-created customer coexists with store-registered customer of same email |
| 21 | should fail to create a customer with an identity when the email is already taken by a registered customer | `POST /store/customers` (with Bearer) | `{email, first_name, last_name}` | 400 | `message`="Request already authenticated as a customer." | Second registration with same email rejected; actor_id already set |
| 22 | should clear the actor key when linking the customer is rolled back, allowing it to be linked again | (workflow-level, no HTTP) | — | — | auth_identity.app_metadata.customer_id=null after rollback; ="cus_second" after re-link | Workflow compensation clears auth metadata on failure |
| 23 | should fail to create a customer with an email that doesn't match the identity's email | `POST /store/customers` (with Bearer) | `{email:"other@medusa.js", ...}` | 401 | `message`="The customer's email must match the email of the authenticated identity"; no customer created | Email ownership: request email must match identity entity_id |
| 24 | should create a customer when the email matches the identity's email case-insensitively | `POST /store/customers` (with Bearer) | `{email:"registered@medusa.js", ...}` | 200 | `customer.email`="registered@medusa.js", has_account=true | Case-insensitive email match |
| 25 | should create a customer with the email provided by a third-party identity | `POST /store/customers` (with Bearer) | `{email:"social@medusa.js", ...}` | 200 | `customer.email`, has_account=true | Third-party provider (google) with user_metadata.email |
| 26 | should fail to create a customer with an email that doesn't match a third-party identity's email | `POST /store/customers` (with Bearer) | `{email:"other@medusa.js", ...}` | 401 | — | Third-party email mismatch rejected |
| 27 | should create a customer when the identity has no email | `POST /store/customers` (with Bearer) | `{email:"phone-user@medusa.js", ...}` | 200 | `customer.email`, has_account=true | Phone provider with no email in identity; request email accepted |
| 28 | should fail to create a customer when an emailpass identity's entity_id "attacker" doesn't match | `POST /store/customers` (with Bearer) | `{email:"victim@medusa.js", ...}` | 401 | —; no customer created | Non-email entity_id ("attacker") cannot match victim email |
| 29 | should fail to create a customer when an emailpass identity's entity_id " attacker@medusa.js" doesn't match | `POST /store/customers` (with Bearer) | `{email:"victim@medusa.js", ...}` | 401 | —; no customer created | Leading-space entity_id does not match |
| 30 | should fail to create a customer when only the identity's entity_id is an email and it doesn't match | `POST /store/customers` (with Bearer) | `{email:"other@medusa.js", ...}` | 401 | — | Custom provider with entity_id as email but no user_metadata.email; mismatch rejected |
| 31 | should fail when no publishable key is passed in the header | `POST /store/customers` (no headers) | `{email, ...}` | — | `{message:"Publishable API key required...", type:"not_allowed"}` | Middleware enforcement |
| 32 | should fail when publishable keys are invalid | `POST /store/customers` (invalid x-publishable-api-key) | `{email, ...}` | — | `{message:"A valid publishable key is required...", type:"not_allowed"}` | Invalid key rejected |
| 33 | should successfully update a customer | `POST /store/customers/me` (with Bearer) | `{first_name:"John2", last_name:"Doe2"}` | 200 | `customer` with id, first_name="John2", last_name="Doe2", email unchanged | Self-update via /me endpoint; email not in StoreUpdateCustomer validator |

Note: #22 is workflow-level (no HTTP route), counted as a declaration in the spec but not directly testable via HTTP. #31 and #32 test middleware, not the route handler itself.

## Cluster 4: Admin Customer Groups (customer-group/admin/customer-group.spec.ts — 12 declarations)

| # | Declaration | Method & Path | Request Body | Status | Asserted Response Fields | Invariants |
|---|---|---|---|---|---|---|
| 34 | creates customer group | `POST /admin/customer-groups` | `{name:"test group"}` | 200 | `customer_group` with name | Basic creation |
| 35 | should fail to create duplicate customer group | `POST /admin/customer-groups` | `{name:"vip-customers"}` | 400 | `type`="invalid_data", `message` contains "already exists" | Unique name constraint; 400 not 409 |
| 36 | should remove customer group | `DELETE /admin/customer-groups/:id` | — | 200 | `{id, object:"customer_group", deleted:true}`; subsequent GET returns 404 not_found | Soft delete; group no longer retrievable |
| 37 | should remove customer group from customer upon deletion | `DELETE /admin/customer-groups/:id` | — | 200 | Pre-deletion: `customer.groups` contains group; post-deletion: `customer.groups`=[] | Cascade unlink: deleting group removes it from customer's groups |
| 38 | should list customers in group and count | `GET /admin/customers?groups=<groupId>` | — | 200 | `count`=1, `customers[]` contains customer id | Filter customers by group via query param (replaces removed GET /admin/customer-groups/:id/customers) |
| 39 | should update group name & metadata | `POST /admin/customer-groups/:id` | `{name:"vip-customers-v2", metadata:{metaKey1:"metaValue1"}}` | 200 | `customer_group` with id, name, metadata merged (data1 preserved, metaKey1 added) | Metadata merge on update |
| 40 | should delete `metadata` nested key | `POST /admin/customer-groups/:id?fields=*customers` | `{name:"vip-customers-v2", metadata:{data1:null, data2:"val2"}}` | 200 | `customer_group` with metadata `{data1:null, data2:"val2"}`, `customers`=[] | Setting metadata key to null preserves null in response (not deletion in Medusa 2.x) |
| 41 | should retreive a list of customer groups | `GET /admin/customer-groups?fields=*customers` | — | 200 | `count`=1, `customer_groups[0]` with id and `customers` property | List with expansion; customers property present |
| 42 | should retrieve a list of customer groups filtered by name using `q` param | `GET /admin/customer-groups?q=vip-customers` | — | 200 | `count`=1, `customer_groups[0]` with id; no `customers` property | Text search by name; no expansion by default |
| 43 | should get customer group | `GET /admin/customer-groups/:id` | — | 200 | `customer_group` with id, name; no `customers` property | Single fetch without expansion |
| 44 | gets customer group with `customers` prop | `GET /admin/customer-groups/:id?fields=*customers` | — | 200 | `customer_group` with id, name, `customers`=[] | Expansion returns empty customers array |
| 45 | throws error when a customer group doesn't exist | `GET /admin/customer-groups/does-not-exist` | — | 404 | `type`="not_found", `message`="Customer group with id: does-not-exist not found" | 404 for non-existent group |

## Cluster 5: Admin Invites (invite/admin/invite.spec.ts — 19 declarations)

| # | Declaration | Method & Path | Request Body | Status | Asserted Response Fields | Invariants |
|---|---|---|---|---|---|---|
| 46 | should create, list, retrieve, and accept (deleting) an invite | `POST /admin/invites` + `GET /admin/invites` + `GET /admin/invites/:id` + `POST /admin/invites/accept?token=<token>` | Create: `{email}`; Accept: `{first_name, last_name}` | 200 | Created: `invite` with email; List: `invites[]` with both; Get: `invite` with email; Accept: `user` with email | Full lifecycle: create → list → get → register auth → accept; invite consumed on accept |
| 47 | should reject accepting an invite with another user's session | `POST /admin/invites/accept?token=<token>` (with session cookie) | `{first_name, last_name}` | 400 | `message`="The user is already authenticated and cannot accept an invite." | Already-authenticated user cannot accept; requires unauthenticated session |
| 48 | should fail to accept an invite given an invalid token | `POST /admin/invites/accept?token=<invalid>` (with Bearer) | `{first_name, last_name}` | 401 | `message`="Unauthorized" | Invalid/malformed token → 401 |
| 49 | should fail to accept an already accepted invite | `POST /admin/invites/accept?token=<token>` (second time) | `{first_name, last_name}` | 401 | `message`="Unauthorized" | Token invalidated after first accept |
| 50 | should fail to accept with an expired token | `POST /admin/invites/accept?token=<token>` (expired) | `{first_name, last_name}` | 401 | `message`="Unauthorized" | Expired invite token → 401 |
| 51 | should resend an invite | `POST /admin/invites/:id/resend` | — | 200 | `invite.token` defined and different from original | Resend regenerates token |
| 52 | should delete an invite | `DELETE /admin/invites/:id` | — | 200 | `{id, object:"invite", deleted:true}` | Soft delete |
| 53 | should create invite with roles and assign them to user on acceptance | `POST /admin/invites` + `POST /admin/invites/accept?token=<token>` | Create: `{email, roles:[{role_id}, {role_id}]}`; Accept: `{first_name, last_name}` | 200 | Created: `invite` with email; Accepted: `user` with email, first_name, last_name | RBAC: roles linked to invite; transferred to user on accept; invite assignments removed |
| 54 | should create invite with super admin role and assign it to user | `POST /admin/invites` + accept | Create: `{email, roles:[{role_id:superAdmin}]}` | 200 | `user` with email, first_name, last_name; user has 1 role assignment = superAdmin | Super admin role assignment through invite |
| 55 | should create invite with scoped roles and transfer the scopes to the user on acceptance | `POST /admin/invites` + accept | Create: `{email, roles:[{role_id, scopes:[{type,id},{type,id}]}, {role_id}]}` | 200 | `user`; 3 user role assignments (2 scoped + 1 unscoped); 0 invite assignments remain | Scoped roles: one assignment per scope; scopes transferred to user; invite assignments cleared |
| 56 | should create invite without roles and work normally | `POST /admin/invites` + accept | Create: `{email}`; Accept: `{first_name, last_name}` | 200 | `user`; 0 role assignments | No roles = clean acceptance with no RBAC assignments |
| 57 | should handle invite with non-existent role gracefully | `POST /admin/invites` | `{email, roles:[{role_id:"non_existent_role_id"}]}` | 400 | `message` contains "role" | Invalid role_id → 400 |
| 58 | should allow inviting to a role whose policies the actor holds | `POST /admin/invites` (limited inviter) | `{email, roles:[{role_id:productReader}]}` | 200 | `invite.email` | RBAC: inviter with matching policies can assign role |
| 59 | should allow inviting to a scoped role whose policies the actor holds | `POST /admin/invites` (limited inviter) | `{email, roles:[{role_id, scopes:[{type,id}]}]}` | 200 | — | Scoped role assignment when actor holds matching scoped policies |
| 60 | should reject inviting to a role with policies the actor does not hold | `POST /admin/invites` (limited inviter) | `{email, roles:[{role_id:mixed}]}` | 403 | `message` contains "You do not have permission to assign these roles"; no invite created | Actor lacks customer:create → rejected; verified via list returning 0 |
| 61 | should reject when any role among several is not grantable | `POST /admin/invites` (limited inviter) | `{email, roles:[{role_id:productReader}, {role_id:mixed}]}` | 403 | — | One ungrantable role in batch → entire request rejected |
| 62 | should reject a scoped invite to a role the actor cannot grant | `POST /admin/invites` (limited inviter) | `{email, roles:[{role_id:mixed, scopes:[{type,id}]}]}` | 403 | — | Scoped variant of ungrantable role also rejected |
| 63 | should only allow a scoped inviter to invite to roles within the scope they act in | (workflow-level) | — | — | Scoped inviter in org_A can invite within org_A; cannot invite in org_B or globally | Scope binding: inviter's scope constrains assignable scopes |
| 64 | should still allow a super admin to invite to any role | `POST /admin/invites` (adminHeaders) | `{email, roles:[{role_id:mixed}]}` | 200 | — | Super admin bypasses RBAC grant checks |

Note: #63 uses `createInvitesWorkflow` directly (not HTTP), testing scope enforcement at the workflow level.

## Response Shape Notes

### Customer object (Admin)
```
{
  id: string,
  email: string | null,
  first_name: string | null,
  last_name: string | null,
  company_name: string | null,
  phone: string | null,
  metadata: Record<string, unknown>,
  has_account: boolean,
  created_by: string | null,
  created_at: string,
  updated_at: string,
  deleted_at: string | null,
  // expandable:
  addresses: CustomerAddress[],
  groups: CustomerGroup[]
}
```

### Customer object (Store)
Same shape but includes `has_account: boolean` prominently. Store update does not allow email change.

### CustomerAddress object
```
{
  id: string,
  address_name: string | null,
  is_default_shipping: boolean,
  is_default_billing: boolean,
  company: string | null,
  first_name: string | null,
  last_name: string | null,
  address_1: string | null,
  address_2: string | null,
  city: string | null,
  country_code: string | null,
  province: string | null,
  postal_code: string | null,
  phone: string | null,
  metadata: Record<string, unknown>
}
```

### CustomerGroup object
```
{
  id: string,
  name: string,
  metadata: Record<string, unknown> | null,
  created_by: string | null,
  created_at: string,
  updated_at: string,
  deleted_at: string | null,
  // expandable:
  customers: Customer[]
}
```

### Invite object
```
{
  id: string,
  email: string,
  token: string (redacted in list/get responses),
  role: string | null,  // deprecated in favor of roles[]
  metadata: Record<string, unknown> | null,
  accepted: boolean,
  expires_at: string,
  created_at: string,
  updated_at: string,
  deleted_at: string | null
}
```

### List responses
- `GET /admin/customers` → `{customers: [], count, offset, limit}`
- `GET /admin/customer-groups` → `{customer_groups: [], count, offset, limit}`
- `GET /admin/invites` → `{invites: [], count, offset, limit}`

### Delete responses
- Customer: `{id, object: "customer", deleted: true}`
- Customer group: `{id, object: "customer_group", deleted: true}`
- Invite: `{id, object: "invite", deleted: true}`

### Export response
- `POST /admin/customers/export` → 202 `{transaction_id: string}`
- Completion signaled via notification module event
- Notification data: `{title: "Customer export", description: "Customer export completed successfully!", file: {url, filename, mimeType}}`

### Key behavioral notes
1. **Metadata merge**: On update, metadata keys with empty string values are removed; new keys are added; existing keys are updated. Null values in metadata are preserved (not deleted) for customer groups.
2. **Customer group membership**: Managed through two endpoints — `POST /admin/customer-groups/:id/customers` (group-side) and `POST /admin/customers/:id/customer-groups` (customer-side). Both accept `{add: string[], remove: string[]}`.
3. **Auth identity lifecycle**: Deleting a customer removes the auth identity only if the customer was the sole actor. If other actors (e.g., user) are linked, the identity is preserved with customer_id set to null.
4. **Store customer registration**: Requires a valid auth identity (Bearer token). Email must match the identity's entity_id or user_metadata.email (case-insensitive). Already-authenticated customers cannot re-register.
5. **Invite acceptance**: Requires an unauthenticated session (no existing actor_id). Token is single-use and time-limited. On accept, the invite is consumed and a user is created with the invite's email and the provided name fields.
6. **Invite RBAC**: Invites can carry role assignments (with optional scopes). On acceptance, role assignments transfer from invite to user. The inviter must hold policies covering all roles being assigned.
7. **Export is asynchronous**: Uses a workflow that produces a file artifact and sends a notification on completion. Supports JSON and CSV formats. Accepts customer id filter and field expansion.
8. **Publishable API key**: Store customer endpoints require a valid `x-publishable-api-key` header (middleware enforcement).
