# Admin and MedusaJS 2.25.6

The comparison uses the pinned Medusa package, its Store and Admin handlers, and the paired tests in [upstream](../upstream/README.md). [Route coverage](COVERAGE.md) measures method and path coverage. A matching route can still accept different input, return different units or have different transaction semantics.

The most consequential finding concerned refunds. PostgreSQL ignores a null operand in LEAST when another operand has a value. The order endpoint could therefore refund the order total without a capture. Both entry points now require matching capture evidence and serialize on the order before subtracting prior refunds. The [HTTP check](../storefront/verify.blood) retries the same rejected key after capture and [database evidence](../storefront/sql/evidence.sql) checks the combined amount.

## Review by Critical capability

The numbers follow the [Critical reference](CRITICAL.md). “Kept” records an intentional boundary. “Partial” identifies remaining work or a narrower contract.

| # | Area | Review outcome |
|---|---|---|
| 1 | Transactions | Read and probe use PostgreSQL read-only transactions. Refresh permits the six admin catalog lookups that materialize tenant defaults. |
| 2 | Tenant boundaries | Store search now enters the same channel scope as product listing. Kept authenticated cart ownership. Guest transfer would require an ownership-proof contract. |
| 3 | Optimistic edits | Update and delete report the same missing line message. A cross-owner update exercises the failure path. |
| 4 | Locks | Removed a redundant cart read lock. The scoped document query checks tenant, subject and ID together. Keep payment decisions local while stock locks are held. |
| 5 | Original response | Both summary and full replays include Idempotent-Replayed and the legacy header. |
| 6 | Reconciliation | Checkout status accepts an empty body and rechecks current channel membership. An empty checkout retry reads the current order. Cached cart creation responses require an explicit replay preference. |
| 7 | Retry | Confirmed retry exhaustion returns 503 with Retry-After. An ambiguous commit never enters that branch. |
| 8 | Deadlines | Borm recalculates statement timeouts for each action and rollback step. Network and commit latency can exceed the budget. |
| 9 | State transitions | Kept customer approval separate from admin return intake. A customer approval does not attest physical receipt. |
| 10 | Invariants | Refunds check both order and session balances under the order lock. Checkout rechecks coupon savings before reserving stock. |
| 11 | Page totals | Filtered and unfiltered product pages report the total before slicing, including beyond the final row. |
| 12 | Atomic batches | Single and batch variant changes serialize on the product and enforce unique option combinations and SKUs. |
| 13 | Decoding | Level creation, corrections and bulk changes preserve fractional quantities. |
| 14 | Bulk writes | Replaced the nested variant price insert loop with one insert per price set. Variant lanes still apply in order. |
| 15 | Relationships | Group edits serialize on the group. Add-only and remove-only requests work. Duplicate, overlapping, unknown and empty changes fail. |
| 16 | Aggregation | Cart item unit price and line total now both use major units. Catalog writes and checkout quotes retain minor units. |
| 17 | Filters | Product search supports up to 20 queries with individual pagination.skip, pagination.take and field selection. Engine-specific facets and ranking remain outside this contract. |
| 18 | Returning values | Empty checkout retries return the current order by identity. The pending-payment cases cover completion, retry, provider confirmation and still-pending authorization. |
| 19 | Import staging | Import previews leave live prices unchanged. Application recounts staged rows under lock. |
| 20 | Composition | Critical passes the original start and capped budget into Borm. The database qualification covers expiry, stale writes and rollback. |
| 21 | Outbox | Workers can renew active leases without shortening them. The eight-attempt cap bounds crash loops. |
| 22 | Consumers | Added owner-only bounded retirement by tenant and consumer. Retiring a claim ends deduplication for that event. |
| 23 | Workflow recovery | Failed executions queue registered local compensations in reverse order. Unknown effects block the entire queue. External effects still require reconciliation. |
| 24 | Compensation | Placement counts settled obligations and rejects skipped reverse positions. |
| 25 | Audit | The live evidence check covers both refund paths and their combined ledger total. |
| 26 | Contracts | Product search preserves the original q response and adds a results envelope for structured queries. Unsupported entities fail explicitly. |
| 27 | Errors | Generic failures include a public message alongside the stable error code. Database diagnostics stay private. |
| 28 | Observability | Task metrics count exhausted leases separately, without tenant or event labels. |
| 29 | Retention | Retries reserve the permanent receipt key and coordinate with archival through a lock on the live command. Inbox retirement remains opt-in. |
| 30 | Qualification | Run the uncached commerce tests, the live database and worker suite with the locked Borm dependencies, then the paired upstream suite serially. |

## Source anchors

In the Medusa 2.25.6 installation, compare store/products/route.js and store/search/route.js under @medusajs/medusa/dist/api with [catalog paging](../admin/products/products.blood) and [structured search](../admin/catalog/discovery.blood). The Medusa search response delegates to the configured engine. Admin uses PostgreSQL and a bounded set of product fields. Compare @medusajs/core-flows/dist/cart/workflows/complete-cart.js with [checkout](../admin/cart/workflow.blood) and [receipt handling](../admin/receipts.blood). The two systems use different retry and recovery protocols.

For existing databases, review the SQL changes as migrations before deployment. The harness creates a disposable cluster from scratch. No production data was migrated or retired.
