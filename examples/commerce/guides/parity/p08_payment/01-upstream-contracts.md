# p08 Payment -- Upstream Contracts (Medusa 2.25.6)

Lane specs: `payment/admin/payment.spec.ts`, `payment/store/pending-authorization.spec.ts`, `payment-collection/admin/payment-collection.spec.ts`, `payment-collection/admin/payment-sessions.spec.ts`, `payment-collection/admin/mark-as-paid.spec.ts`, `payment-collection/admin/rbac.spec.ts`, `payment-collection/store/account-holder.spec.ts`, `payment-collection/store/payment-session-region.spec.ts`, `payment-collection/store/replace-payment-session.spec.ts`, `payment-collection/store/update-payment-session.spec.ts`.

Total declarations found: **68**

---

## Cluster 1: Admin Payment Capture (3 declarations)

Route handler: `packages/medusa/src/api/admin/payments/[id]/capture/route.ts`
Workflow: `capturePaymentWorkflow`

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------|--------|
| 1 | payment/admin/payment.spec.ts | 107 | should capture an authorized payment | POST /admin/payments/:id/capture | none (undefined body) | `payment.id`, `payment.captured_at` (string), `payment.captures[0].id`, `payment.captures[0].amount` (100), `payment.captures[0].created_by` (adminUser.id), `payment.refunds` ([]), `payment.amount` (100) | 200 |
| 2 | payment/admin/payment.spec.ts | 134 | should throw if capture amount is greater than authorized amount | POST /admin/payments/:id/capture | `{ amount: 75 }` then second `{ amount: 75 }` | First: `payment.captured_at` null, `payment.captures[0].amount` 75, `payment.amount` 100. Second: error message "You cannot capture more than the authorized amount substracted by what is already captured." | 200 / error |
| 3 | payment/admin/payment.spec.ts | 172 | should return payment if payment is already fully captured | POST /admin/payments/:id/capture | none, then none again | Both return `payment.captured_at` string, `payment.captures[0].amount` 100, `payment.amount` 100 | 200 |

### Response shape -- capture
```json
{
  "payment": {
    "id": "pay_...",
    "captured_at": "ISO-8601" | null,
    "amount": 100,
    "captures": [{ "id": "cap_...", "amount": 100, "created_by": "user_..." }],
    "refunds": []
  }
}
```

---

## Cluster 2: Admin Payment Refund (21 declarations)

Route handler: `packages/medusa/src/api/admin/payments/[id]/refund/route.ts`
Workflow: `refundPaymentWorkflow`

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response / invariant | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------------------|--------|
| 4 | payment/admin/payment.spec.ts | 220 | should refund a captured payment | POST /admin/payments/:id/refund | `{ amount: 50, refund_reason_id, note: "Do not like it" }` | `payment.captured_at` string, `payment.captures[0].amount` 100, `payment.refunds[0].amount` 50, `payment.refunds[0].note` "Do not like it", `payment.refunds[0].refund_reason_id`, `payment.refunds[0].refund_reason.label` "test", `payment.refunds[0].refund_reason.code` "test" | 200 |
| 5 | payment/admin/payment.spec.ts | 279 | should forward a caller-supplied idempotency key to the provider | POST /admin/payments/:id/refund | `{ amount: 50, idempotency_key: "rma_42_refund" }` | Provider spy: `context.idempotency_key` === "rma_42_refund"; DB: refund.idempotency_key === "rma_42_refund" | 200 |
| 6 | payment/admin/payment.spec.ts | 314 | should not refund twice when the same idempotency key is replayed | POST /admin/payments/:id/refund | `{ amount: 50, idempotency_key: "rma_42_refund" }` x2 | Provider called once; `payment.refunds` length 1 | 200 |
| 7 | payment/admin/payment.spec.ts | 349 | should not duplicate the order bookkeeping when a refund is replayed | POST /admin/payments/:id/refund | `{ amount: 50, refund_reason_id, idempotency_key: "rma_42_refund" }` x2 | `order.credit_lines` length unchanged, `order.credit_line_total` unchanged, `order.summary.pending_difference` unchanged | 200 |
| 8 | payment/admin/payment.spec.ts | 405 | should finish the order bookkeeping when a retry follows a half-written refund | POST /admin/payments/:id/refund | `{ amount: 50, idempotency_key: "rma_42_refund" }` (first fails 500, retry same body) | First: 500, 0 transactions. Retry: 200, 1 transaction with amount -50, 1 refund | 500 then 200 |
| 9 | payment/admin/payment.spec.ts | 458 | should record a half-written refund at its own amount when a later refund finishes its bookkeeping | POST /admin/payments/:id/refund | First `{ amount: 25, idempotency_key: "rma_1_refund" }` (fails 500), then `{ amount: 10, idempotency_key: "rma_2_refund" }` | 2 transactions: rma_1_refund -> -25, rma_2_refund -> -10 | 500 then 200 |
| 10 | payment/admin/payment.spec.ts | 513 | should reject a replayed idempotency key used for a different amount | POST /admin/payments/:id/refund | First `{ amount: 50, idempotency_key: "rma_42_refund" }`, then `{ amount: 25, idempotency_key: "rma_42_refund" }` | Error 400 | 400 |
| 11 | payment/admin/payment.spec.ts | 539 | should reject an empty idempotency key | POST /admin/payments/:id/refund | `{ amount: 50, idempotency_key: "" }` | Error 400 | 400 |
| 12 | payment/admin/payment.spec.ts | 553 | should reject a refund with an amount of 0 | POST /admin/payments/:id/refund | `{ amount: 0 }` | Error 400 | 400 |
| 13 | payment/admin/payment.spec.ts | 573 | should reject a refund with a negative amount | POST /admin/payments/:id/refund | `{ amount: -50 }` | Error 400 | 400 |
| 14 | payment/admin/payment.spec.ts | 593 | should issue multiple refunds | POST /admin/payments/:id/refund | Two `{ amount: 25, refund_reason_id, note }` | `payment.currency_code` "usd", `payment.amount` 100, `payment.captures[0].amount` 100, two refunds each amount 25 | 200 |
| 15 | payment/admin/payment.spec.ts | 661 | should create credit lines if issuing a refund when outstanding amount >= 0 | POST /admin/payments/:id/refund | `{ amount: 50, refund_reason_id }` | `order.credit_line_total` 50, `order.credit_lines[0].reference` "Test", `order.credit_lines[0].reference_id` "test" | 200 |
| 16 | payment/admin/payment.spec.ts | 700 | should not refund the payment when the order has an active order change | POST /admin/payments/:id/refund | `{ amount: 50 }` (after creating order-edit) | Error 400, message "Order (id) already has an existing active order change"; provider not called; 0 refunds; 0 credit_lines | 400 |
| 17 | payment/admin/payment.spec.ts | 747 | should refund the payment and create a credit line once the order change is cancelled | POST /admin/payments/:id/refund | `{ amount: 50 }` (after create + delete order-edit) | 200; `order.credit_line_total` 50; 1 credit_line | 200 |
| 18 | payment/admin/payment.spec.ts | 778 | should not refund the payment when the order is canceled | POST /admin/payments/:id/refund | `{ amount: 50 }` (order status set to CANCELED) | Error 400, message "Order with id ... has been canceled."; provider not called; 0 refunds | 400 |
| 19 | payment/admin/payment.spec.ts | 825 | should roll back the credit line when the provider refund fails | POST /admin/payments/:id/refund | `{ amount: 50 }` (provider mock rejects) | Error 500; 0 refunds; 0 credit_lines; `order.summary.refunded_total` 0 | 500 |
| 20 | payment/admin/payment.spec.ts | 869 | should throw if the refund amount exceeds the payment amount | POST /admin/payments/:id/refund | First `{ amount: 50, refund_reason_id }`, then `{ amount: 5000, refund_reason_id }` | Error 400, message "You are not allowed to refund more than the captured amount"; credit_line_total stays 50 | 400 |
| 21 | payment/admin/payment.spec.ts | 936 | should allow refund slightly exceeding captured amount within currency epsilon | POST /admin/payments/:id/refund | Capture `{ amount: 87.957975 }`, then refund `{ amount: 87.96, refund_reason_id }` | 200; `payment.refunds[0].amount` 87.96 | 200 |
| 22 | payment/admin/payment.spec.ts | 977 | refundPaymentsWorkflow allows refund slightly exceeding captured amount within currency epsilon | workflow (refundPaymentsWorkflow) | Capture `{ amount: 87.957975 }`, then workflow `{ payment_id, amount: 87.96 }` | result contains payment with refund amount 87.96 | ok |
| 23 | payment/admin/payment.spec.ts | 1000 | refundPaymentsWorkflow rejects refund exceeding captured amount beyond currency epsilon | workflow (refundPaymentsWorkflow) | Capture `{ amount: 87.957975 }`, then workflow `{ payment_id, amount: 87.98 }` | Rejects with message containing "is trying to refund amount greater than the refundable amount" | error |
| 24 | payment/admin/payment.spec.ts | 1021 | refundPaymentsWorkflow should not record an order transaction for a refund the provider rejected | workflow (refundPaymentsWorkflow) | Workflow `{ payment_id, amount: 50 }` with provider mock rejecting | result []; 0 refunds; 0 transactions. Subsequent successful workflow: 1 transaction amount -50 | ok |

### Response shape -- refund
```json
{
  "payment": {
    "id": "pay_...",
    "captured_at": "ISO-8601",
    "amount": 100,
    "captures": [{ "id": "cap_...", "amount": 100 }],
    "refunds": [{
      "id": "ref_...",
      "amount": 50,
      "note": "Do not like it",
      "refund_reason_id": "refr_...",
      "refund_reason": { "label": "test", "code": "test" }
    }]
  }
}
```

---

## Cluster 3: Workflow Hooks (2 declarations)

| # | Spec file | Line | Declaration | Trigger | Asserted invariant |
|---|-----------|------|-------------|---------|-------------------|
| 25 | payment/admin/payment.spec.ts | 1089 | should run paymentCaptured with the captured payment and its order | capturePaymentWorkflow.hooks.paymentCaptured | `{ payment: { id }, order_id, amount: null }` |
| 26 | payment/admin/payment.spec.ts | 1107 | should run paymentRefunded and flag a replayed refund | refundPaymentWorkflow.hooks.paymentRefunded | First call: `{ payment: { id }, order_id, amount: 50, refund_reason: null, is_replay: false }`. Second (replay): same but `is_replay: true` |

---

## Cluster 4: Pending Authorization / Store Cart Complete (2 declarations)

Route handler: `packages/medusa/src/api/store/carts/[id]/complete/route.ts` (cart complete)

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------|--------|
| 27 | payment/store/pending-authorization.spec.ts | 206 | should create an order when payment returns pending_authorization | POST /store/carts/:id/complete | `{}` | `type` "order", `order.currency_code` "usd", `order.status` "pending"; `order.payment_status` "awaiting"; 0 payments; 1 payment_session with status "pending_authorization" | 200 |
| 28 | payment/store/pending-authorization.spec.ts | 257 | should return the same order on idempotent retry | POST /store/carts/:id/complete | `{}` twice | Both return `type` "order", same `order.id` | 200 |

---

## Cluster 5: Admin Order Payment Session Authorize (3 declarations)

Route handler: `packages/medusa/src/api/admin/orders/[id]/payment-sessions/authorize/route.ts`

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------|--------|
| 29 | payment/store/pending-authorization.spec.ts | 289 | should authorize a pending payment session when provider confirms payment | POST /admin/orders/:id/payment-sessions/authorize | `{ payment_session_id }` | `is_authorized` true, `order.payment_status` "authorized"; 1 payment on collection | 200 |
| 30 | payment/store/pending-authorization.spec.ts | 361 | should return still-pending status when provider has not received payment | POST /admin/orders/:id/payment-sessions/authorize | `{ payment_session_id }` | `is_authorized` false, `order.payment_status` "awaiting" | 200 |
| 31 | payment/store/pending-authorization.spec.ts | 423 | should not authorize a payment session that belongs to another order | POST /admin/orders/:id/payment-sessions/authorize | `{ payment_session_id }` (session from different order) | Error 400, message "Payment session ... does not belong to order ..."; original order stays "awaiting" with 0 payments | 400 |

### Response shape -- authorize
```json
{
  "is_authorized": true | false,
  "order": {
    "id": "ord_...",
    "payment_status": "authorized" | "awaiting"
  }
}
```

---

## Cluster 6: Payment Webhooks (5 declarations)

Route handler: `packages/medusa/src/api/hooks/payment/[provider]/route.ts`

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response / invariant | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------------------|--------|
| 32 | payment/store/pending-authorization.spec.ts | 514 | should reject webhooks for an unknown provider | POST /hooks/payment/unknown_provider | `{}` | Error 400 | 400 |
| 33 | payment/store/pending-authorization.spec.ts | 522 | should emit payment.webhook_failed with the webhook and the error when processing fails | POST /hooks/payment/:provider | `{ action: AUTHORIZED, session_id: "x" }` | 200; event bus emits WEBHOOK_FAILED with `{ provider, payload: { data, headers }, error: { name, message } }` | 200 |
| 34 | payment/store/pending-authorization.spec.ts | 591 | should authorize payment via webhook when order exists with pending_authorization | POST /hooks/payment/:provider | `{ action: AUTHORIZED, session_id, amount }` | 200; eventually `order.payment_status` "authorized", 1 payment, collection status "authorized" | 200 |
| 35 | payment/store/pending-authorization.spec.ts | 664 | should capture payment via webhook when order exists with pending_authorization and action is SUCCESSFUL | POST /hooks/payment/:provider | `{ action: SUCCESSFUL, session_id, amount }` | 200; eventually `order.payment_status` "captured", 1 payment with 1 capture, collection status "completed" | 200 |
| 36 | payment/store/pending-authorization.spec.ts | 737 | should not throw and should leave the order awaiting when a SUCCESSFUL webhook arrives while the provider still returns pending_authorization | processPaymentWorkflow (direct) | `{ action: SUCCESSFUL, data: { session_id, amount } }` | No errors; `order.payment_status` "awaiting"; 0 payments. After setting payment_received and retrying: eventually "captured" | ok |
| 37 | payment/store/pending-authorization.spec.ts | 821 | should NOT complete the cart on an intermediate (PENDING) webhook action when no order exists yet | POST /hooks/payment/:provider | `{ action: PENDING, session_id, amount }` | 200; cart.completed_at stays null after 8s wait | 200 |

---

## Cluster 7: Admin Payment Collection CRUD (1 declaration)

Route handler: `packages/medusa/src/api/admin/payment-collections/route.ts`

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------|--------|
| 38 | payment-collection/admin/payment-collection.spec.ts | 21 | lists payment collections | GET /admin/payment-collections | none | (empty test body -- TODO in upstream) | -- |

Note: Most of the payment-collection CRUD tests (get, update, authorize, delete) are commented out in the upstream spec.

---

## Cluster 8: Payment Session Creation (7 declarations)

Route handlers:
- Store: `packages/medusa/src/api/store/payment-collections/[id]/payment-sessions/route.ts`
- Admin: `packages/medusa/src/api/admin/payment-collections/[id]/payment-sessions/route.ts`

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------|--------|
| 39 | payment-collection/admin/payment-sessions.spec.ts | 98 | should create a session when the customer is a guest | POST /store/payment-collections/:id/payment-sessions | `{ provider_id: "pp_system_default" }` (called twice) | `payment_sessions` array with 1 entry: `currency_code` "usd", `provider_id` "pp_system_default", `status` "pending", `amount` 150 | 200 |
| 40 | payment-collection/admin/payment-sessions.spec.ts | 146 | should create a session when the customer is authenticated | POST /store/payment-collections/:id/payment-sessions | `{ provider_id: "pp_system_default" }` | Same as above | 200 |
| 41 | payment-collection/admin/payment-sessions.spec.ts | 188 | should return 404 when the payment collection does not exist (store) | POST /store/payment-collections/pay_col_does_not_exist/payment-sessions | `{ provider_id: "pp_system_default" }` | Error 404, `{ type: "not_found", message: "PaymentCollection id not found: pay_col_does_not_exist" }` | 404 |
| 42 | payment-collection/admin/payment-sessions.spec.ts | 214 | should create a payment session via the admin endpoint | POST /admin/payment-collections/:id/payment-sessions | `{ provider_id: "pp_system_default" }` | `payment_sessions[0]`: `provider_id` "pp_system_default", `status` "pending", `amount` 100 | 200 |
| 43 | payment-collection/admin/payment-sessions.spec.ts | 240 | should return 404 when the payment collection does not exist (admin) | POST /admin/payment-collections/pay_col_does_not_exist/payment-sessions | `{ provider_id: "pp_system_default" }` | Error 404, same shape | 404 |
| 44 | payment-collection/store/account-holder.spec.ts | 142 | reuses the account holder after a failed init instead of colliding on the unique index | POST /store/payment-collections/:id/payment-sessions | First `{ provider_id, data: { fail: true } }` (fails), then `{ provider_id }` (succeeds) | After failure: 1 account_holder with `provider_id`, `external_id` customer.id. After success: 1 session `status` "pending", `amount` 150; still 1 holder (same id) | error then 200 |
| 45 | payment-collection/store/account-holder.spec.ts | 195 | replaces an account holder the provider no longer has | POST /store/payment-collections/:id/payment-sessions | `{ provider_id }` (with stale account holder pre-created) | 1 session `status` "pending"; 1 account_holder with `id` matching stale, `external_id` customer.id | 200 |

---

## Cluster 9: Mark-as-Paid (5 declarations)

Route handler: `packages/medusa/src/api/admin/payment-collections/[id]/mark-as-paid/route.ts`

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------|--------|
| 46 | payment-collection/admin/mark-as-paid.spec.ts | 49 | records the captured payment under the system provider by default | POST /admin/payment-collections/:id/mark-as-paid | `{ order_id }` | `payment_collection.status` "completed"; `payments[0].provider_id` "pp_system_default", `payments[0].amount` 100, `payments[0].captured_at` truthy | 200 |
| 47 | payment-collection/admin/mark-as-paid.spec.ts | 72 | records the captured payment under the provider passed in provider_id | POST /admin/payment-collections/:id/mark-as-paid | `{ order_id, provider_id: "pp_system_default_2" }` | `payment_collection.status` "completed"; `payments[0].provider_id` "pp_system_default_2", `payments[0].amount` 100, `payments[0].captured_at` truthy | 200 |
| 48 | payment-collection/admin/mark-as-paid.spec.ts | 95 | records the acting admin user on the capture | POST /admin/payment-collections/:id/mark-as-paid | `{ order_id }` | `payment.captures[0].created_by` adminUser.id | 200 |
| 49 | payment-collection/admin/rbac.spec.ts | 71 | forbids marking a payment collection as paid without capture:create | POST /admin/payment-collections/:id/mark-as-paid | `{ order_id }` (user without capture:create role) | Error 403; 0 payments on collection | 403 |
| 50 | payment-collection/admin/rbac.spec.ts | 92 | marks a payment collection as paid with capture:create | POST /admin/payment-collections/:id/mark-as-paid | `{ order_id }` (user with capture:create role) | `payment_collection.status` "completed" | 200 |

---

## Cluster 10: Payment Session Region Validation (3 declarations)

Route handler: `packages/medusa/src/api/store/payment-collections/[id]/payment-sessions/route.ts` (with region check)

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------|--------|
| 51 | payment-collection/store/payment-session-region.spec.ts | 105 | creates a session when the provider is enabled in the cart's region | POST /store/payment-collections/:id/payment-sessions | `{ provider_id: "pp_system_default" }` | `payment_sessions[0].provider_id` "pp_system_default", `status` "pending" | 200 |
| 52 | payment-collection/store/payment-session-region.spec.ts | 124 | rejects a provider that is not enabled in the cart's region | POST /store/payment-collections/:id/payment-sessions | `{ provider_id: "pp_system_default" }` (region has no providers) | Error 400, message "Payment provider pp_system_default is not enabled in the cart's region {region_id}." | 400 |
| 53 | payment-collection/store/payment-session-region.spec.ts | 143 | rejects completing a cart whose session provider was disabled in its region | POST /store/carts/:id/complete | `{}` (provider removed from region after session created) | Error 400, same message pattern | 400 |

---

## Cluster 11: Replace Payment Session (9 declarations)

Route handler: `packages/medusa/src/api/store/payment-collections/[id]/payment-sessions/route.ts` (replace logic)

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response / invariant | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------------------|--------|
| 54 | payment-collection/store/replace-payment-session.spec.ts | 126 | rejects replacing a session with an authorized payment | POST /store/payment-collections/:id/payment-sessions | `{ provider_id }` (existing session authorized) | Error 400, message "Payment session with id: ... can't be replaced because it has an authorized or captured payment"; sessions unchanged | 400 |
| 55 | payment-collection/store/replace-payment-session.spec.ts | 147 | rejects replacing a session with a captured payment | POST /store/payment-collections/:id/payment-sessions | `{ provider_id }` (existing session captured) | Error 400 | 400 |
| 56 | payment-collection/store/replace-payment-session.spec.ts | 161 | rejects replacing a session with a partially refunded payment | POST /store/payment-collections/:id/payment-sessions | `{ provider_id }` (existing session partially refunded) | Error 400 | 400 |
| 57 | payment-collection/store/replace-payment-session.spec.ts | 178 | rejects replacing a session whose authorization is pending | POST /store/payment-collections/:id/payment-sessions | `{ provider_id: pendingAuthProviderId }` (session in pending_authorization) | Error 400, message "Payment session with id: ... can't be replaced because its status is pending_authorization" | 400 |
| 58 | payment-collection/store/replace-payment-session.spec.ts | 202 | rejects replacing a session the provider reports as already paid, and keeps it | POST /store/payment-collections/:id/payment-sessions | `{ provider_id: pendingAuthProviderId }` (session data has payment_received: true) | Error 400, `{ type: "not_allowed", code: "payment_session_already_paid" }`; sessions unchanged (still 1, same id) | 400 |
| 59 | payment-collection/store/replace-payment-session.spec.ts | 241 | replaces a session with a fully refunded payment | POST /store/payment-collections/:id/payment-sessions | `{ provider_id }` (existing session fully refunded) | `payment_sessions[0].id` !== old session id | 200 |
| 60 | payment-collection/store/replace-payment-session.spec.ts | 263 | replaces a session with a canceled payment | POST /store/payment-collections/:id/payment-sessions | `{ provider_id }` (existing payment canceled) | `payment_sessions[0].id` !== old session id | 200 |
| 61 | payment-collection/store/replace-payment-session.spec.ts | 280 | replaces a pending session | POST /store/payment-collections/:id/payment-sessions | `{ provider_id }` (existing session pending) | `payment_sessions[0].id` !== old session id | 200 |
| 62 | payment-collection/store/replace-payment-session.spec.ts | 300 | creates the session with the amount set while the cart was locked | POST /store/payment-collections/:id/payment-sessions | `{ provider_id }` (cart lock held, amount changed to 300 mid-wait) | `payment_sessions[0].amount` 300; subsequent cart update succeeds (200) | 200 |

---

## Cluster 12: Update Payment Session Client Data (6 declarations)

Route handler: `packages/medusa/src/api/store/payment-collections/[id]/payment-sessions/[session_id]/route.ts`

| # | Spec file | Line | Declaration | Method & Path | Request body | Asserted response | Status |
|---|-----------|------|-------------|---------------|-------------|-------------------|--------|
| 63 | payment-collection/store/update-payment-session.spec.ts | 110 | stores the client data under data.client | POST /store/payment-collections/:id/payment-sessions/:session_id | `{ client_data: { payment_method: { type: "scheme" } } }` | `payment_sessions[0].data.client.payment_method.type` "scheme"; session id, provider_id, status "pending", amount 150 preserved | 200 |
| 64 | payment-collection/store/update-payment-session.spec.ts | 134 | merges into the previous client data and clears properties set to null | POST /store/payment-collections/:id/payment-sessions/:session_id | First `{ client_data: { payment_method: { type: "scheme" }, browser_info: { language: "en-US" } } }`, then `{ client_data: { payment_method: null, details: { threeDSResult: "abc" } } }` | `data.client`: `{ payment_method: null, browser_info: { language: "en-US" }, details: { threeDSResult: "abc" } }` | 200 |
| 65 | payment-collection/store/update-payment-session.spec.ts | 169 | doesn't let the client overwrite data set by the provider | POST /store/payment-collections/:id/payment-sessions/:session_id | `{ client_data: { payment_received: true } }` | After authorize: payment null (pending_authorization); `session.data.client.payment_received` true; `session.data` does NOT have top-level `payment_received` | 200 |
| 66 | payment-collection/store/update-payment-session.spec.ts | 200 | rejects updating a session that is being authorized | POST /store/payment-collections/:id/payment-sessions/:session_id | `{ client_data: { payment_method: { type: "scheme" } } }` (session in pending_authorization) | Error 400, message "Payment session with id: ... can't be updated because its status is pending_authorization" | 400 |
| 67 | payment-collection/store/update-payment-session.spec.ts | 222 | rejects a session that belongs to another payment collection | POST /store/payment-collections/:other_id/payment-sessions/:session_id | `{ client_data: { payment_method: { type: "scheme" } } }` | Error 404, message "Payment session with id: ... was not found in payment collection ..." | 404 |
| 68 | payment-collection/store/update-payment-session.spec.ts | 241 | rejects a body with properties other than data | POST /store/payment-collections/:id/payment-sessions/:session_id | `{ client_data: {}, status: "authorized" }` | Error 400 | 400 |

---

## Response Shape Notes

### Payment object (Admin)
Returned by capture and refund routes. Key fields:
- `id` (string) -- payment ID
- `currency_code` (string) -- e.g. "usd"
- `amount` (number) -- authorized amount in major units (Medusa convention)
- `captured_at` (string | null) -- ISO-8601 when fully captured
- `captures` (array) -- each `{ id, amount, created_by?, currency?, created_at }`
- `refunds` (array) -- each `{ id, amount, note?, refund_reason_id?, refund_reason?: { label, code }, created_at }`

### Payment Collection object
Returned by create, mark-as-paid, and payment session routes. Key fields:
- `id` (string)
- `status` (string) -- "pending" | "authorized" | "completed"
- `order_id` (string) -- present on admin-created collections
- `amount` (number) -- total amount in major units
- `payment_sessions` (array) -- each `{ id, provider_id, status, amount, currency_code, data }`
- `payments` (array) -- present when authorized; each `{ id, provider_id, amount, captured_at }`
- `captured_amount` (number) -- present after mark-as-paid

### Authorize Order Payment Session response
```json
{
  "is_authorized": boolean,
  "order": { "id": "...", "payment_status": "authorized" | "awaiting", ... }
}
```

### Payment Session update response
Returns the full payment collection with updated `payment_sessions` array. Client data is stored under `data.client` (nested), never at the top level of `data`. Provider-set fields remain at the top level of `data`.

### Error shapes
- 400: `{ type: "invalid_data" | "not_allowed", message: "..." }` -- validation, business rule violations
- 403: RBAC denial (mark-as-paid without capture:create)
- 404: `{ type: "not_found", message: "PaymentCollection id not found: ..." }` or similar
- 500: Provider failure, bookkeeping failure

### Amount conventions
- Medusa uses **major units** (dollars, not cents) in all payment request/response bodies
- Amounts in capture and refund are optional; capture defaults to full authorized amount, refund defaults to remaining capturable amount
- Currency epsilon tolerance: refunds within 0.01 of the captured amount for USD are allowed

### Idempotency
- Refund accepts `idempotency_key` in the body
- Same key + same amount = replay (no new refund, no new bookkeeping)
- Same key + different amount = 400 error
- Empty idempotency key = 400 error
- Half-written refund (provider succeeds, bookkeeping fails): retry with same key completes the bookkeeping at the original amount

### Workflow hooks
- `capturePaymentWorkflow.hooks.paymentCaptured` fires with `{ payment, order_id, amount }`
- `refundPaymentWorkflow.hooks.paymentRefunded` fires with `{ payment, order_id, amount, refund_reason, is_replay }`
