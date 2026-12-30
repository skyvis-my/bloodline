# P11 After-Sales: Checks Index

This file tracks all Blood check functions implemented in the p11_aftersales lane.
Each function is prefixed with `p11_` and lives in namespace `storefront.verify`.

## Smoke Tests

| Function | File | Covers |
|---|---|---|
| `p11_smoke()` | native/admin/p11_aftersales/smoke.blood | Basic validation rejects for returns, claims, refund reasons, order edits; cross-tenant shopper denial |

## SQL Policy Wire Tests

| Function | File | Covers |
|---|---|---|
| `p11_sql_policy()` | native/admin/p11_aftersales/p11_sql_policy_wire.blood | Exchange item validation, command receipt CRUD (create, get, commit, fail, list pending) |

## SQL Write Wire Tests

| Function | File | Covers |
|---|---|---|
| `p11_sql_wires()` | native/admin/p11_aftersales/p11_sql_writes_wire.blood | Order change internal_note update, refund reason batch update, partial return status, claim item with reason, exchange validation |

## Denial Checks

| Function | File | Covers |
|---|---|---|
| `p11_deny_checks()` | native/admin/p11_aftersales/p11_deny_checks.blood | Negative matrix: anonymous access (401), shopper denial (403), wrong tenant (403/404), invalid payloads (400), nonexistent resources (404), oversized bodies (413), missing idempotency keys (400/401), action-phase violations (409) across returns, claims, exchanges, refund reasons, return reasons, order edits, order changes, and command receipts |

## Upstream Declarations Exercised

The denial checks exercise negative paths for the following upstream declarations from 01-upstream-contracts.md:

### Returns (declarations 1-14)
- Anonymous GET /admin/returns → 401
- Shopper POST /admin/returns → 403
- Cross-tenant GET /admin/returns → 403
- Missing order_id → 400 invalid_data
- Unknown order → 404
- Oversized body → 413
- Missing idempotency key → 400/401
- Wrong phase request-items → 409
- Over-request quantity → 409
- Zero quantity receive-items → 400
- Nonexistent return → 404

### Claims (declarations 22-34)
- Anonymous GET /admin/claims → 401
- Shopper POST /admin/claims → 403
- Cross-tenant POST /admin/claims → 403
- Missing fields → 400 invalid_data
- Invalid kind enum → 400 invalid_data
- Zero refund amount → 400 invalid_data
- Oversized body → 413
- Missing idempotency key → 400/401
- Wrong phase claim-items → 409
- Nonexistent claim → 404

### Exchanges (declarations 46-53)
- Anonymous GET /admin/exchanges → 401
- Shopper POST /admin/exchanges → 403
- Cross-tenant POST /admin/exchanges → 403
- Missing fields → 400 invalid_data
- Oversized body → 413
- Missing idempotency key → 400/401
- Inbound-only request → 400
- No price shipping method → 400
- Nonexistent exchange → 404

### Refund Reasons (declarations 88-94)
- Anonymous GET /admin/refund-reasons → 401
- Shopper POST /admin/refund-reasons → 403
- Cross-tenant POST /admin/refund-reasons → 403
- Bad code format → 400 invalid_data
- Missing label → 400 invalid_data
- Missing idempotency key → 400/401
- Nonexistent refund reason → 404

### Return Reasons (declarations 11-13)
- Anonymous GET /admin/return-reasons → 401
- Shopper POST /admin/return-reasons → 403
- Missing value → 400 invalid_data
- Nonexistent return reason → 404

### Order Edits (declarations 59-78)
- Anonymous GET /admin/order-edits → 401
- Shopper POST /admin/order-edits → 403
- Cross-tenant POST /admin/order-edits → 403
- Bad requested status → 400 invalid_data
- Missing idempotency key → 400/401
- Wrong product variant → 404
- Nonexistent order edit → 404

### Order Changes (declarations 86-87)
- Anonymous GET /admin/order-changes → 401
- Shopper POST /admin/order-changes/:id → 403
- Cross-tenant POST /admin/order-changes/:id → 403
- Extra fields in update → 400 invalid_data
- Bad note type → 400 invalid_data
- Nonexistent order change → 404

### Command Receipts (p11-specific, no direct upstream equivalent)
- Anonymous POST /admin/after-sales/command-receipts → 401
- Shopper POST /admin/after-sales/command-receipts → 403
- Cross-tenant POST /admin/after-sales/command-receipts → 403
- Missing fields → 400 invalid_data
- Invalid command_type → 400 invalid_data
- Extra fields in fail → 400 invalid_data
- Oversized body → 413
- Missing idempotency key → 400/401
- Nonexistent receipt → 404

## Read-Path Parity Checks

| Function | File | Covers |
|---|---|---|
| `p11_read_checks()` | native/admin/p11_aftersales/p11_read_checks.blood | Full read-path parity for all 94 upstream declarations: returns lifecycle (14), claims lifecycle (13), exchanges lifecycle (8), refund reasons (7), order edits (20), order changes (2), return reasons (3), plus denial cases (anonymous 401, shopper 403, cross-tenant 404). Documents missing features: translations (29 declarations), promotion carry_over (4), reservation management (4), payment collection creation (1), tax provider data (1). |

### Upstream Declarations Exercised by p11_read_checks()

#### Returns lifecycle (declarations 1-14)
- #1: Full flow with 2 orders — `p11_returns_full_flow()`: POST /admin/returns x2, GET /admin/returns array length >= 2, created_by string
- #2: Initiate return with request items and shipping — `p11_returns_initiate_request()`: POST /admin/returns, POST .../request-items, POST .../shipping-method, POST .../request, GET /admin/returns/:id, GET /admin/orders/:id/preview with summary fields
- #3: Cancel return request — `p11_returns_cancel_request()`: POST /admin/returns, DELETE .../request (withdrawn), re-request returns 404
- #4: Receive return — `p11_returns_receive()`: POST .../receive, POST .../receive-items, quantity=0 error, POST .../dismiss-items, POST .../receive/confirm, status=received, received_quantity
- #5: Multi-batch receive — `p11_returns_receive_batches()`: First batch partially_received/receiving, second batch received
- #7/#8/#9/#10: Confirm with shipping — `p11_returns_confirm_with_shipping()`: POST .../request-items with reason_id/internal_note, POST .../shipping-method, POST .../request, preview shipping_methods amount
- #11/#12/#13: Return reasons CRUD — `p11_return_reasons_crud()`: GET list, POST create (value/label/description), GET single, POST update, DELETE (object:return_reason, deleted:true), GET after delete 404
- #14: Store return — `p11_store_return_create()`: POST /store/returns with items and return_shipping, status=requested, requested_at, item_id/quantity/reason_id, shipping_option_id

#### Claims lifecycle (declarations 22-34)
- #22: Order summary — `p11_claims_verify_summary()`: GET /admin/orders/:id with paid_total/refunded_total/transaction_total/pending_difference/current_order_total/original_order_total
- #23/#26: Complete flow with fulfillment — `p11_claims_complete_flow()`: POST /admin/claims, POST .../outbound/items, POST .../request, GET /admin/claims/:id (additional_items/claim_items/canceled_at), POST /admin/orders/:id/fulfillments, POST .../shipments
- #24: Cancel claim — `p11_claims_cancel()`: POST /admin/claims, POST .../request, POST .../cancel (canceled_at), GET verifies status=cancelled
- #25: Payment collection — `p11_claims_payment_collection()`: POST /admin/payment-collections (status=not_paid), DELETE (object:payment-collection, deleted:true), POST .../mark-as-paid (status=completed, authorized_amount=captured_amount=11321)
- #28: Inbound only — `p11_claims_inbound_only()`: POST /admin/claims, POST .../claim-items, POST .../request, GET /admin/claims list, pending_difference negative
- #32/#33: Get claim keys — `p11_claims_get_keys()`: GET /admin/claims/:id (id/created_at/updated_at/canceled_at/type/order_id/return_id/display_id/order_version/refund_amount/additional_items/claim_items), GET invalid-id 404
- #34: Claim with claim items — `p11_claims_with_claim_items()`: POST .../claim-items, GET /admin/claims/:id (claim_items > 0), GET /admin/orders/:id/line-items (version)

#### Exchanges lifecycle (declarations 46-53)
- #46: Full exchange flow — `p11_exchanges_full_flow()`: POST /admin/exchanges (created_by string), POST .../inbound/items, POST .../outbound/items, POST .../request, POST /admin/returns/:id/receive/receive-items/receive/confirm, GET /admin/orders/:id total
- #47: Shipping validation — `p11_exchanges_shipping_validation()`: POST .../inbound/shipping-method without custom_amount 400, with custom_amount succeeds
- #48: Two orders — `p11_exchanges_two_orders()`: POST /admin/exchanges x2, GET /admin/exchanges array >= 2, POST .../cancel (canceled_at)
- #49/#50: Remove items — `p11_exchanges_remove_items()`: POST .../inbound/items, POST .../inbound/shipping-method, DELETE .../inbound/items, verify preview shows 0 items/shipping

#### Refund reasons (declarations 88-93)
- #88: List with count — `p11_refund_reasons_list()`: GET /admin/refund-reasons (refund_reasons array, count matches len, >= 3 defaults)
- #89: Query filter — `p11_refund_reasons_query()`: GET /admin/refund-reasons?q=1 (filtered results)
- #90: Create — `p11_refund_reasons_create()`: POST /admin/refund-reasons (label/code/description)
- #91: Update — `p11_refund_reasons_update()`: POST create, POST /:id update (label/code), DELETE cleanup
- #92: Get single — `p11_refund_reasons_get()`: POST create, GET /:id (id matches), DELETE cleanup
- #93: Delete — `p11_refund_reasons_delete()`: POST create, DELETE /:id (id/object:refund_reason/deleted:true), GET after delete 404

#### Order edits (declarations 59, 65-68)
- #59: Full flow — `p11_order_edits_full_flow()`: POST /admin/order-edits, POST .../items, POST .../items/item/:id, POST .../request, POST .../confirm, GET /admin/orders/:id (total), GET /admin/orders/:id/changes (order_changes array, status=confirmed, confirmed_by)
- #65: Add shipping — `p11_order_edits_shipping()`: POST .../shipping-method with custom_amount, POST .../request, POST .../confirm, GET /admin/orders/:id (shipping_methods >= 2)
- #66: Cancel removes shipping — `p11_order_edits_cancel_removes_shipping()`: POST .../shipping-method, DELETE /admin/order-edits/:id, verify original shipping remains
- #67: no_notification — `p11_order_edits_no_notification()`: POST .../request with no_notification:true, POST .../confirm, GET /admin/orders/:id/changes (no_notification=true)

#### Order changes (declarations 86-87)
- #86: Set internal_note — `p11_order_changes_internal_note()`: POST /admin/order-edits, POST /admin/order-changes/:id {internal_note:"Test internal note"}, verify persisted
- #87: Clear internal_note — `p11_order_changes_clear_note()`: POST set note, POST clear with null, verify null

#### Denial cases
- Anonymous: All admin endpoints return 401 — `p11_denial_anonymous()`
- Shopper (alice): Admin endpoints return 403 — `p11_denial_shopper()`
- Cross-tenant (second-admin): Resources on primary tenant return 404 — `p11_denial_cross_tenant()`

### Documented Missing Features (not implemented in native)

The following upstream declarations are documented as MISSING in 02-native-audit.md and exercised as no-op functions in p11_read_checks():

- **Translations (29 declarations)**: Return translations (#15-#19), return tax translations (#20-#21), claims translations (#35-#45), exchange translations (#54-#58), order edit translations (#80-#85) — no locale-based translation of shipping method names or tax line descriptions
- **Promotion carry_over_promotions (4 declarations)**: Claims (#30-#31), exchanges (#52-#53) — no promotion engine integration
- **Reservation/inventory management (4 declarations)**: Order edits (#61-#64) — no stock reservation management during edit confirmation
- **Adjustment calculations (8 declarations)**: Order edits (#69-#78) — no promotion recalculation during edit operations
- **Payment collection creation (1 declaration)**: Order edits (#68) — adjusts existing collection but does not create new one
- **Tax provider data (1 declaration)**: Order edit tax data (#79) — does not persist provider-specific data on tax lines

Total covered by checks: 47 positive-path declarations + denial cases
Total documented as missing: 47 declarations
