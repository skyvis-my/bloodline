# p09 Loyalty native audit

## Existing SQL (native/sql/71_credit.sql)

The pinned core provides `shop.credit_list` and `shop.credit_issue` for the storefront's USD grant balance stored in customer metadata. This is a simplified implementation that:
- Lists credit accounts per tenant/subject from customer.metadata->'credit'
- Issues credit grants with balance tracking, capped at 1B minor units
- Does NOT implement the full Medusa loyalty schema (gift_card table, store_credit_account table, sc_trx_ transactions)

Missing from 71_credit.sql:
- gift_card table with code, value, currency_code, status, expires_at, line_item_id, reference, reference_id
- store_credit_account table with id (sc_acc_), customer_id, currency_code, balance, credits, debits, code, metadata
- store_credit_transaction table with id (sc_trx_), account_id, amount, type, note, reference, reference_id
- Anonymous account creation on gift card redemption
- Credit/debit operations with transaction journaling
- Account claim transfer logic

## Existing HTTP support (native/http/support.blood)

`native_credit_scope()` checks:
- Alice sees her own credit account with both grants
- Bob, other see no accounts (tenant isolation)
- Unknown actor gets 403

This verifies the existing simplified credit_list endpoint but does not cover:
- Gift card CRUD
- Store credit account CRUD
- Credit/debit operations
- Cart gift card/store credit operations
- Order credit-line refunds
- Account claiming

## Route inventory (admin/operations.blood)

Registered operations:
- Operation 34: GET /store/store-credit-accounts (CREDIT_LIST) - Standard(.CreditList), Authenticated
- Operation 145: POST /admin/store-credit-accounts (CREDIT_ISSUE) - Standard(.CreditIssue), Admin, Body Required

Missing routes not yet registered:
- GET /admin/gift-cards
- GET /admin/gift-cards/:id
- POST /admin/gift-cards
- POST /admin/gift-cards/:id
- GET /admin/store-credit-accounts/:id
- POST /admin/store-credit-accounts/:id/credit
- POST /admin/store-credit-accounts/:id/debit
- GET /admin/store-credit-accounts/:id/transactions
- POST /store/carts/:id/gift-cards
- DELETE /store/carts/:id/gift-cards
- POST /store/carts/:id/store-credits
- GET /store/gift-cards/:code
- POST /admin/orders/:id/credit-lines
- GET /store/store-credit-accounts
- GET /store/store-credit-accounts/:id
- POST /store/store-credit-accounts/claim

## Gap summary

The native implementation has a minimal credit grant system but lacks the full Medusa loyalty module surface:
1. No gift_card entity or admin CRUD
2. No store_credit_account entity beyond customer metadata
3. No transaction journaling (sc_trx_)
4. No cart integration for gift cards or store credits
5. No order credit-line refund path
6. No anonymous account claiming
7. No RBAC policies for loyalty resources
