# Critical in Admin

Run `sh examples/commerce/run.sh blood test` from the repository root for the library tests. Run `sh examples/commerce/run.sh` from the repository root for end-to-end qualification with a disposable PostgreSQL database. The script builds the application, exercises HTTP requests and checks committed database state. Its worker publishes only to a local test table.

## Library boundary

The external Borm repository owns `features/run-transactions/postgres`. The [example runner](../run.sh) fetches the transaction, select and mutation packages pinned in [package.lock](../package.lock). Admin uses the [standalone Critical runtime](../../../extensions/critical/README.md) to reserve receipts within its transactions, evaluate command policy, select retries and reconcile outcomes. Borm owns the PostgreSQL transaction, lock ordering, database timeouts, guarded mutations and rollback. The separate HTTP receipts extension supports delivery workflows such as webhooks.

Admin prepares the command once. `critical.run` reserves its receipt and owns the transaction through commit or rollback. The adapter uses the same connection for the domain write and evidence. Use `tenant_delete` for a known row count and `tenant_clear_links` when a parent may have zero or more links. For dependent PostgreSQL stages, `tenant_plan` binds the tenant as `$1`. Each stage still needs an explicit tenant predicate or a join to a scoped row.

### Declaring a policy

Choose the audience and permitted input explicitly in [the operation table](../admin/operations.blood).
Use `get` for a read with empty input or a query. The `post` and `delete`
constructors require a key policy. Use `.Required` for a retriable write
and `.Optional` only when an unkeyed attempt is acceptable. Keep unusual
combinations such as a GET probe explicit with `endpoint`.
A probe always needs a key. A read or refresh has no key argument.
The runtime retains `critical.policy` for existing callers.

These declarations describe what the server must check. The server still
authenticates the caller and checks permissions on every attempt, including
replays. The [route tests](../admin/route_contract_tests.blood) independently
check the audience against the route and its explicit exceptions.

### Executing a statement

Use Critical’s tenant helpers with Borm selects and mutations for ordinary reads and writes. For multi-stage PostgreSQL work, use `critical.tenant_plan` with explicit tenant predicates. Keep request values in the bind vector. Use `critical.page` for paginated documents, or page the raw rows first when rendering each document is expensive.

Pass the resulting Borm `Bound` to [admin.db](../admin/db.blood). Use `query_row` for one document, `command_row` for a command that can return a refusal, and `exec` when the handler must check the affected count. For joined reads, `locked` restricts locking to predefined modes and aliases. The `returning` helper accepts a trusted SQL projection for JSON expressions that Borm’s column list cannot represent. Never pass client text as a projection.

The [boundary check](../checks/boundary.blood) detects direct driver calls in Admin source. It cannot establish tenant isolation or transaction behavior. The live [shipping check](../storefront/checks/shipping_scope.blood) uses the same option ID in two shops and verifies independent reads, updates and deletes. The qualification harness keeps independent SQL probes for database evidence and fault injection.

## Command reference

| Area | Entry point | Use and evidence |
| --- | --- | --- |
| 1. Managed transactions | [execute_actions](../../../extensions/critical/runtime/commands/operations.blood) | Give it an idle connection and a validated intent. [Qualification](../storefront/qualification.blood) checks that an interrupted or failed command can be resubmitted. |
| 2. Tenant boundaries | [tenant_read, tenant_join, tenant_update, tenant_delete](../../../extensions/critical/runtime/commands/operations.blood) | Bind the authenticated tenant on the base table and include tenant equality in every join. Supply trusted Borm expressions. |
| 3. Optimistic edits | `apply_edit` | [Checkout](../admin/cart/workflow.blood) scopes edits to a cart and expected version. |
| 4. Ordered locks | `lock_plan and hold` | Use the same resource names across competing commands. Take gates inside the transaction, before row locks. |
| 5. Original response | [retain and stored](../../../extensions/critical/runtime/responses/response.blood) | [Cart creation and native capture and refund](../admin/receipts.blood) support a 24-hour window with explicit representation requests. Reauthorize each replay. |
| 6. Reconciliation | [reconcile](../../../extensions/critical/runtime/commands/reconcile.blood) | GET checks identity and version. POST to `/store/commands/status` also checks the submitted payload. |
| 7. Retry | [Attempt.after_abort](../../../extensions/critical/runtime/commands/retry.blood) | Retry confirmed serialization or deadlock aborts after rollback. Reconcile uncertain commits. [Fixtures](../storefront/sql/admin_seed.sql) exercise retry and exhaustion. |
| 8. Time budget | [remaining](../admin/receipts.blood) and [Execution](../../../extensions/critical/runtime/commands/deadline.blood) | Admin charges authentication and connection acquisition against five seconds. PostgreSQL transaction timeouts depend on server support. |
| 9. State transitions | [Machine](../admin/states.blood) | [Aftersales](../admin/operations/aftersales.blood) resolves allowed edges and expected state. |
| 10. Invariants | `apply` | [Refunds](../admin/returns/refunds.blood) enforce the available balance. Partial or oversized writes roll back. |
| 11. Page totals | [page](../../../extensions/critical/runtime/responses/pagination.blood) | [Tax providers](../admin/configuration/featureinfo.blood) preserve totals past the last row. |
| 12. Atomic batches | `batch` | Preflight up to 64 statements and 1,024 promised rows. Check each affected count. |
| 13. PostgreSQL decoding | `cell and whole` | [Admin decoding](../admin/db.blood) handles missing columns and unsigned overflow. |
| 14. Bulk upsert | `BulkUpsert` | `merge_rows` counts inserts and updates together. Include tenant in the conflict key. Deduplicate the input first. |
| 15. Relationships | [membership_delta](../../../extensions/critical/runtime/commands/membership.blood), `link_set` | [Location links](../admin/fulfillment/fulfillmentcfg.blood) lock the tenant’s location, then lock referenced providers or channels in ID order. Critical preserves unmentioned links, caps the final set at 64, and applies it in the same transaction. |
| 16. Aggregation | `Grouped` | Refunds use a grand total with a zero fallback. |
| 17. Filters and sorts | `Borm allowlists` | [Search](../admin/catalog/search.blood) binds the term separately from field names. |
| 18. Returning values | `returned` | [Qualification](../storefront/qualification.blood) reads one ID, version and count tuple. |
| 19. Import staging | `stage_rows` | [Product imports](../admin/products/productimport.blood) verify the header and accepted line count before confirmation. |
| 20. Composition | `Action` | Build create, revise and remove steps for one receipt. Derive intent semantics from all input affecting those steps. |
| 21. Outbox | [take_task and settle_task](../../../extensions/critical/runtime/commands/tasks.blood) | New outbox events enqueue external subscribers in the same transaction. Historical records require explicit backfill. |
| 22. Consumers | [deliver_local](../../../extensions/critical/runtime/commands/tasks.blood) | Commit the inbox claim and a one-row local effect together. [Worker](../storefront/worker.blood) exits before acknowledgement on its first run. |
| 23. Workflow recovery | [schedule_run](../admin/migrations/99/99_tasks.sql) | Persist an ordered plan. Only the first unfinished step is eligible. A changed plan under the same ID conflicts. |
| 24. Compensation | [undo_queue through undo_settle](../../../extensions/critical/runtime/commands/compensation.blood) | [Database checks](../storefront/sql/extension_evidence.sql) cover reverse order and recorded effects. Applications define the actual undo operation. |
| 25. Audit | [Evidence](../admin/migrations/99/99_evidence.sql) | [Checkout evidence](../storefront/sql/evidence.sql) checks the actor, receipt and completed flag. |
| 26. Contracts | [Contract](../../../extensions/critical/runtime/commands/contract.blood) | [Receipt preparation](../admin/receipts.blood) combines route policy, version and replay rules. |
| 27. Errors | [Fault](../../../extensions/critical/runtime/responses/errors.blood) | [Dispatch](../admin/server.blood) translates domain failures to HTTP responses. |
| 28. Observability | [Monitoring views](../admin/migrations/99/99_tasks.sql) | Owners can query `critical.command_metrics` for hourly commits and `critical.task_metrics` for backlog, expired leases and attempts. These are database snapshots. |
| 29. Retention | [Lifecycle SQL](../admin/migrations/99/99_retention.sql) | [Owner maintenance](OPERATIONS.md#transaction-and-scope) purges expired responses and archives checkouts while retaining key identity. |
| 30. Qualification | [Harness](../run.sh) | [HTTP checks](../storefront/verify.blood), [interrupted transactions](../storefront/qualification.blood), [leases](../storefront/sql/tasks.sql) and [restart evidence](../storefront/sql/delivered.sql) run together. |

## Worker operation

Use a dedicated worker login with the function grants in [the test setup](../storefront/sql/tasks.sql). Skip the demo tables and test fixtures in a deployment. Grant scheduling separately to trusted producers. A worker login can process all tenants granted through these functions, so keep it separate from HTTP credentials.

Claim work on an idle connection. For a remote effect pass the stable task ID as the provider's idempotency key. A lease lasts 1–300 seconds. Acknowledge with the current lease token. A stale acknowledgement leaves the newer attempt intact. An expired eighth attempt or explicit quarantine blocks later steps. Investigate the receiver's recorded outcome before operator recovery. Keep inbox records for the entire redelivery window.

Admin's administrative event simulation and external worker state are separate. Use the task metrics for external work. The example supplies no production transport or automatic backfill.

## Variant discovery

[Variant reads](../admin/variants/variantstore.blood) use [tenant_read and projection](../../../extensions/critical/runtime/commands/operations.blood). Borm binds the tenant before the route appends the variant ID, region and field list. [Request scope](../admin/access/scope.blood) checks key revocation and channel membership before installing transaction-local PostgreSQL settings. The product and variant queries share the same publication view. Cart access uses Critical tenant predicates with a Borm read of the original selector and channel. Keyed cart receipts include the selector in their request fingerprint. Commit or rollback clears the selection before the pool reuses the connection. The public key record selects channels within the authenticated tenant.

Use `projection` to resolve a route's public field list. An empty selection uses the defaults. A leading plus expands those defaults. Explicit fields replace them. Duplicate and unsupported paths are rejected. The route always retains the variant ID. Calculated USD prices convert the persisted cent amount to dollars at the response boundary. Exact price assertions supplement the upstream type check.

## Commands without input fields

[Critical.empty_command](../../../extensions/critical/runtime/commands/operations.blood) distinguishes an absent body from an explicit empty JSON object. Both forms are valid for cart linking and completion. Cart linking always uses the authenticated subject. Completion uses the distinction to return a receipt for a bodyless request and an expanded order for an explicit object. Arrays, unknown fields and malformed JSON fail validation before either mutation.

## Selecting tenant keys

Use [tenant_keys](../../../extensions/critical/runtime/commands/operations.blood) when a read starts from one tenant's IDs and needs a custom aggregate or projection. It builds the key selection with Borm and binds the tenant as the first parameter. Supply schema, table, alias and column separately from application code. The [customer-group reader](../admin/customers/groupapi.blood) selects group IDs, the [customer reader](../admin/customers/customeradmin.blood) selects subjects and [variant discovery](../admin/variants/variantstore.blood) selects variant IDs. Each outer query also checks tenant equality when joining back to these keys because a second tenant can use the same ID.

## Owner-scoped lists

[owned_keys](../../../extensions/critical/runtime/commands/operations.blood) builds a Borm ID selection for relations keyed by tenant and subject. Give it the actor from the host identity hook and fixed schema and table identifiers. The [address book](../admin/addresses/addressbook.blood) uses the bound keys before filtering or counting. The outer join checks both identities again because IDs alone need not be unique across tenants.

### Payment session replacement

`critical.child_state` builds a Borm lock query for one child selected by tenant and a unique parent key. Admin checks the shopper's cart and locks the collection before requesting the child lock. A partial unique index enforces one current row per `(tenant, collection_id)`. The lock targets the current sessions view. Once the session lock is held, a separate statement sees any capture committed during the wait. Removing the old session and creating the replacement share the Critical transaction. A failed insert or stale quote rolls back the removal. The helper does not establish ownership on its own.

### Locking a cart through a collection

`critical.owned_parent` uses Borm to join the child to the parent by tenant and foreign key. The query binds the tenant, shopper and child ID, then locks only the matching parent. Admin uses it for regional session requests. Checkout already knows the cart ID and takes the same lock through `critical.owned_state`. Read the region, completion flag and collection amount in subsequent statements so that a transaction waiting for the cart sees changes committed by the previous writer. The paired cart-lock test exercises that wait with a real competing transaction.

### Deterministic ordering

`critical.stable_order` validates both the requested sort field and the unique fallback against a route allowlist and the identifier grammar. Admin’s currency listing uses the resulting expression to assign row numbers before `critical.page` applies the requested window. For example, ordering by decreasing decimal digits uses ascending currency code to resolve ties. Borm binds the search, code list and projection separately.

### Exclusive membership

`critical.alpha_key` validates the byte width and folds ASCII letters to lowercase. Currency lookup uses it before binding code filters to a paginated query or binding a single code to a Borm select. The global currency catalog is read-only for the shop role. Tenant checkout currency settings are separate.

`critical.reference_check` builds a Borm bound query for up to 512 text keys. It returns the first missing zero-based position in input order, or no rows for valid keys. Admin uses it to identify an unknown country before assigning countries. The foreign key enforces the relationship at write time.

`critical.exclusive_members` accepts a Borm membership description and a bound list of member keys. The parent must already be locked. A unique constraint on tenant and member allows only one parent to own each key. The helper takes conflicting keys in sorted order and returns the position of the first unavailable input. A caller receiving `Taken` or `Invalid` must abort the transaction. Admin uses this to roll back the region, country assignments and price preference together. Ordinary payment provider links remain many-to-many.

### Ordered command batches

[Critical batch evidence](../../../extensions/critical/runtime/commands/contract.blood) lets a route accept an array while keeping the existing object receipt format. It wraps the original bytes under a reserved field. PostgreSQL checks nested duplicates before JSONB normalization. Order remains significant, and existing single-object receipts stay unchanged. [Admin](../admin/receipts.blood) opts in for stock location creation only. The handler validates every item before inserting any rows and joins the generated keys to input positions to restore order.

[Stock location reads](../admin/fulfillment/locations.blood) use Critical pagination for exact name, partial name and sales-channel membership filters. The detail query binds tenant and ID through Borm. Fulfillment-set validation uses `critical.unexpected_fields` to report unknown top-level fields in request order. Location deletion locks the parent before removing its owned warehouse records and their dependent zones.

### Calling a tenant-scoped database function

[critical.call_result](../../../extensions/critical/runtime/commands/calls.blood) binds the authenticated tenant first and supplies consecutive placeholders for the other arguments. Pass fixed schema and function names from application code. The function must enforce its tenant argument. A rejected plan returns `.None`, database errors propagate and the caller decides how to handle empty rows or business status values. See [index jobs](../admin/jobs/indexjobs.blood).

For casts and empty-value handling, use [critical.tenant_procedure](../../../extensions/critical/runtime/commands/procedures.blood). Each argument carries its value and determines the SQL expression for its slot. For example, `[.Text(id.clone()), .Jsonb(body.clone()), .Boolean(creating)]` follows the tenant with `$2, $3::jsonb, $4::boolean`. Use `.JsonbOrEmptyObject` when empty input means `{}` and `.NullIfEmpty` when it means SQL null.

For a bound statement returning a required first cell, [admin.db.query_row](../admin/db.blood) preserves the distinction between a missing row and an unreadable cell.

## Transaction ownership and recovery

[Dispatch](../admin/server.blood) passes the verified request through
[admission](../admin/admission.blood) before preparing a command. Admission
checks the matched operation, access, input and resource in that order.
Only an `Admitted` value can enter `prepare`. Dispatch then calls
`plan.run(pool, started, apply, replay, confirm)`. The
[plan](../admin/receipts.blood) supplies both the intent and the replay policy
to [critical.run](../../../extensions/critical/runtime/commands/run.blood).
Critical acquires the lease, reserves the receipt, owns the linear transaction
and finishes or rolls it back. Each attempt enters the application scope before
domain work or replay disclosure. Each callback has its own result type. Only an
applied command can commit. An authenticated replay may return a fresh view,
a stored response or a decision alone.

Every checkout attempt must obtain a [scoped capability](../admin/authority.blood)
before placement or replay refresh. Its command method derives the identity
and version without database access. The [adapter](../admin/engine.blood)
consumes [checkout evidence](../admin/cart/checkout_evidence.blood) once
to record the receipt evidence before returning success. Native SQL records
[order progress](../native/workflow/README.md)
in the same transaction as each local effect. The database adapter can still
access the connection. Keep transaction control inside Critical.

Only retry a confirmed abort within both time budgets. A lost commit response
requires a status check with the original identity and key. Never compensate
an external effect based on a timeout. Follow the [review procedure](../native/payments/reconciliation/README.md)
when the provider outcome remains uncertain. Run
`MARKET_LEDGER=true sh examples/commerce/run.sh verify` to include the
[settlement journal](../native/ledger/README.md) and its rollback checks.
