# Admin transactions and database operations

## Request handling

[Admin’s route table](../admin/operations.blood) pairs each Bloodline service route with a stable operation ID. Bloodline registers the routes, limits bodies to 2,048 bytes by default, checks credentials and mixed cookie use, and protects responses. The [backend](../admin/server.blood) maps the matched slot to its operation, resolves the storefront identity, and enforces [operation policy](../admin/operations.blood) before acquiring a database connection. Uploads use a one-time database grant. Anonymous customer registration retains its 401 response.

Admin uses Blood’s HTTP request and response types, query parsing and shared loopback listener directly. Two workers each run a Bloodline mount with a 64-connection limit and a 50 ms stop check. They share a two-connection PostgreSQL pool with a 250 ms acquisition timeout.

## Primitive utilization

| Direct references in Admin source files | Revision 469ce8b | Before migration | Current |
|---|---:|---:|---:|
| Critical namespace | 11/124 (8.9%) | 41/164 (25.0%) | 138/169 (81.7%) |
| Borm select or mutation builders | 6/124 (4.8%) | 26/164 (15.9%) | 107/169 (63.3%) |
| Borm PostgreSQL adapter | 0/124 (0.0%) | 24/164 (14.6%) | 126/169 (74.6%) |
| Any Borm namespace | 6/124 (4.8%) | 30/164 (18.3%) | 132/169 (78.1%) |
| Critical or Borm | 11/124 (8.9%) | 49/164 (29.9%) | 142/169 (84.0%) |
| Bound reads and writes (read, insert, update, versioned, status_change or transition) | 6/124 (4.8%) | 21/164 (12.8%) | 85/169 (50.3%) |
| Direct db.query or db.exec calls | 93/124 (75.0%) | 134/164 (81.7%) | 130/169 (76.9%) |

[Shared lookups](../admin/db.blood) use Critical tenant filters for reads and Critical row locks for updates. [Cart changes](../admin/orders/edit.blood) bind line writes with Borm and invalidate the quote under the cart lock. [Order history](../admin/activity/history.blood) filters rows by both tenant and buyer before aggregating the response.

The PostgreSQL driver executes both generated and hand-written statements. Calls to `db.query` or `db.exec` with a string literal as the first argument fell from 563 to 469, then to 391 in the first [statement audit](SQL_AUDIT.md) and to 163 after [PostgreSQL composition](SQL_EXTENSIONS.md). This count includes SQL that embeds a Borm subquery. Admin keeps PostgreSQL expressions for ordered JSON aggregates, recursive queries, conditional upserts and writes that return a computed document in one statement.

The scan counts each file in admin/ once per row if it contains a function and a matching reference before the first test, excluding line comments. Groups overlap. These figures measure source adoption. They cannot tell how many requests or SQL statements use each primitive. All route policies share the request boundary, including routes that call the PostgreSQL driver directly.

[Critical’s PostgreSQL adapter](../../../extensions/critical/runtime/postgres.blood) supplies `tenant_filter` to the product, translation settings and taxonomy readers. It rejects blank tenant scopes and binds the tenant before the additional Borm predicates. The product detail join uses this binding order. The same adapter supplies `page_number` for bounded decimal parameters in taxonomy, promotions, fulfillment and tax provider lists.

[Critical operations and qualification](CRITICAL.md) maps the reusable APIs to Admin examples and live checks. The [tax provider listing](../admin/configuration/featureinfo.blood) uses `critical.page` to preserve the filtered count on an empty page. Product imports use `bf_pg_tx.stage_rows` to check the header and all accepted rows together. Multi-step imports must count the rows returned by the update itself because a second read in the same SQL statement sees the previous snapshot. See the [staging query](../admin/products/productimport.blood).

[Route policies](../admin/operations.blood) classify all 512 registered routes before the database lease is acquired. Missing policies fail closed. They govern staff access, body and query acceptance, read and write modes, probes and key requirements. Admin starts a five-second monotonic budget before authentication and pool acquisition. The pool waits up to 250 ms for a lease. Critical caps the lock wait at two seconds and the statement timeout at the remaining budget. PostgreSQL 17 and newer also enforce a transaction timeout. Critical checks the budget again before commit and rolls back if it has expired. These checks do not interrupt CPU work, the initial upload grant lookup or network I/O in progress. A lost commit response still requires reconciliation.

[Catalog reads](../admin/products/products.blood), [stock updates](../admin/products/itemwrite.blood), [audit](../admin/activity/audit.blood), [outbox](../admin/activity/events.blood) and unkeyed journal inserts use Borm’s PostgreSQL adapter. It binds parameters on the same leased PostgreSQL connection used for receipt reservation. The same driver executes shared lock queries, aggregates and workflow-specific SQL. A failed handler rolls back before the pool receives its lease.

## Transaction and scope

The [workflow](../admin/cart/workflow.blood) reserves a tenant-and-subject-scoped receipt, locks the cart and locks products in ID order. The order, receipt, inventory, cart version, audit and outbox commit together. Cancellation restores inventory once. The event feed exposes committed rows without delivering them. The runner stages the [shared Critical package](../../../extensions/critical/runtime/) in the temporary workspace. Admin uses its [PostgreSQL adapter](../../../extensions/critical/runtime/postgres.blood) inside the application transaction. The project-specific Borm coordinator, quota lanes, compatibility checks and delivery worker are separate from this build.

Critical journals committed writes, including uploads. Checkout, credit grants, refunds, payment capture, claim or exchange edits and transitions, admin return drafts and receiving, and draft order edits and conversion require an `Idempotency-Key`. Other mutations accept one for durable replay. Keys contain 1–128 ASCII letters, digits, dots, underscores or hyphens. Search and shipping calculation consume no key.

For non-checkout writes the tenant, subject, HTTP method and key identify the receipt. The path and JSON content must match. New receipts ignore whitespace and object field order, preserve array order and reject duplicate fields. Existing receipts keep bytewise matching. By default a duplicate returns `{"decision":"replayed"}` without repeating the mutation or returning the original response. Unkeyed writes have no replay protection.

For keyed `POST /store/carts`, send `Prefer: return=representation` on both attempts to retain the original empty cart for 24 hours. A matching retry includes `Idempotent-Replayed: true`, the legacy `Idempotent-Replay: true` and the original generated cart ID. The response is a snapshot. Read the cart to get its current contents. Missing or expired snapshots fall back to the replay decision.

Native payment capture and refund support the same 24-hour opt-in. Send the same key and `Prefer: return=representation` on both requests. An original 202 remains 202 after settlement. Read the payment for its current status. Without the preference, the retry returns the decision alone.

The database owner can run `SELECT critical.purge_responses(200)` to delete expired bodies, `SELECT * FROM critical.receipt_retention_archive(30,100)` to archive up to 100 checkout receipts older than 30 days, and `SELECT * FROM critical.receipt_retention_storage(0)` for estimated counts and storage. The permanent key ledger keeps archived keys reserved. Receipt lookups include both live and archived records.

Admin retries SQLSTATE `40001` and `40P01` only after a confirmed rollback. The retry window is two seconds with at most four attempts and randomized backoff. The command deadline still applies. Keep external effects outside handlers since a rolled-back mutation can run again. Uncertain commits return `outcome_unknown` and require reconciliation.

After losing a non-checkout response, send `GET /store/commands/status` with the same authorization and key, plus `Command-Method: POST` or `DELETE` and the original `Command-Path`, for example `/admin/products/mint/stock`. A 200 confirmed response proves a commit for that path and key. GET does not compare a body. To verify the original JSON object too, POST it to the same status path with the same headers. This read-only probe rejects empty or invalid objects and duplicate fields, and returns 409 for a different intent. It never reserves a key or runs the original handler. A different path returns 409. A missing receipt returns 503 outcome_unknown because the write may still be running. Keep the key and check again. Admin paths require admin access. Checkout uses its own versioned status endpoint.

Claims and exchanges start at version 1 in draft. Use `POST /admin/claims/{id}/request` to submit, `DELETE /admin/claims/{id}/request` to withdraw a draft, and `POST /admin/claims/{id}/cancel` to cancel a submitted request. The same suffixes work under `/admin/exchanges/{id}`. Send an empty body, a new key per action and a quoted `If-Match` version. Reuse that version for status probes and retries. A stale version returns 412 and an invalid transition returns 409. These actions update the request record and do not settle a refund or dispatch a replacement.

Apply migrations [50](../admin/migrations/50-59/50_command_evidence.sql) through [54](../admin/migrations/50-59/54_after_sales.sql) in order when upgrading from migration 49. Grant the runtime role access to the new tables and read access to the audit trail as shown in [runtime_grants.sql](../storefront/sql/runtime_grants.sql). Each new keyed command inserts one linked journal row in the same transaction. Historical journal rows remain unlinked. Clients upgrading from the previous version should add keys to financial writes and handle 503 for absent checkout receipts.

## Inbox retention

Only the database owner should run `critical.retire_inbox(tenant, consumer, cutoff, batch_size)`. Choose a cutoff older than every possible producer retry and replay for that consumer. Each call removes at most 1,000 claims and skips locked rows. Retiring a claim permits a future delivery of that event to apply again. Leave claims in place when the producer has no bounded replay horizon.

## Upgrading existing Admin databases

The verification harness builds an empty database. For a populated database, review the [refund session migration](../admin/migrations/99/99_refund_sessions.sql) and [receipt retention migration](../admin/migrations/99/99_retention.sql) against the installed schema first. Keep historical refunds without proven session attribution at order level. They still reduce the remaining order balance. Pause command writers during the receipt backfill and keep the permanent keys after archiving.

The database owner registers reversible steps in [workflow_step_effects](../admin/migrations/99/99_z_compensate.sql). A transition to failed queues known local effects in reverse order. After importing an already failed execution and its steps, call `market.queue_compensations(tenant, execution_id)` and inspect the result. Reconcile external effects with their provider before taking corrective action.
