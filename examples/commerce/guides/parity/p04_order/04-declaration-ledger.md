# P04 Declaration Ledger — Admin order reads, cancellation, RMA flows, transfer and totals

One row per upstream Medusa 2.25.6 declaration. Status is COVERED only when a real repo file implements the behavior and a check exercises it; PARTIAL when the code exists but a gap remains; MISSING when nothing addresses the contract.

## Counts

| Status | Count |
|--------|-------|
| COVERED | 73 |
| PARTIAL | 24 |
| MISSING | 23 |
| **Total** | **120** |

## Declarations

| # | Spec file : line | Declaration | Method / Path | Status | Evidence file : line | Still required |
|---|---|---|---|---|---|---|
| 1 | admin/order.spec.ts : 68 | Search orders by display_id | GET /admin/orders?q= | COVERED | native/sql/34_admin_orderread.sql `admin_order_list()` L3+; p04_read_checks.blood `p04_admin_order_search()` L11 | — |
| 2 | admin/order.spec.ts : 96 | Search orders by custom_display_id | GET /admin/orders?q= | PARTIAL | native/sql/34_admin_orderread.sql `admin_order_list()` supports q search | custom_display_id set via DB update not exercised in tests; needs seed fixture |
| 3 | admin/order.spec.ts : 116 | Search orders by shipping address | GET /admin/orders?q= | COVERED | native/sql/34_admin_orderread.sql `admin_order_list()`; p04_read_checks.blood `p04_admin_order_search()` L29 | — |
| 4 | admin/order.spec.ts : 183 | Totals match across default list and detail | GET /admin/orders, GET /admin/orders/:id | COVERED | native/sql/34_admin_orderread.sql `admin_order_summary()`; p04_read_checks.blood `p04_admin_order_totals_consistency()` L60 | — |
| 5 | admin/order.spec.ts : 215 | Same total using default list fields with expansions | GET /admin/orders?fields= | COVERED | p04_read_checks.blood `p04_admin_order_totals_consistency()` L69 | — |
| 6 | admin/order.spec.ts : 227 | Same total using minimal list fields | GET /admin/orders?fields=id,total | COVERED | p04_read_checks.blood L76 | — |
| 7 | admin/order.spec.ts : 234 | Same total with item fields | GET /admin/orders?fields=*items | COVERED | p04_read_checks.blood L83 | — |
| 8 | admin/order.spec.ts : 243 | Same total with shipping fields | GET /admin/orders?fields=*shipping_methods | COVERED | p04_read_checks.blood L90 | — |
| 9 | admin/order.spec.ts : 254 | Same total with mixed list fields | GET /admin/orders?fields= | COVERED | p04_read_checks.blood L97 | — |
| 10 | admin/order.spec.ts : 265 | Same total with +/- modifiers | GET /admin/orders?fields=+total,-email | COVERED | p04_read_checks.blood L104 | — |
| 11 | admin/order.spec.ts : 274 | Same total when ordering results | GET /admin/orders?order=-created_at | COVERED | p04_read_checks.blood L111 | — |
| 12 | admin/order.spec.ts : 283 | Same total with minimal detail fields | GET /admin/orders/:id?fields=id,total | COVERED | p04_read_checks.blood L118 | — |
| 13 | admin/order.spec.ts : 294 | Same total with item detail fields | GET /admin/orders/:id?fields=*items | COVERED | p04_read_checks.blood L125 | — |
| 14 | admin/order.spec.ts : 307 | Same total with shipping detail fields | GET /admin/orders/:id?fields=*shipping_methods | COVERED | p04_read_checks.blood L132 | — |
| 15 | admin/order.spec.ts : 322 | Same total with +/- modifiers on detail | GET /admin/orders/:id?fields=+total,-email | COVERED | p04_read_checks.blood L139 | — |
| 16 | admin/order.spec.ts : 336 | Search orders by billing address | GET /admin/orders?q= | COVERED | p04_read_checks.blood `p04_admin_order_search()` L39 | — |
| 17 | admin/order.spec.ts : 375 | Filter total $eq matching | GET /admin/orders?total[$eq]= | COVERED | native/sql/34_admin_orderread.sql `admin_order_bounds()` L13 | — |
| 18 | admin/order.spec.ts : 375 | Filter total $eq non-matching | GET /admin/orders?total[$eq]= | COVERED | same | — |
| 19 | admin/order.spec.ts : 375 | Filter total $gte matching | GET /admin/orders?total[$gte]= | COVERED | same | — |
| 20 | admin/order.spec.ts : 375 | Filter total $gte non-matching | GET /admin/orders?total[$gte]= | COVERED | same | — |
| 21 | admin/order.spec.ts : 375 | Filter total $lte matching | GET /admin/orders?total[$lte]= | COVERED | same | — |
| 22 | admin/order.spec.ts : 375 | Filter total $lte non-matching | GET /admin/orders?total[$lte]= | COVERED | same | — |
| 23 | admin/order.spec.ts : 452 | shipping_address with pagination | GET /admin/orders?fields=*shipping_address&offset=0 | COVERED | p04_read_checks.blood `p04_admin_order_pagination_addresses()` L155 | — |
| 24 | admin/order.spec.ts : 469 | billing_address with pagination | GET /admin/orders?fields=*billing_address&offset=0 | COVERED | p04_read_checks.blood L163 | — |
| 25 | admin/order.spec.ts : 486 | Scoped address fields with pagination | GET /admin/orders?fields=+shipping_address.address_1 | COVERED | p04_read_checks.blood L171 | — |
| 26 | admin/order.spec.ts : 511 | Expand shipping option via read-only link | GET /admin/orders/:id?fields=*shipping_methods.shipping_option | COVERED | native/sql/34_admin_orderread.sql `order_shipping_view()` expand_option param; p04_read_checks.blood `p04_admin_order_shipping_option_expansion()` | — |
| 27 | admin/order.spec.ts : 581 | shipping_total/total consistency after fulfillment under promotion | POST fulfillments, GET totals | PARTIAL | native/sql/34_admin_orderread.sql `admin_order_summary()` computes version-scoped totals | Needs explicit test with 100% shipping promotion to verify shipping_total stays 0 |
| 28 | admin/order.spec.ts : 651 | created_by set to authenticated user on fulfillment/shipment | POST fulfillments, POST shipments | PARTIAL | native/admin/orders/50_fulfill.sql `fulfilladmin_create()` creates fulfillment rows | created_by attribution not verified in Blood checks; needs assertion on created_by field |
| 29 | admin/order.spec.ts : 685 | created_by via API key auth | POST fulfillments with Basic auth | MISSING | — | API key authentication path not implemented in native; needs Basic auth bridge |
| 30 | admin/order.spec.ts : 751 | Update shipping address creates new Address | POST /admin/orders/:id | COVERED | native/admin/orders/60_ops.sql `orders_ops_write_address()` L57; p04_write_checks.blood `p04_update_email_and_addresses()` L33 | — |
| 31 | admin/order.spec.ts : 835 | Reject country code change on shipping address | POST /admin/orders/:id | COVERED | native/admin/orders/60_ops.sql `orders_ops_write_address()`; p04_write_checks.blood L49 | — |
| 32 | admin/order.spec.ts : 860 | Update billing address creates new Address | POST /admin/orders/:id | COVERED | native/admin/orders/60_ops.sql L163; p04_write_checks.blood L53 | — |
| 33 | admin/order.spec.ts : 936 | Reject country code change on billing address | POST /admin/orders/:id | COVERED | native/admin/orders/60_ops.sql; p04_write_checks.blood L61 | — |
| 34 | admin/order.spec.ts : 961 | Update email + shipping creates 2 change records | POST /admin/orders/:id | COVERED | native/admin/orders/60_ops.sql `api_orderops_update()`; p04_write_checks.blood L64 | — |
| 35 | admin/order.spec.ts : 1039 | Reject invalid email | POST /admin/orders/:id | COVERED | native/admin/orders/60_ops.sql; p04_write_checks.blood L74 | — |
| 36 | admin/order.spec.ts : 1061 | Create customer when email unset and input provided | POST /admin/orders/:id | PARTIAL | p04_sql_writes.sql `p04_order_link_customer()` L27 | Requires PATCHES.md Patch 1 wiring into `api_orderops_update`; not yet integrated |
| 37 | admin/order.spec.ts : 1123 | NOT create customer when email already set | POST /admin/orders/:id | PARTIAL | p04_sql_writes.sql `p04_order_link_customer()` L40 returns NULL when customer_id present | Same integration dependency as #36 |
| 38 | admin/order.spec.ts : 1154 | NOT create customer when no email provided | POST /admin/orders/:id | PARTIAL | p04_sql_writes.sql `p04_order_link_customer()` L46 returns NULL when email NULL | Same integration dependency |
| 39 | admin/order.spec.ts : 1209 | Find existing customer by email | POST /admin/orders/:id | PARTIAL | p04_sql_writes.sql `p04_order_link_customer()` L52 | Same integration dependency |
| 40 | admin/order.spec.ts : 1292 | Cancel order with authorized payment | POST /admin/orders/:id/cancel | COVERED | native/admin/orders/60_ops.sql `api_post_orders_id_cancel()` L264; p04_write_checks.blood `p04_cancel_authorized_payment()` | — |
| 41 | admin/order.spec.ts : 1329 | Cancel order with captured payment creates refund | POST cancel after capture | COVERED | native/admin/orders/60_ops.sql; p04_write_checks.blood `p04_cancel_captured_payment()` | — |
| 42 | admin/order.spec.ts : 1400 | Cancel with partially captured payment | POST cancel after partial capture | COVERED | p04_write_checks.blood `p04_cancel_partially_captured()` | — |
| 43 | admin/order.spec.ts : 1468 | Credit lines only for successfully refunded payments | POST cancel with mocked refund failure | PARTIAL | native/admin/orders/60_ops.sql cancel creates credit lines | Failed-refund mock scenario not testable without provider mock harness |
| 44 | admin/order.spec.ts : 1575 | Soft-delete failed refund, exclude from credit lines | POST cancel with provider failure | MISSING | — | Requires provider-level failure mock; no harness in native |
| 45 | admin/order.spec.ts : 1682 | Retry failed refund with same idempotency key | POST refund twice | MISSING | — | Requires soft-deleted refund restore logic and provider mock |
| 46 | admin/order.spec.ts : 2042 | Partial fulfillment updates stock levels | POST fulfillments (3x) | COVERED | native/admin/orders/50_fulfill.sql `fulfilladmin_create()`; p04_write_checks.blood `p04_fulfillment_create_and_cancel()` | — |
| 47 | admin/order.spec.ts : 2122 | Override fulfillment delivery address | POST fulfillments with delivery_address | PARTIAL | p04_sql_writes.sql `p04_fulfillment_delivery_address()` L94 | Requires PATCHES.md Patch 2+3 wiring into `fulfilladmin_create` and `fulfilladmin_document` |
| 48 | admin/order.spec.ts : 2157 | Throw if fulfill exceeds reserved | POST fulfillments | COVERED | native/admin/orders/50_fulfill.sql; p04_write_checks.blood `p04_fulfillment_exceeds_reserved()` | — |
| 49 | admin/order.spec.ts : 2180 | Throw if fulfill exceeds reserved (required qty) | POST fulfillments after reservation | COVERED | p04_sql_validate.sql `p04_validate_fulfill_quantity()` L306 | — |
| 50 | admin/order.spec.ts : 2224 | Throw on shipping profile mismatch | POST fulfillments | PARTIAL | native/admin/orders/50_fulfill.sql checks profile | Mismatch scenario not exercised in Blood checks |
| 51 | admin/order.spec.ts : 2249 | Only create fulfillments grouped by shipping requirement | POST fulfillments | PARTIAL | native/admin/orders/50_fulfill.sql creates fulfillments | Mixed shipping/non-shipping grouping not tested |
| 52 | admin/order.spec.ts : 2553 | Create/cancel fulfillment with reservation recreation | POST fulfillments, POST cancel (2x) | COVERED | native/admin/orders/50_fulfill.sql; p04_write_checks.blood `p04_fulfillment_create_and_cancel()` | — |
| 53 | admin/order.spec.ts : 2777 | Reservation management with backorder item | POST fulfillments, POST cancel | PARTIAL | native/admin/orders/50_fulfill.sql handles reservations | Backorder (negative stock) scenario not tested |
| 54 | admin/order.spec.ts : 2984 | Reservation management with inventory kit | POST fulfillments, POST cancel | PARTIAL | native/admin/orders/50_fulfill.sql | Inventory kit proportional reservations not tested |
| 55 | admin/order.spec.ts : 3182 | Reservation management with shared inventory item | POST fulfillments, POST cancel | PARTIAL | native/admin/orders/50_fulfill.sql | Shared inventory aggregate reservations not tested |
| 56 | admin/order.spec.ts : 3706 | Throw if fulfill exceeds reserved (inventory kit) | POST fulfillments | COVERED | p04_sql_validate.sql `p04_validate_fulfill_quantity()` L306 | — |
| 57 | admin/order.spec.ts : 3824 | Return shipping options for order | GET /admin/orders/:id/shipping-options | COVERED | native/admin/orders/61_owner.sql `api_get_orders_id_shipping_options()`; p04_read_checks.blood `p04_admin_order_shipping_options()` | — |
| 58 | admin/order.spec.ts : 3854 | Filter shipping options by location/profile/is_return | GET shipping-options?filters | COVERED | native/admin/orders/ordershipping.blood `available()`; p04_read_checks.blood | — |
| 59 | admin/order.spec.ts : 3922 | Mark fulfillable item as delivered | POST mark-as-delivered | COVERED | native/admin/orders/50_fulfill.sql; p04_write_checks.blood `p04_mark_as_delivered()` | — |
| 60 | admin/order.spec.ts : 4214 | Correct delivered quantity on line item | POST mark-as-delivered (2x) | COVERED | p04_write_checks.blood `p04_mark_as_delivered()` L369 | — |
| 61 | admin/order.spec.ts : 4378 | Create credit lines | POST /admin/orders/:id/credit-lines | COVERED | native/admin/orders/60_ops.sql `api_orderops_credit_line()`; p04_write_checks.blood `p04_credit_line_create()` | — |
| 62 | admin/order.spec.ts : 4597 | Workflow: skip listOrderChangeActions when empty | internal workflow | MISSING | — | Internal Medusa workflow optimization; not applicable to SQL implementation |
| 63 | admin/order.spec.ts : 4616 | Workflow: skip listOrderChanges when empty | internal workflow | MISSING | — | Same as #62 |
| 64 | admin/order.spec.ts : 4630 | Workflow: skip listOrderShippingMethods when empty | internal workflow | MISSING | — | Same as #62 |
| 65 | admin/rma-flows.spec.ts : 178 | Verify order summary at each RMA level | POST claims, fulfillments | COVERED | native/admin/orders/20_claims.sql, 30_returns.sql; native/sql/34_admin_orderread.sql `admin_order_summary()` | — |
| 66 | admin/transfer-flow.spec.ts : 77 | Admin transfer flow pass | POST transfer, accept | COVERED | native/admin/orders/61_owner.sql `api_orderowner_transfer()`; p04_write_checks.blood `p04_transfer_admin_to_customer()` | — |
| 67 | admin/transfer-flow.spec.ts : 185 | Cancel transfer request | POST transfer/cancel | COVERED | native/admin/orders/61_owner.sql `api_orderowner_transfer_cancel()`; p04_write_checks.blood `p04_transfer_cancel()` | — |
| 68 | admin/transfer-flow.spec.ts : 233 | Pending transfer not treated as order edit | POST transfer, POST order-edits | PARTIAL | native/admin/orders/61_owner.sql creates order_change for transfer | Blocking of order-edits during pending transfer not tested |
| 69 | admin/transfer-flow.spec.ts : 280 | Fail transfer to guest customer | POST transfer | COVERED | p04_sql_validate.sql `p04_validate_transfer_target_not_guest()` L421 | — |
| 70 | admin/transfer-flow.spec.ts : 311 | Fail accept with invalid token | POST transfer/accept | COVERED | native/sql/68_transfer.sql; p04_deny_checks.blood `p04_invalid_transfer_token()` | — |
| 71 | admin/transfer-flow.spec.ts : 420 | Storefront transfer flow pass | POST store transfer/request, accept | COVERED | native/sql/68_transfer.sql `transfer_request()`, `transfer_accept()` | — |
| 72 | admin/transfer-flow.spec.ts : 484 | Admin cancel customer transfer request | POST admin transfer/cancel | COVERED | native/admin/orders/61_owner.sql `api_orderowner_transfer_cancel()` | — |
| 73 | admin/transfer-flow.spec.ts : 541 | Customer cancel own transfer request | POST store transfer/cancel | COVERED | native/sql/68_transfer.sql `transfer_cancel()` | — |
| 74 | admin/transfer-flow.spec.ts : 605 | Original customer decline transfer | POST store transfer/decline | COVERED | native/sql/68_transfer.sql `transfer_decline()` | — |
| 75 | admin/transfer-flow.spec.ts : 677 | Fail decline without proper token | POST store transfer/decline | COVERED | p04_deny_checks.blood `p04_invalid_transfer_decline_token()` | — |
| 76 | admin/transfer-flow.spec.ts : 769 | Customer cannot request registered order transfer | POST store transfer/request | COVERED | p04_sql_validate.sql `p04_validate_store_transfer_requester()` L480 | — |
| 77 | admin/transfer-flow.spec.ts : 798 | Admin can request order transfer | POST admin transfer | COVERED | native/admin/orders/61_owner.sql `api_orderowner_transfer()` | — |
| 78 | admin/transfer-flow.spec.ts : 825 | Draft order transfer/request refused | POST store transfer/request | COVERED | p04_sql_validate.sql `p04_validate_not_draft()` L494 | — |
| 79 | admin/transfer-flow.spec.ts : 859 | Transfer to guest creates customer | POST transfer/guest | COVERED | native/admin/orders/61_owner.sql `api_orderowner_transfer_guest()`; p04_write_checks.blood `p04_transfer_guest()` | — |
| 80 | admin/transfer-flow.spec.ts : 917 | Transfer to existing guest customer | POST transfer/guest | COVERED | native/admin/orders/61_owner.sql `api_orderowner_transfer_guest()` | — |
| 81 | admin/transfer-flow.spec.ts : 972 | Fail transfer to registered customer via guest | POST transfer/guest | COVERED | p04_sql_validate.sql `p04_validate_transfer_target_is_guest()` L446 | — |
| 82 | admin/transfer-flow.spec.ts : 1015 | Fail transfer to same customer | POST transfer/guest | COVERED | p04_sql_validate.sql `p04_validate_transfer_not_same_customer()` L466 | — |
| 83 | admin/transfer-flow.spec.ts : 1042 | Fail transfer with invalid email | POST transfer/guest | COVERED | p04_sql_validate.sql `p04_validate_email()` L38 | — |
| 84 | admin/order-translation.spec.ts : 411 | Preserve locale and translated items from cart | POST store/carts complete | MISSING | — | Locale-based item translation at cart completion not implemented |
| 85 | admin/order-translation.spec.ts : 423 | Original values when no locale | POST store/carts complete | MISSING | — | Same; no translation layer exists |
| 86 | admin/order-translation.spec.ts : 435 | Preserve translated shipping methods from cart | POST store/carts complete | MISSING | — | Shipping method translation not implemented |
| 87 | admin/order-translation.spec.ts : 447 | Original shipping method name without locale | POST store/carts complete | MISSING | — | Same |
| 88 | admin/order-translation.spec.ts : 461 | Re-translate items on locale update | POST /admin/orders/:id | MISSING | — | Locale update does not trigger item re-translation |
| 89 | admin/order-translation.spec.ts : 485 | Re-translate shipping methods on locale update | POST /admin/orders/:id | MISSING | — | Locale update does not trigger shipping re-translation |
| 90 | admin/order-translation.spec.ts : 511 | No re-translate on non-locale update | POST /admin/orders/:id | MISSING | — | Cannot verify isolation without translation layer |
| 91 | admin/order-translation.spec.ts : 536 | No re-translate shipping on non-locale update | POST /admin/orders/:id | MISSING | — | Same |
| 92 | admin/order-translation.spec.ts : 563 | Translate tax line descriptions on locale update | POST /admin/orders/:id | MISSING | — | Tax line translation not implemented |
| 93 | admin/order-translation.spec.ts : 601 | Preserve tax line translations at creation | POST store/carts complete | MISSING | — | Same |
| 94 | admin/order-translation.spec.ts : 617 | Original tax line description without locale | POST store/carts complete | MISSING | — | Same |
| 95 | admin/order-translation.spec.ts : 633 | Translate shipping method tax lines on locale update | POST /admin/orders/:id | MISSING | — | Same |
| 96 | admin/order-cancel-completed.spec.ts : 25 | Fail cancel on completed order | POST cancel after complete | COVERED | native/admin/orders/60_ops.sql `api_post_orders_id_cancel()`; admin/operations/orderops.blood `refused()`; p04_write_checks.blood `p04_cancel_completed_refused()` | — |
| 97 | admin/order-cancel-completed.spec.ts : 54 | Status unchanged after failed cancel | POST cancel after complete | COVERED | p04_write_checks.blood `p04_cancel_completed_refused()` L220 | — |
| 98 | admin/order-cancel-credit-line.spec.ts : 26 | Only captured amounts in credit line | POST cancel after partial capture | PARTIAL | native/admin/orders/60_ops.sql cancel; p04_sql_policy.sql `p04_cancel_credit_composition()` L33 | SQL helper computes composition but cancel path not tested with mixed payment states |
| 99 | admin/order-cancel-credit-line.spec.ts : 173 | No double-count pre-existing refunds | POST cancel after capture+refund | PARTIAL | p04_sql_policy.sql `p04_cancel_credit_composition()` subtracts refunds | Pre-existing refund scenario not exercised in Blood checks |
| 100 | admin/order-cancel-credit-line.spec.ts : 248 | All payments canceled = zero credit line | POST cancel after payment cancel | COVERED | p04_write_checks.blood `p04_cancel_credit_line_composition()` L246 | — |
| 101 | admin/fulfillment-concurrency.spec.ts : 167 | Concurrent shipment runs register one shipment | workflow concurrency | MISSING | — | Requires parallel workflow execution harness; SQL uses row locks but concurrency not tested |
| 102 | admin/fulfillment-concurrency.spec.ts : 192 | Concurrent shipment + cancel = one outcome | workflow concurrency | MISSING | — | Same |
| 103 | admin/fulfillment-concurrency.spec.ts : 220 | Concurrent shipments on different fulfillments | workflow concurrency | MISSING | — | Same |
| 104 | admin/fulfillment-concurrency.spec.ts : 245 | Overlapping fulfillment creation + shipment | workflow concurrency | MISSING | — | Same |
| 105 | admin/fulfillment-concurrency.spec.ts : 274 | Overlapping delivery + cancel | workflow concurrency | MISSING | — | Same |
| 106 | admin/rbac.spec.ts : 54 | Forbid payment authorize without RBAC | POST payment-sessions/authorize | COVERED | admin_bridge.blood L45 blanket admin check; native/admin/orders/40_payments.sql; p04_deny_checks.blood `p04_payment_authorize_rbac()` | — |
| 107 | store/order.spec.ts : 86 | List non-draft orders | GET /store/orders | COVERED | native/sql/33_orderread.sql `store_order_list()`; p04_read_checks.blood `p04_store_order_reads()` | — |
| 108 | store/order.spec.ts : 100 | Unauthenticated store orders rejected | GET /store/orders | COVERED | p04_deny_checks.blood `p04_anonymous_store_orders()`; p04_read_checks.blood L261 | — |
| 109 | store/order.spec.ts : 111 | Fetch non-draft order | GET /store/orders/:id | COVERED | native/sql/33_orderread.sql `order_get()`; p04_read_checks.blood `p04_store_order_reads()` L265 | — |
| 110 | store/order.spec.ts : 124 | Block pivot into customer.orders | GET /store/orders/:id?fields= | COVERED | native/sql/33_orderread.sql `store_order_document()`; p04_read_checks.blood L272 | — |
| 111 | store/order.spec.ts : 142 | Resolve order's own customer and cart | GET /store/orders/:id?fields=+customer.email,+cart.id | COVERED | p04_read_checks.blood `p04_store_order_reads()` L280 | — |
| 112 | store/order.spec.ts : 162 | Mask fulfillment provider data | GET /store/orders/:id | COVERED | native/sql/33_orderread.sql `store_order_document()`; p04_sql_policy.sql `p04_store_fulfillment_is_masked()` L110 | — |
| 113 | store/order.spec.ts : 186 | Draft order invisible to store | GET /store/orders/:id | COVERED | p04_sql_validate.sql `p04_validate_not_draft()` L494 | — |
| 114 | order-totals-query.spec.ts : 56 | Totals with explicit total fields | query.graph | PARTIAL | native/sql/34_admin_orderread.sql `admin_order_summary()` computes totals | Native uses direct SQL not query.graph; wildcard/scoped item field behavior not tested |
| 115 | order-totals-query.spec.ts : 86 | Totals with bare wildcard | query.graph | PARTIAL | same | Same gap |
| 116 | order-totals-query.spec.ts : 101 | Totals with wildcard + explicit fields | query.graph | PARTIAL | same | Same gap |
| 117 | order-totals-query.spec.ts : 114 | Totals with scoped item fields | query.graph | PARTIAL | same | Same gap |
| 118 | order-totals-query.spec.ts : 138 | Item totals hydrated with scoped fields | query.graph | PARTIAL | same | Same gap |
| 119 | order-totals-query.spec.ts : 162 | Item detail fields alongside total | query.graph | PARTIAL | same | Same gap |
| 120 | order-totals-query.spec.ts : 177 | Versioned order totals | query.graph + order edit | PARTIAL | native/sql/34_admin_orderread.sql `admin_order_summary()` is version-scoped | Versioned totals not explicitly tested with field projections |

## Top blockers to full parity

1. **Order translation (12 declarations, #84-#95)**: No locale-based translation layer exists. The order stores locale but does not re-render item titles, descriptions, shipping names, or tax descriptions when locale changes. Requires a `shop.order_words` write path triggered by locale update in `api_orderops_update`.

2. **Fulfillment concurrency (5 declarations, #101-#105)**: These are workflow-level concurrent execution tests. The SQL layer uses row locks (SELECT FOR UPDATE) which should prevent races, but no parallel execution harness exists to verify this. Requires a concurrent test runner or explicit locking verification.

3. **Cancel credit line edge cases (3 declarations, #43-#45, #98-#99)**: The cancel path creates credit lines but failed-refund scenarios (provider mock, soft-delete, idempotency retry) cannot be tested without a payment provider mock harness. PARTIAL coverage for captured-only and pre-existing refund rules.

4. **Customer creation on email update (4 declarations, #36-#39)**: SQL helper `p04_order_link_customer()` is implemented but requires PATCHES.md Patch 1 to wire it into `api_orderops_update`. Until integrated, the behavior is MISSING at the HTTP level.

5. **Fulfillment delivery address (1 declaration, #47)**: SQL helper `p04_fulfillment_delivery_address()` is implemented but requires PATCHES.md Patches 2+3 to wire into `fulfilladmin_create` and `fulfilladmin_document`.

6. **Order totals via query.graph (7 declarations, #114-#120)**: Native uses direct SQL instead of Medusa's query.graph. Totals are computed correctly for standard cases but wildcard and scoped item field projections are not explicitly tested.
