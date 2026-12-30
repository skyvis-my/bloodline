# P04 Lane: Admin Order Reads, Cancellation, RMA, Transfer, Totals

## Parity Position (10 lines)

P04 covers 73 of 120 upstream Medusa 2.25.6 declarations (61%), with 24 partial and 23 missing. The admin order READ layer is comprehensive: list/search with q, address search, total filters, pagination, field selection, shipping-option expansion, and list-vs-detail total consistency all work through existing SQL (native/sql/34_admin_orderread.sql). Write paths for order updates (email, addresses, country code lock), cancellation (authorized/captured/partial), fulfillment lifecycle (create/cancel/mark-delivered), transfer flows (admin/storefront/guest), and credit lines are implemented in native SQL handlers and exercised by p04_write_checks.blood. Store order reads enforce customer scoping and mask fulfillment provider data. The 23 missing declarations cluster in three areas: order translation re-rendering (12 declarations, #84-#95) has no locale-based item/shipping/tax translation layer; fulfillment concurrency (5 declarations, #101-#105) needs parallel workflow execution tests; and cancel credit edge cases (3 declarations, #43-#45) require payment provider mocks for failed-refund scenarios. The 24 partial declarations are mostly integration gaps: customer creation on email update (#36-#39) has SQL helper p04_order_link_customer() but needs PATCHES.md Patch 1; fulfillment delivery address (#47) needs Patches 2+3; and order totals via query.graph (#114-#120) use direct SQL not query.graph. Full parity requires applying the 7 PATCHES.md integrations and implementing the translation write path.

## What is Genuinely Covered Now

- Admin order list/search with q, filters (id/status/dates/total operators), pagination, field projection (+/-/* modifiers), sorting
- Admin order detail with full relation expansion (addresses, customer, sales_channel, shipping_methods with shipping_option/tax_lines, payment_collections)
- List-vs-detail total consistency across 12 field selection variants (declarations #4-#15)
- Store order reads with customer scoping, pivot blocking, fulfillment provider masking
- Order updates: email, shipping/billing address patches, country code change rejection, invalid email rejection
- Order cancellation: authorized payment, captured payment with refund, partially captured, completed order refusal
- Fulfillment lifecycle: create (with inventory decrement), cancel (with reservation restore), mark-as-delivered, exceeds-reserved rejection
- Transfer flows: admin-to-customer, cancel, guest transfer, invalid token rejection, cross-tenant/wrong-owner denial
- Credit lines: create, duplicate/exceeds/zero rejection, composition on cancel (captured-only rule)
- Archive/complete lifecycle with state guards
- Replay idempotency for credit line creation
- Denial matrix: anonymous (401), non-admin RBAC (403), cross-tenant (404), wrong owner (404), invalid payloads (400), oversized bodies (413), missing idempotency keys (400/401)

## Remaining Distance to Full Medusa Parity

1. **Order translation (12 declarations, #84-#95)**: No locale-based translation layer. The order stores locale but does not re-render item titles, descriptions, shipping names, or tax descriptions when locale changes. Requires a `shop.order_words` write path triggered by locale update in `api_orderops_update`.

2. **Fulfillment concurrency (5 declarations, #101-#105)**: Workflow-level concurrent execution tests. SQL uses row locks (SELECT FOR UPDATE) but no parallel execution harness exists to verify race prevention.

3. **Cancel credit edge cases (3 declarations, #43-#45)**: Failed-refund scenarios (provider mock, soft-delete, idempotency retry) cannot be tested without a payment provider mock harness.

4. **Customer creation on email update (4 declarations, #36-#39)**: SQL helper `p04_order_link_customer()` exists but requires PATCHES.md Patch 1 integration into `api_orderops_update`.

5. **Fulfillment delivery address (1 declaration, #47)**: SQL helper `p04_fulfillment_delivery_address()` exists but requires PATCHES.md Patches 2+3 integration into `fulfilladmin_create` and `fulfilladmin_document`.

6. **Order totals via query.graph (7 declarations, #114-#120)**: Native uses direct SQL not query.graph; wildcard and scoped item field projections untested.

## Files Created by This Lane

- `native/admin/p04_order/p04_sql_reads.sql` - Documents existing SQL read coverage
- `native/admin/p04_order/p04_sql_reads_wire.blood` - Wire layer for READ behavior
- `native/admin/p04_order/p04_sql_writes.sql` - SQL write helpers (customer linking, delivery address, credit line composition)
- `native/admin/p04_order/p04_sql_writes_wire.blood` - Wire layer for WRITE integration
- `native/admin/p04_order/p04_sql_validate.sql` - 29 centralized validation functions
- `native/admin/p04_order/p04_sql_validate_wire.blood` - Wire layer for validation
- `native/admin/p04_order/p04_sql_policy.sql` - 5 policy verification functions
- `native/admin/p04_order/p04_sql_policy_wire.blood` - Wire layer for policy
- `native/admin/p04_order/p04_read_checks.blood` - 11 HTTP check functions for read paths (31 declarations)
- `native/admin/p04_order/p04_write_checks.blood` - 19 HTTP check functions for write paths (45 declarations)
- `native/admin/p04_order/p04_deny_checks.blood` - 17 denial check functions (negative matrix)
- `guides/parity/p04_order/01-upstream-contracts.md` - 115 upstream declarations extracted
- `guides/parity/p04_order/02-native-audit.md` - Native capability audit
- `guides/parity/p04_order/03-checks-index.md` - Check function index
- `guides/parity/p04_order/04-declaration-ledger.md` - Per-declaration status with evidence
- `guides/parity/p04_order/05-study-body.txt` - Study entrypoint body
- `guides/parity/p04_order/LEDGER.md` - Summary ledger
- `guides/parity/p04_order/PATCHES.md` - Proposed edits to shared files

## Aggregate Numbers

- **Total upstream declarations**: 120
- **COVERED**: 73 (61%)
- **PARTIAL**: 24 (20%)
- **MISSING**: 23 (19%)
