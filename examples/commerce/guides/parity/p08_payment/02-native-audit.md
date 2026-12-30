# P08 Payment - Native Audit

## Scope

10 spec files, 68 declarations covering:
- Admin payment collection CRUD, sessions, mark-as-paid, authorize
- Admin capture and refund (via both `/admin/payments/{id}` and `/admin/refunds`)
- Store payment collection and session creation, update, replacement
- Region-based provider validation, account holder lifecycle
- Pending authorization, webhook-driven payment, currency epsilon refunds
- RBAC on mark-as-paid, credit line creation on refund

## Existing SQL functions (shop schema)

These names are taken. Implementers must not duplicate them.

| Function | File | Purpose |
|---|---|---|
| `shop.external_payment_session` | `native/sql/40_payment.sql` | Check for external provider session on an order |
| `shop.payment_get` | `native/sql/40_payment.sql` | Single payment session detail with captures and refunds |
| `shop.orders_payment_order` | `native/admin/orders/40_payments.sql` | Lock an order for payment operations |
| `shop.orders_payment_lock` | `native/admin/orders/40_payments.sql` | Lock a payment collection (order or cart) |
| `shop.orders_payment_provider` | `native/admin/orders/40_payments.sql` | Map provider_id to display name |
| `shop.orders_payment_document` | `native/admin/orders/40_payments.sql` | Build payment_collection response JSON |
| `shop.api_payadmin_get` | `native/admin/orders/40_payments.sql` | GET /admin/payment-collections/{id} |
| `shop.api_payadmin_create` | `native/admin/orders/40_payments.sql` | POST /admin/payment-collections |
| `shop.orders_payment_session` | `native/admin/orders/40_payments.sql` | Insert a payment session |
| `shop.api_payadmin_session` | `native/admin/orders/40_payments.sql` | POST payment-sessions (admin and store) |
| `shop.orders_payment_capture` | `native/admin/orders/40_payments.sql` | Capture inline for mark-as-paid and authorize |
| `shop.api_payadmin_paid` | `native/admin/orders/40_payments.sql` | POST mark-as-paid |
| `shop.api_payadmin_delete` | `native/admin/orders/40_payments.sql` | DELETE /admin/payment-collections/{id} |
| `shop.api_payadmin_authorize` | `native/admin/orders/40_payments.sql` | POST /admin/orders/{id}/payment-sessions/authorize |
| `shop.record_capture` | `native/sql/41_capture.sql` | Insert payment + capture rows |
| `shop.capture` | `native/sql/41_capture.sql` | POST /admin/payments/{id}/capture (session ID) |
| `shop.record_refund` | `native/sql/42_refund.sql` | Update collection refunded_amount + settle |
| `shop.refund` | `native/sql/42_refund.sql` | POST /admin/payments/{id}/refund (session ID) |
| `shop.order_refund_collections` | `native/admin/orders/41_refunds.sql` | List collections for an order refund |
| `shop.order_refund_entries` | `native/admin/orders/41_refunds.sql` | Aggregate refund entries for admin ledger |
| `shop.api_refunds_list` | `native/admin/orders/41_refunds.sql` | GET /admin/refunds |
| `shop.api_refunds_get` | `native/admin/orders/41_refunds.sql` | GET /admin/refunds/{id} |
| `shop.api_refunds_create` | `native/admin/orders/41_refunds.sql` | POST /admin/refunds (order-level) |
| `shop.api_get_payments` | `native/admin/orders/41_refunds.sql` | GET /admin/payments |
| `shop.api_get_payments_payment_providers` | `native/admin/orders/41_refunds.sql` | GET /admin/payments/payment-providers |

## Existing Blood test functions

| Function | File | What it checks |
|---|---|---|
| `orders_payments()` | `native/admin/orders/payments.blood` | Collection create, session, mark-as-paid, authorize, delete, cancel-after-refund |
| `orders_cancel_paid()` | `native/admin/orders/payments.blood` | Cancel reverses remaining balance, restores stock |
| `orders_refunds()` | `native/admin/orders/refunds.blood` | Refund list, detail, create, replay, tenant isolation, provider list |
| `orders_refund_payment()` | `native/admin/orders/refunds.blood` | Payment page shows captures and refunds |
| `payadmin()` | `storefront/operations/payadmin.blood` | Full admin payment lifecycle: claim, session, mark-as-paid, authorize, delete, provider_id, events |
| `native_patch()` | `native/http/session_patch.blood` | Store session update: client_data merge, null clearing, provider data separation, cross-tenant denial |

## Route bindings (storage.blood / admin_bridge.blood)

| Route | SQL binding | Status |
|---|---|---|
| `PAYMENTS_CREATE` (store) | `collection` | Present |
| `PAYMENTS_SESSION` (store) | `session` | Present |
| `UPDATE_SESSION` (store) | `session_update` | Present |
| `DISCOVERY_PROVIDERS` (store) | `provider_list` | Present |
| `GET_PAYMENTS_ONE` (admin) | `payment_get` | Present |
| `POST_PAYMENTS_ONE_CAPTURE` (admin) | `capture` | Present |
| `POST_PAYMENTS_ID_REFUND` (admin) | `refund` | Present |
| `GET_PAYMENTS_PAYMENT_PROVIDERS` (admin) | provider_list | Present |
| Payadmin group (6 routes) | `api_payadmin_*` | Present |
| Refunds group (3 routes) | `api_refunds_*` | Present |
| `GET_PAYMENTS` (admin) | `api_get_payments` | Present |

## Per-declaration audit

### payment/admin/payment.spec.ts (26 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Capture authorized payment | COVERED | `shop.capture` in `41_capture.sql`; `orders_payments()` verifies capture |
| 2 | Reject capture > authorized | PARTIAL | `shop.capture` rejects over-capture but does not support partial capture amounts (Medusa allows `amount` in body) |
| 3 | Return payment if fully captured | COVERED | `shop.capture` returns existing document on re-capture |
| 4 | Refund a captured payment | COVERED | `shop.refund` in `42_refund.sql`; `orders_refunds()` verifies |
| 5 | Forward idempotency key to provider | MISSING | No `idempotency_key` field in native refund body |
| 6 | No double refund on replayed key | COVERED | `orders_refunds()` tests replay returns same result via Critical replay |
| 7 | No duplicate bookkeeping on replay | COVERED | Critical replay returns original result without side effects |
| 8 | Retry after half-written refund | MISSING | No half-written refund recovery; native refund is atomic |
| 9 | Half-written refund at own amount | MISSING | No multi-key refund journal |
| 10 | Reject replayed key with different amount | COVERED | Critical replay detects input mismatch |
| 11 | Reject empty idempotency key | MISSING | No idempotency_key field |
| 12 | Reject refund amount 0 | COVERED | `shop.refund` requires `amount >= 1` |
| 13 | Reject negative refund | COVERED | `shop.refund` regex `^[1-9]` rejects negatives |
| 14 | Issue multiple refunds | COVERED | `shop.refund` allows sequential refunds within captured balance |
| 15 | Create credit lines on refund | MISSING | No credit_line creation on order |
| 16 | Block refund with active order change | MISSING | No active order change check in `shop.refund` |
| 17 | Refund after order change cancelled | MISSING | Depends on credit lines and order change |
| 18 | Block refund on canceled order | COVERED | `shop.refund` checks `status = 'canceled'` |
| 19 | Roll back credit line on provider failure | MISSING | No provider failure rollback; no credit lines |
| 20 | Reject refund > captured amount | COVERED | `shop.refund` checks `refund_amount > session_left` |
| 21 | Allow epsilon-exceeding refund | MISSING | No currency epsilon tolerance |
| 22 | Workflow epsilon refund | MISSING | No workflow engine |
| 23 | Workflow reject beyond epsilon | MISSING | No workflow engine |
| 24 | Workflow no transaction on provider reject | MISSING | No workflow engine |
| 25 | paymentCaptured hook | MISSING | No workflow hooks |
| 26 | paymentRefunded hook with is_replay | MISSING | No workflow hooks |

### payment/store/pending-authorization.spec.ts (11 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Create order with pending_authorization | PARTIAL | Native creates orders with `payment: "pending"` but only via offline provider; no `pending_authorization` status on session |
| 2 | Idempotent cart completion retry | COVERED | Cart completion is idempotent via Critical replay |
| 3 | Authorize pending session | COVERED | `shop.api_payadmin_authorize` handles authorization |
| 4 | Return still-pending when not received | PARTIAL | Native authorize returns `is_authorized: false` but does not model pending_authorization provider state |
| 5 | Reject cross-order session authorization | COVERED | `shop.api_payadmin_authorize` checks session belongs to order |
| 6 | Reject unknown webhook provider | MISSING | No `/hooks/payment/{provider}` endpoint |
| 7 | Emit webhook_failed event | MISSING | No webhook processing |
| 8 | Authorize via webhook | MISSING | No webhook endpoint |
| 9 | Capture via webhook (SUCCESSFUL) | MISSING | No webhook endpoint |
| 10 | SUCCESSFUL webhook with pending provider | MISSING | No webhook endpoint |
| 11 | PENDING webhook does not complete cart | MISSING | No webhook endpoint |

### payment-collection/admin/payment-collection.spec.ts (1 declaration)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | List payment collections | MISSING | Empty test body in Medusa; no `GET /admin/payment-collections` list endpoint |

### payment-collection/admin/payment-sessions.spec.ts (5 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Create session as guest (store) | COVERED | Store session creation via `session` binding; `native_patch()` tests with guest cart |
| 2 | Create session authenticated (store) | COVERED | Same route, authenticated actor |
| 3 | 404 on missing collection (store) | COVERED | `shop.orders_payment_lock` returns 404 |
| 4 | Create session via admin | COVERED | `shop.api_payadmin_session` |
| 5 | 404 on missing collection (admin) | COVERED | `shop.orders_payment_lock` returns 404 |

### payment-collection/admin/mark-as-paid.spec.ts (3 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Mark-as-paid with default provider | COVERED | `shop.api_payadmin_paid` defaults to `pp_system_default`; `payadmin()` verifies |
| 2 | Mark-as-paid with custom provider_id | PARTIAL | Native accepts `offline` and `pp_` pattern but rejects `pp_system_default_2` (test in `payadmin.blood` line 235) |
| 3 | Record acting admin on capture | COVERED | `shop.record_capture` stores `created_by`; `payadmin()` checks `created_by: "admin"` |

### payment-collection/admin/rbac.spec.ts (2 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Forbid mark-as-paid without capture:create | MISSING | Native uses flat admin flag; no granular RBAC permissions |
| 2 | Allow mark-as-paid with capture:create | MISSING | No RBAC module |

### payment-collection/store/account-holder.spec.ts (2 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Reuse account holder after failed init | MISSING | No account holder concept |
| 2 | Replace stale account holder | MISSING | No account holder concept |

### payment-collection/store/payment-session-region.spec.ts (3 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Create session with region-enabled provider | PARTIAL | Native creates sessions but does not validate provider against region |
| 2 | Reject provider not in region | MISSING | No region-provider validation |
| 3 | Reject cart completion with disabled provider | MISSING | No region-provider check at completion |

### payment-collection/store/replace-payment-session.spec.ts (9 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Reject replacing authorized session | COVERED | `shop.api_payadmin_session` rejects `status <> 'pending'` with 409 |
| 2 | Reject replacing captured session | COVERED | Same status check covers captured sessions |
| 3 | Reject replacing partially refunded | MISSING | No refund-state check on replacement |
| 4 | Reject replacing pending_authorization | COVERED | Status check rejects pending_authorization |
| 5 | Reject replacing provider-paid session | MISSING | No provider-side payment check on replacement |
| 6 | Replace fully refunded session | MISSING | No refund-state-aware replacement |
| 7 | Replace canceled payment session | MISSING | Native keeps session status 'authorized' after capture; no payment-cancel-aware replacement |
| 8 | Replace pending session | PARTIAL | Native returns same session (idempotent); Medusa creates a new session ID |
| 9 | Session with cart lock concurrency | MISSING | No explicit cart lock during session creation |

### payment-collection/store/update-payment-session.spec.ts (6 declarations)

| # | Declaration | Status | Native evidence |
|---|---|---|---|
| 1 | Store client_data under data.client | COVERED | `native_patch()` verifies `data.client` nesting |
| 2 | Merge and clear null properties | COVERED | `native_patch()` tests merge with `payment_method: null` |
| 3 | Cannot overwrite provider data | COVERED | `native_patch()` checks `payment_received` stays in `data.client`, not top-level |
| 4 | Reject update during authorization | MISSING | No pending_authorization check on update |
| 5 | Reject cross-collection session | COVERED | `session_update` binding checks ownership |
| 6 | Reject body with extra properties | COVERED | `native_patch()` tests `status` field rejection with 400 |

## Summary counts

| Status | Count |
|---|---|
| COVERED | 29 |
| PARTIAL | 6 |
| MISSING | 33 |
| Total | 68 |

## Five concrete absent behaviors

1. **Payment webhook endpoint** (`/hooks/payment/{provider}`) -- No inbound webhook processing for pending_authorization providers. Seven declarations in pending-authorization.spec.ts depend on this.
2. **Account holder lifecycle** -- No payment account holder concept, creation, linking to customers, or reuse after failure. Two declarations in account-holder.spec.ts.
3. **Region-based provider validation** -- No check that a payment provider is enabled in the cart's region when creating or completing a payment session. Three declarations in payment-session-region.spec.ts.
4. **Credit line creation on refund** -- Refunds do not create order credit_lines. Five declarations in payment.spec.ts depend on credit line creation and rollback.
5. **Currency epsilon refund tolerance** -- No sub-cent precision handling; refund amount must not exceed captured amount exactly. Three declarations in payment.spec.ts test epsilon behavior.
