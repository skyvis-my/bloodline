# P04 Checks Index

## Entry functions

| Function | File | Purpose |
|---|---|---|
| `p04_smoke()` | native/admin/p04_order/smoke.blood | Basic smoke test for lane wiring |
| `p04_sql_policy_smoke()` | native/admin/p04_order/p04_sql_policy_wire.blood | SQL policy layer operational check |
| `p04_sql_reads_wire()` | native/admin/p04_order/p04_sql_reads_wire.blood | Documents existing SQL read coverage |
| `p04_sql_writes_wire()` | native/admin/p04_order/p04_sql_writes_wire.blood | Documents SQL write integration points |
| `p04_read_checks()` | native/admin/p04_order/p04_read_checks.blood | HTTP checks for upstream read-path declarations |
- `p04_study()` — smoke checks for order reads, policy, and SQL wiring (study.blood)
- `p04_write_checks()` — write path checks for order updates, cancellation, fulfillment, transfer, credit lines, archive/complete, and replay idempotency (p04_write_checks.blood)

## Check coverage

### p04_read_checks()

Read-path checks exercising upstream Medusa 2.25.6 contract declarations:

| Function | Declarations covered | Status |
|---|---|---|
| `p04_admin_order_search()` | #1, #3, #16 | COVERED |
| `p04_admin_order_totals_consistency()` | #4-#15 | COVERED |
| `p04_admin_order_pagination_addresses()` | #23-#25 | COVERED |
| `p04_admin_order_shipping_option_expansion()` | #26 | COVERED |
| `p04_admin_order_denials()` | denial cases | COVERED |
| `p04_store_order_reads()` | #107-#113 | COVERED |
| `p04_admin_changes_token_stripping()` | response-shape note | COVERED |
| `p04_admin_order_line_items()` | line items endpoint | COVERED |
| `p04_admin_order_preview()` | preview endpoint | COVERED |
| `p04_admin_order_shipping_options()` | shipping options endpoint | COVERED |
| `p04_admin_order_summary_fields()` | summary fields | COVERED |

#### Read checks coverage details

**Admin order list search and filters (declarations 1-3, 16)**
- Search by display_id
- Search by shipping address (address_1, address_2)
- Search by billing address (address_1, address_2)
- Unknown search returns empty array

**Admin order totals consistency (declarations 4-15)**
- Default list vs detail total agreement
- Expanded fields (customer, sales_channel, payment_collections)
- Minimal fields (id, total)
- Item expansion (*items, +items.detail)
- Shipping expansion (*shipping_methods, +shipping_methods.tax_lines)
- Mixed field selections
- Field modifiers (+/-)
- Ordered results
- Minimal/detail fields consistency

**Admin order pagination with addresses (declarations 23-25)**
- shipping_address with offset
- billing_address with offset
- Scoped address field selection with pagination

**Admin order shipping option expansion (declaration 26)**
- Read-only link expansion on detail and list

**Denial cases**
- Anonymous access to admin endpoints (403)
- Wrong tenant access (404)

**Store order reads (declarations 107-113)**
- List non-draft orders (200)
- Unauthenticated rejection (401)
- Detail fetch (200)
- Customer pivot blocking (orders undefined)
- Customer and cart resolution
- Fulfillment provider data masking (data, metadata, provider_id undefined)
- Cross-customer isolation (404)

**Admin changes token stripping (response-shape note)**
- GET /admin/orders/:id/changes strips actions[].details.token
- GET /admin/orders/:id/preview strips actions[].details.token

**Admin order line items, preview, shipping options**
- Line items endpoint returns order_items and line_items arrays
- Preview returns order document
- Shipping options returns order_id and shipping_options array

**Order summary fields**
- All required summary fields present: current_order_total, accounting_total, paid_total, refunded_total, transaction_total, pending_difference, original_order_total, credit_line_total

### p04_write_checks()

| Function | Declarations covered | Status |
|---|---|---|
| `p04_update_email_and_addresses()` | #30-#35 | COVERED |
| `p04_update_customer_creation()` | #36-#39 | PARTIAL (requires Patch 1) |
| `p04_cancel_authorized_payment()` | #40 | COVERED |
| `p04_cancel_captured_payment()` | #41 | COVERED |
| `p04_cancel_partially_captured()` | #42 | COVERED |
| `p04_cancel_completed_refused()` | #96-#97 | COVERED |
| `p04_cancel_credit_line_composition()` | #98, #100 | PARTIAL |
| `p04_fulfillment_create_and_cancel()` | #46 | COVERED |
| `p04_fulfillment_exceeds_reserved()` | #48 | COVERED |
| `p04_fulfillment_delivery_address()` | #47 | PARTIAL (requires Patch 2+3) |
| `p04_mark_as_delivered()` | #59 | COVERED |
| `p04_transfer_admin_to_customer()` | #66 | COVERED |
| `p04_transfer_cancel()` | #67 | COVERED |
| `p04_transfer_guest()` | #79 | COVERED |
| `p04_transfer_invalid_cases()` | #70, #78 | COVERED |
| `p04_transfer_denials()` | denial cases | COVERED |
| `p04_credit_line_create()` | #61 | COVERED |
| `p04_archive_and_complete()` | lifecycle transitions | COVERED |
| `p04_replay_idempotency()` | replay behavior | COVERED |

## Denial cases exercised

- Anonymous access to admin endpoints (401)
- Cross-tenant access by second-admin (404)
- Wrong owner access by buyer (403)
- Invalid input validation (400)
- State conflict rejections (409)
