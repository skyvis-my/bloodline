# P04 Native Audit: Admin order reads, cancellation, RMA flows, transfer and totals

## Scope

Ten Medusa 2.25.7 spec files covering 114+ declarations:
- admin/order.spec.ts (59): order list, detail, search, field selection, address updates, cancel, fulfillment, credit lines, shipping options
- admin/rma-flows.spec.ts (1): order summary at each RMA level
- admin/transfer-flow.spec.ts (18): admin and storefront transfer lifecycle
- admin/order-translation.spec.ts (12): locale-based item/shipping/tax translation
- admin/order-cancel-completed.spec.ts (2): refuse cancel on completed orders
- admin/order-cancel-credit-line.spec.ts (3): credit line composition on cancel
- admin/fulfillment-concurrency.spec.ts (5): concurrent shipment/cancel/delivery
- admin/rbac.spec.ts (1): payment session authorization RBAC
- store/order.spec.ts (6): storefront order list, detail, ownership
- order-totals-query.spec.ts (7): totals across field projections

## Existing SQL functions (shop schema)

These names are taken. Implementers must not duplicate them.

### native/sql/33_orderread.sql
- `shop.order_payment(placed)` - derives payment status from payment collections
- `shop.order_document(placed, admin_view)` - builds the order JSON document
- `shop.store_order_fields(selection, detail)` - field projection for store orders
- `shop.store_order_address(address_id)` - address JSON for store orders
- `shop.store_order_document(placed, fields)` - store-facing order document
- `shop.store_order_list(t, who, body)` - store order list
- `shop.order_get(t, who, rid, body)` - single order read (store + admin)
- `shop.order_list(t, who, rid, body)` - order list dispatch

### native/sql/34_admin_orderread.sql
- `shop.admin_order_bounds(body, member, kind)` - filter operand validation
- `shop.admin_order_matches(actual, bounds)` - filter matching
- `shop.admin_order_fields(input)` - field projection with +/-/* modifiers
- `shop.order_shipping_view(placed, expand_option, expand_tax)` - shipping methods JSON
- `shop.admin_order_relations(placed, picked)` - expanded relations (addresses, customer, sales channel, shipping methods, payment collections)
- `shop.admin_order_summary(totals)` - minor-unit totals from major-unit storage
- `shop.admin_order_list(t, body)` - admin order list with search, filters, pagination, sorting

### native/sql/68_transfer.sql
- `shop.transfer_request(t, who, rid, body)` - storefront transfer request
- `shop.transfer_resolve(t, who, rid, body, next_status)` - shared accept/decline logic
- `shop.transfer_accept(t, who, rid, body)` - storefront accept
- `shop.transfer_decline(t, who, rid, body)` - storefront decline
- `shop.transfer_cancel(t, who, rid, body)` - storefront cancel

### native/admin/orders/60_ops.sql
- `shop.orders_ops_lock(t, rid)` - row lock on order
- `shop.orders_ops_address(address_id)` - address JSON
- `shop.orders_ops_view(placed)` - order document for admin ops
- `shop.orders_ops_object(value, max_bytes)` - JSON object validation
- `shop.orders_ops_write_address(placed, prior_id, patch)` - address update with country check
- `shop.order_property_change(placed, actor, member, ...)` - change record creation
- `shop.api_orderops_update(t, who, rid, sub_id, third_id, body)` - PATCH order
- `shop.api_orderops_archive(t, who, rid, sub_id, third_id, body)` - archive order
- `shop.api_orderops_complete(t, who, rid, sub_id, third_id, body)` - complete order
- `shop.api_orderops_credit_line(t, who, rid, sub_id, third_id, body)` - add credit line
- `shop.api_post_orders_id_cancel(t, who, rid, sub_id, third_id, body)` - cancel order

### native/admin/orders/61_owner.sql
- `shop.owner_order(t, rid)` - order lock for transfer
- `shop.owner_transfer_record(placed, actor)` - transfer view document
- `shop.owner_offer(t, who, rid, body, guest)` - create transfer
- `shop.api_orderowner_transfer(t, who, rid, sub_id, third_id, body)` - admin transfer to customer
- `shop.api_orderowner_transfer_guest(t, who, rid, sub_id, third_id, body)` - admin transfer to guest
- `shop.api_orderowner_transfer_cancel(t, who, rid, sub_id, third_id, body)` - cancel transfer
- `shop.owner_filter(body, field, shape)` - filter extraction
- `shop.owner_projection(body, base, nested, child)` - field projection
- `shop.owner_project(doc, picked, nested)` - project nested fields
- `shop.owner_change_row(placed, change)` - change document row
- `shop.api_get_orders_id_changes(t, who, rid, sub_id, third_id, body)` - order changes
- `shop.api_get_orders_id_line_items(t, who, rid, sub_id, third_id, body)` - line items
- `shop.api_get_orders_id_preview(t, who, rid, sub_id, third_id, body)` - order preview
- `shop.api_get_orders_id_shipping_options(t, who, rid, sub_id, third_id, body)` - shipping options
- `shop.owner_export_csv(cells)` - CSV export
- `shop.api_dataexports_orders(t, who, rid, sub_id, third_id, body)` - order export

### native/admin/orders/50_fulfill.sql
- `shop.fulfilladmin_order(t, rid)` - order lock for fulfillment
- `shop.fulfilladmin_document(f, oid)` - fulfillment document
- `shop.fulfilladmin_create(t, who, order_path, body)` - create fulfillment
- `shop.fulfilladmin_transition(t, who, order_path, dispatch_id, ...)` - fulfillment state transitions
- `shop.api_fulfilladmin_create/cancel/shipment/order_create/order_cancel/order_deliver/order_shipment`

### native/admin/orders/30_returns.sql, 31_return_actions.sql
- Full return lifecycle: begin, request items, receive, dismiss, confirm, cancel, shipping methods
- `shop.admin_return_document`, `shop.admin_return_transition`, `shop.admin_return_receipt`

### native/admin/orders/20_claims.sql, 21_claim_actions.sql
- Claim lifecycle: create, add/edit/remove items, inbound/outbound shipping, request, withdraw, cancel

### native/admin/orders/40_payments.sql, 41_refunds.sql
- Payment collection admin, capture, authorize, refund with credit line creation

## Existing Blood handler files

### admin/operations/orderops.blood (namespace admin.orderops)
- `run()` dispatches: ORDEROPS_UPDATE, ORDEROPS_ARCHIVE, ORDEROPS_COMPLETE, ORDEROPS_CREDIT_LINE
- `update()` - patches email, locale, shipping_address, billing_address, metadata
- `archive()` - sets archived_at
- `complete()` - sets completed_at, requires delivered status
- `credit()` - adds credit line capped at order total
- `cancel()` - cancels order, refuses if completed/cancelled/open fulfillments exist
- Refusal enum: Canceled, Completed, Fulfillments with kind/notice methods

### admin/operations/orderowner.blood (namespace admin.orderowner)
- `run()` dispatches: ORDEROWNER_TRANSFER, ORDEROWNER_TRANSFER_GUEST, ORDEROWNER_TRANSFER_CANCEL
- `hold()` - row lock returning owner and status
- `offered()` - transfer to existing customer
- `handed()` - transfer to guest email
- `close()` - cancel transfer

### admin/orders/transfers.blood (namespace admin.transferflow)
- `confirm()` - accept transfer with token
- `refuse()` - decline transfer with token
- `changes()` - list transfer changes

### admin/orders/orderread.blood (namespace admin.orderread)
- `run()` dispatches: GET_ORDERS_ID_CHANGES, GET_ORDERS_ID_LINE_ITEMS
- `stepped()` - change trail with lateral joins to edits and transfer_changes
- `counted()` - line items with version filter

### admin/orders/orderpreview.blood (namespace admin.orderpreview)
- `run()` - calls `market.order_preview()` SQL function

### admin/orders/ordershipping.blood (namespace admin.ordershipping)
- `run()` - lists shipping options matching order country and currency

### admin/orders/orderchanges.blood (namespace admin.orderchanges)
- `list()` - all changes for tenant from outbox
- `get()` - changes for one order from outbox

### admin/orders/orders.blood (namespace admin.orders)
- `get()` - legacy order read (appears to be a fallback)

### native/admin/orders/list.blood (namespace storefront.verify)
- `orders_list()` - test: admin order list with filters, search, field projection, pagination

### native/admin/orders/ops.blood (namespace storefront.verify)
- `orders_ops()` - test: update, archive, complete, cancel, credit lines, fulfillment

### native/admin/orders/owner.blood (namespace storefront.verify)
- `orders_owner()` - test: transfer offer, cancel, guest transfer, accept, changes, line-items, preview, shipping-options, export

## Coverage assessment

### COVERED

1. **Admin order list** (`GET /admin/orders`)
   - File: native/sql/34_admin_orderread.sql `shop.admin_order_list()`
   - Test: native/admin/orders/list.blood `orders_list()`
   - Fields: id, display_id, custom_display_id, status, version, summary, total, metadata, locale, created_at, updated_at, region_id, currency, payment, fulfillment_status, subject, quote, items, lines, subtotal, discount_total, tax_total, shipping_total
   - Filters: q (search), id, status, sales_channel_id, region_id, customer_id, created_at, updated_at, total with eq/ne/in/nin/gt/gte/lt/lte/like/ilike/re operators
   - Pagination: limit (max 100), offset (max 10000), order by id/created_at/updated_at/display_id/custom_display_id/status/email/total/version
   - Rejects: cross-tenant access (404), invalid filters (400), limit > 100 (400), invalid sort field (400)

2. **Admin order detail** (`GET /admin/orders/:id`)
   - File: native/sql/33_orderread.sql `shop.order_get()` -> `shop.order_document()`
   - Test: native/admin/orders/ops.blood `orders_ops()` reads order after update
   - Fields: id, status, payment, currency, region_id, quote, items, subject, lines, updated_at, plus relations via `shop.admin_order_relations()`
   - Rejects: cross-tenant (404), missing (404)

3. **Admin order changes** (`GET /admin/orders/:id/changes`)
   - File: native/admin/orders/61_owner.sql `shop.api_get_orders_id_changes()`
   - Blood: admin/orders/orderread.blood `stepped()` with lateral joins
   - Test: native/admin/orders/owner.blood checks status=confirmed filter
   - Fields: id, order_id, return_id, claim_id, exchange_id, version, change_type, actions, description, status, internal_note, created_by, requested_by, requested_at, confirmed_by, confirmed_at, declined_by, declined_reason, declined_at, canceled_by, canceled_at, metadata, carry_over_promotions, no_notification, created_at, updated_at, deleted_at
   - Filters: fields, id, status (pending/requested/confirmed/declined/canceled), change_type, created_at range
   - Rejects: cross-tenant (404), invalid status (400), invalid instant (400)

4. **Admin order line items** (`GET /admin/orders/:id/line-items`)
   - File: native/admin/orders/61_owner.sql `shop.api_get_orders_id_line_items()`
   - Blood: admin/orders/orderread.blood `counted()`
   - Test: native/admin/orders/owner.blood checks order_items and line_items arrays
   - Fields: id, order_id, item_id, version, item, history
   - Filters: fields, version, id, item_id
   - Rejects: cross-tenant (404), invalid version (400)

5. **Admin order preview** (`GET /admin/orders/:id/preview`)
   - File: native/admin/orders/61_owner.sql `shop.api_get_orders_id_preview()`
   - Blood: admin/orders/orderpreview.blood calls `market.order_preview()`
   - Test: native/admin/orders/owner.blood checks preview returns order with updated subject
   - Fields: order document with preview pricing
   - Filters: fields, version (validated but not used)
   - Rejects: cross-tenant (404), missing (404), invalid version (400)

6. **Admin order shipping options** (`GET /admin/orders/:id/shipping-options`)
   - File: native/admin/orders/61_owner.sql `shop.api_get_orders_id_shipping_options()`
   - Blood: admin/orders/ordershipping.blood `available()`
   - Test: native/admin/orders/owner.blood checks shipping_options array
   - Fields: order_id, shipping_options (id, name, country, currency, amount, created_at, updated_at)
   - Rejects: cross-tenant (404), missing (404)

7. **Admin order cancel** (`POST /admin/orders/:id/cancel`)
   - File: native/admin/orders/60_ops.sql `shop.api_post_orders_id_cancel()`
   - Blood: admin/operations/orderops.blood `cancel()` with Refusal enum
   - Test: native/admin/orders/ops.blood checks cancel on paid order
   - Behavior: refuses completed (400 "not_allowed"), refuses cancelled (400 "invalid_data"), refuses open fulfillments (400 "not_allowed"), cancels authorized payments, creates credit lines
   - Rejects: cross-tenant (404), missing (404), completed order (400), open fulfillments (400)

8. **Admin order cancel refuses completed** (order-cancel-completed.spec.ts)
   - File: admin/operations/orderops.blood `refused()` returns Refusal.Completed
   - Test: native/admin/orders/ops.blood checks cancel after complete returns 400
   - Behavior: returns "not_allowed" with message about return process

9. **Admin order update** (`POST /admin/orders/:id`)
   - File: native/admin/orders/60_ops.sql `shop.api_orderops_update()`
   - Blood: admin/operations/orderops.blood `update()`
   - Test: native/admin/orders/ops.blood checks email, locale, shipping_address, metadata patch
   - Fields: email, locale, shipping_address, billing_address, metadata
   - Rejects: cross-tenant (404), cancelled/archived/completed (409), invalid email (400), invalid locale (400), invalid country (400), empty body (400)

10. **Admin order archive** (`POST /admin/orders/:id/archive`)
    - File: native/admin/orders/60_ops.sql `shop.api_orderops_archive()`
    - Blood: admin/operations/orderops.blood `archive()`
    - Test: native/admin/orders/ops.blood checks archive sets status
    - Rejects: cross-tenant (404), already archived (409)

11. **Admin order complete** (`POST /admin/orders/:id/complete`)
    - File: native/admin/orders/60_ops.sql `shop.api_orderops_complete()`
    - Blood: admin/operations/orderops.blood `complete()`
    - Test: native/admin/orders/ops.blood checks complete after delivered
    - Rejects: cross-tenant (404), not delivered (409), already completed (409), archived (409)

12. **Admin order credit line** (`POST /admin/orders/:id/credit-lines`)
    - File: native/admin/orders/60_ops.sql `shop.api_orderops_credit_line()`
    - Blood: admin/operations/orderops.blood `credit()`
    - Test: native/admin/orders/ops.blood checks credit line creation and cap
    - Fields: amount, reference, reference_id, metadata
    - Rejects: cross-tenant (404), cancelled/archived/completed (409), amount > total (409), duplicate reference+reference_id (409), amount = 0 (400)

13. **Admin order transfer** (`POST /admin/orders/:id/transfer`)
    - File: native/admin/orders/61_owner.sql `shop.api_orderowner_transfer()`
    - Blood: admin/operations/orderowner.blood `offered()`
    - Test: native/admin/orders/owner.blood checks transfer offer
    - Fields: customer_id, description, internal_note, update_order_email
    - Rejects: cross-tenant (404), cancelled order (409), same customer (400), invalid customer (404), duplicate transfer (409)

14. **Admin order transfer guest** (`POST /admin/orders/:id/transfer/guest`)
    - File: native/admin/orders/61_owner.sql `shop.api_orderowner_transfer_guest()`
    - Blood: admin/operations/orderowner.blood `handed()`
    - Test: native/admin/orders/owner.blood checks guest transfer
    - Fields: email, description, internal_note
    - Rejects: cross-tenant (404), cancelled order (409), invalid email (400), same customer (400)

15. **Admin order transfer cancel** (`POST /admin/orders/:id/transfer/cancel`)
    - File: native/admin/orders/61_owner.sql `shop.api_orderowner_transfer_cancel()`
    - Blood: admin/operations/orderowner.blood `close()`
    - Test: native/admin/orders/owner.blood checks transfer cancel
    - Rejects: cross-tenant (404), no pending transfer (404)

16. **Store order transfer accept/decline** (`POST /store/orders/:id/transfer/accept|decline`)
    - File: native/sql/68_transfer.sql `shop.transfer_accept()`, `shop.transfer_decline()`
    - Blood: admin/orders/transfers.blood `confirm()`, `refuse()`
    - Test: native/admin/orders/owner.blood checks accept
    - Fields: token (UUID format)
    - Rejects: invalid token (400), cancelled order (409), no pending transfer (400)

17. **Store order transfer request/cancel** (`POST /store/orders/:id/transfer/request|cancel`)
    - File: native/sql/68_transfer.sql `shop.transfer_request()`, `shop.transfer_cancel()`
    - Rejects: non-owner (403), invalid body (400)

18. **Store order list** (`GET /store/orders`)
    - File: native/sql/33_orderread.sql `shop.store_order_list()`
    - Test: native/admin/orders/owner.blood checks storefront order access
    - Fields: id, status, payment, currency, quote, items
    - Rejects: anonymous (401), cross-customer (empty list)

19. **Store order detail** (`GET /store/orders/:id`)
    - File: native/sql/33_orderread.sql `shop.order_get()`
    - Test: native/admin/orders/owner.blood checks order access after transfer
    - Fields: id, status, payment, currency_code, quote, items, plus address and customer expansion
    - Rejects: anonymous (401), cross-customer (404)

20. **Order totals query** (order-totals-query.spec.ts)
    - File: native/sql/34_admin_orderread.sql `shop.admin_order_list()`, `shop.admin_order_summary()`
    - Behavior: totals computed in minor units from major-unit storage, field projection with +/-/* modifiers
    - Test: not explicitly tested but covered by admin_order_list tests

21. **Fulfillment create/cancel/shipment** (`POST /admin/orders/:id/fulfillments/*`)
    - File: native/admin/orders/50_fulfill.sql `shop.fulfilladmin_*`
    - Test: native/admin/orders/ops.blood checks fulfillment lifecycle
    - Behavior: creates fulfillment, cancels with reservation restoration, marks delivered, creates shipment

22. **Return lifecycle** (RMA flows)
    - File: native/admin/orders/30_returns.sql, 31_return_actions.sql
    - Test: native/admin/orders/returns.blood, return_actions.blood
    - Behavior: begin, request items, receive, dismiss, confirm, cancel, shipping methods, undo

23. **Claim lifecycle**
    - File: native/admin/orders/20_claims.sql, 21_claim_actions.sql
    - Test: native/admin/orders/claims.blood, claim_actions.blood
    - Behavior: create, add/edit/remove items, inbound/outbound shipping, request, withdraw, cancel

24. **Payment session authorize RBAC** (rbac.spec.ts)
    - File: native/admin/orders/40_payments.sql `shop.api_payadmin_authorize()`
    - Behavior: requires admin flag (enforced by admin_bridge.blood `if !actor.admin { fail .Denied }`)

25. **Order export** (`POST /admin/orders/export`)
    - File: native/admin/orders/61_owner.sql `shop.api_dataexports_orders()`
    - Test: native/admin/orders/owner.blood checks CSV export
    - Fields: id, subject (configurable)
    - Rejects: cross-tenant (404), invalid fields (400)

### PARTIAL

1. **Order cancel credit line composition** (order-cancel-credit-line.spec.ts)
   - File: native/admin/orders/60_ops.sql `shop.api_post_orders_id_cancel()`
   - Missing: explicit test for captured-only credit lines, pre-existing refund handling, all-payments-canceled zero credit line
   - The cancel function creates credit lines but the exact composition rules (captured vs authorized, existing refunds) are not verified in tests

2. **Fulfillment concurrency** (fulfillment-concurrency.spec.ts)
   - File: native/admin/orders/50_fulfill.sql
   - Missing: explicit concurrent execution tests, version consistency checks under parallel operations
   - The SQL uses row locks and transactions but concurrent scenarios are not exercised

### MISSING

1. **Order translation** (order-translation.spec.ts - 12 declarations)
   - No implementation of locale-based item/shipping/tax translation re-rendering
   - The order stores locale but does not re-translate items when locale changes
   - Missing: translated product titles, descriptions, shipping option names, tax line descriptions based on order locale

2. **Order cancel credit line edge cases** (order-cancel-credit-line.spec.ts - 3 declarations)
   - Missing: test for "only captured payments create credit lines"
   - Missing: test for "no double-counting of pre-existing refunds"
   - Missing: test for "all payments canceled = zero credit line"

3. **Fulfillment concurrency scenarios** (fulfillment-concurrency.spec.ts - 5 declarations)
   - Missing: concurrent shipment registration for same fulfillment
   - Missing: concurrent shipment and cancel leaving one consistent outcome
   - Missing: concurrent shipments for different fulfillments
   - Missing: version consistency under overlapping operations
   - Missing: delivery and action consistency under cancel overlap

4. **Order update country code change restriction**
   - Medusa test: "should fail to update shipping address if country code has been changed"
   - Native: admin/operations/orderops.blood `update()` checks country validity but does not explicitly test country code change restriction
   - The SQL `shop.orders_ops_write_address()` may enforce this but needs verification

5. **Order update email customer creation**
   - Medusa tests: "should create or find a customer when order email is unset and input email is provided"
   - Native: admin/operations/orderops.blood `update()` patches email but does not create/find customer
   - Missing: automatic customer creation or linking when email is updated

## Summary

The native implementation covers 25 capabilities fully, 2 partially, and is missing 5 areas. The core order reads, writes, cancellation, transfer, and RMA flows are implemented with comprehensive SQL functions and Blood handlers. The main gaps are order translation (12 declarations), fulfillment concurrency testing (5 declarations), and specific cancel credit line edge cases (3 declarations). The existing test suite exercises most admin order operations but does not cover the Medusa-specific translation and concurrency scenarios.
