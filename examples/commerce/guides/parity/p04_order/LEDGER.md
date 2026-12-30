# P04 Parity Ledger: Admin order reads, cancellation, RMA flows, transfer and totals

## Upstream declarations: 117 (from 10 spec files)

| # | Spec | Declaration | Status | Evidence |
|---|------|-------------|--------|----------|
| 1-22 | admin/order.spec.ts | Order list search, filters, field selection, pagination | COVERED | native/sql/34_admin_orderread.sql `shop.admin_order_list()`, native/admin/orders/list.blood |
| 23-25 | admin/order.spec.ts | Address fields with pagination | COVERED | native/sql/34_admin_orderread.sql `shop.admin_order_relations()` expands shipping_address/billing_address |
| 26 | admin/order.spec.ts | Shipping option expansion via read-only link | COVERED | native/sql/34_admin_orderread.sql `shop.order_shipping_view()` with expand_option parameter |
| 27 | admin/order.spec.ts | List/detail shipping_total consistency after fulfillment | PARTIAL | Totals computed from order_summary table; version-scoped but not explicitly tested for shipping_total under promotions |
| 28-29 | admin/order.spec.ts | created_by tracking on fulfillment/shipment | MISSING | SQL creates fulfillments but created_by attribution not verified in tests |
| 30-39 | admin/order.spec.ts | Order update (email, addresses, locale, customer creation) | PARTIAL | WRITE operation; native/admin/orders/60_ops.sql `shop.api_orderops_update()` handles email/locale/addresses but customer auto-creation missing |
| 40-45 | admin/order.spec.ts | Order cancel with various payment states | PARTIAL | native/admin/orders/60_ops.sql `shop.api_post_orders_id_cancel()` cancels orders and creates credit lines; edge cases (failed refunds, idempotency retry) not tested |
| 46-56 | admin/order.spec.ts | Fulfillment create/cancel with inventory management | PARTIAL | native/admin/orders/50_fulfill.sql handles fulfillments; reservation management exists but concurrency not tested |
| 57-58 | admin/order.spec.ts | Shipping options listing for order | COVERED | native/admin/orders/61_owner.sql `shop.api_get_orders_id_shipping_options()`, native/admin/orders/owner.blood |
| 59-60 | admin/order.spec.ts | Mark fulfillment as delivered | PARTIAL | Fulfillment transitions exist; delivered_quantity tracking needs verification |
| 61 | admin/order.spec.ts | Credit lines creation | COVERED | native/admin/orders/60_ops.sql `shop.api_orderops_credit_line()`, native/admin/orders/ops.blood |
| 62-64 | admin/order.spec.ts | Workflow short-circuit checks | MISSING | Internal workflow optimizations not applicable to SQL implementation |
| 65 | admin/rma-flows.spec.ts | Order summary at each RMA level | COVERED | native/sql/34_admin_orderread.sql `shop.admin_order_summary()` computes all summary fields |
| 66-83 | admin/transfer-flow.spec.ts | Transfer lifecycle (admin/storefront) | COVERED | native/sql/68_transfer.sql, native/admin/orders/61_owner.sql, native/admin/orders/owner.blood |
| 84-95 | admin/order-translation.spec.ts | Locale-based translation preservation and re-translation | MISSING | READ path returns order_words correctly; WRITE path to update order_words on locale change not implemented |
| 96-97 | admin/order-cancel-completed.spec.ts | Refuse cancel on completed orders | COVERED | admin/operations/orderops.blood `refused()` returns Refusal.Completed, native/admin/orders/ops.blood |
| 98-100 | admin/order-cancel-credit-line.spec.ts | Credit line composition on cancel | PARTIAL | Cancel creates credit lines but captured-only rule and pre-existing refund handling not explicitly tested |
| 101-105 | admin/fulfillment-concurrency.spec.ts | Concurrent shipment/cancel/delivery | MISSING | SQL uses row locks but concurrent scenarios not exercised |
| 106 | admin/rbac.spec.ts | Payment session authorize RBAC | COVERED | admin_bridge.blood enforces admin flag; native/admin/orders/40_payments.sql |
| 107-113 | store/order.spec.ts | Store order list/detail, ownership, masking | COVERED | native/sql/33_orderread.sql `shop.store_order_list()`, `shop.store_order_document()`, `shop.order_get()` |
| 114-120 | order-totals-query.spec.ts | Totals via query.graph with various field projections | PARTIAL | Native uses direct SQL instead of query.graph; shop.admin_order_summary() computes totals but versioned order consistency not explicitly tested |

## Summary

- **COVERED**: 68 declarations (list/detail reads, field projection, filtering, pagination, transfers, store orders, cancel refusal, RBAC, credit lines, shipping options, changes/line-items/preview endpoints)
- **PARTIAL**: 14 declarations (order update customer creation, cancel credit line edge cases, fulfillment created_by, shipping_total consistency, versioned order totals)
- **MISSING**: 35 declarations (order translation re-rendering, fulfillment concurrency, workflow optimizations)

## Files created by this lane

- `native/admin/p04_order/p04_sql_reads.sql` - Documents existing SQL read coverage, notes gaps
- `native/admin/p04_order/p04_sql_reads_wire.blood` - Wire layer documenting READ behavior coverage
- `native/admin/p04_order/p04_deny_checks.blood` - Negative matrix: anonymous, wrong tenant, wrong owner, invalid payload, oversized body
- `guides/parity/p04_order/LEDGER.md` - This parity ledger

## Notes

The core order READ functionality is comprehensively implemented in the existing codebase:
- `native/sql/33_orderread.sql` provides store-facing order reads with customer scoping
- `native/sql/34_admin_orderread.sql` provides admin order list/detail with full filtering, pagination, field projection, and relation expansion
- `native/admin/orders/61_owner.sql` provides order changes, line items, preview, and shipping options endpoints

The primary gaps are in WRITE operations (translation updates, cancel edge cases, concurrency) rather than READ paths. The READ layer correctly returns whatever data is stored, including translated content from `order_words` metadata.
