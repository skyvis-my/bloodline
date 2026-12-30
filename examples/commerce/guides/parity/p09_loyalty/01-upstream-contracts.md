# p09 Loyalty upstream contracts

Source: Medusa 2.25.6 integration-tests/http/__tests__/loyalty/

## Admin gift cards (admin/gift-cards.spec.ts)

| Declaration | Method | Path | Status | Notes |
|---|---|---|---|---|
| List gift cards | GET | /admin/gift-cards | 200 | Returns array of gift_cards |
| Get gift card by id | GET | /admin/gift-cards/:id | 200 | Returns gift_card object |
| Get missing gift card | GET | /admin/gift-cards/:id | 404 | message: "GiftCard id not found: :id" |
| Create gift card | POST | /admin/gift-cards | 200 | Creates gift_card + anonymous store_credit_account |
| Duplicate code | POST | /admin/gift-cards | 400 | Same code rejected |
| Auto-generate code | POST | /admin/gift-cards | 200 | GIFT-XXXX-XXXX-XXXX-XXXX format (prefix + 4 sections of 4 chars) |
| Update gift card | POST | /admin/gift-cards/:id | 200 | Updates status, note |
| Update missing gift card | POST | /admin/gift-cards/:id | 404 | message: "GiftCard id not found: :id" |

Request body for create: `{ currency_code, value, code?, line_item_id?, reference?, reference_id? }`
Response includes: `{ id, code, currency_code, expires_at, line_item_id, status, value, store_credit_account? }`

## Admin store credit accounts (admin/store-credit-accounts.spec.ts)

| Declaration | Method | Path | Status | Notes |
|---|---|---|---|---|
| List accounts | GET | /admin/store-credit-accounts | 200 | Filter by customer_id, currency_code |
| Get account by id | GET | /admin/store-credit-accounts/:id | 200 | Returns store_credit_account |
| Get missing account | GET | /admin/store-credit-accounts/:id | 404 | message: "StoreCreditAccount id not found: :id" |
| Create account | POST | /admin/store-credit-accounts | 200 | Requires customer_id, currency_code |
| Duplicate constraint | POST | /admin/store-credit-accounts | 400 | Unique customer_id + currency_code |
| Missing required fields | POST | /admin/store-credit-accounts | 400 | message: "Invalid request: Field 'currency_code' is required" |
| Credit account | POST | /admin/store-credit-accounts/:id/credit | 200 | amount > 0, updates balance, credits, transactions |
| Negative credit amount | POST | /admin/store-credit-accounts/:id/credit | 400 | message: "Amount must be greater than 0" |
| Debit account | POST | /admin/store-credit-accounts/:id/debit | 200 | amount <= balance, updates balance, debits |
| Insufficient balance | POST | /admin/store-credit-accounts/:id/debit | 400 | message: "Insufficient balance" |
| Negative debit amount | POST | /admin/store-credit-accounts/:id/debit | 400 | message: "Amount must be greater than 0" |
| Missing account debit | POST | /admin/store-credit-accounts/:id/debit | 404 | Non-existent account |
| List transactions | GET | /admin/store-credit-accounts/:id/transactions | 200 | Returns { transactions, count, offset, limit } |

Transaction fields: `{ id (sc_trx_), amount, type (credit|debit), note, reference, reference_id }`

## Admin RBAC (admin/rbac.spec.ts)

| Declaration | Method | Path | Status | Notes |
|---|---|---|---|---|
| Forbid without loyalty policy | GET | /admin/gift-cards | 403 | Actor without gift_card:read |
| Forbid without loyalty policy | GET | /admin/store-credit-accounts | 403 | Actor without store_credit_account:read |
| Forbid without loyalty policy | POST | /admin/store-credit-accounts | 403 | Actor without store_credit_account:create |
| Forbid without loyalty policy | POST | /admin/store-credit-accounts/:id/credit | 403 | Actor without store_credit_account:update |
| Reader can list | GET | /admin/gift-cards | 200 | Role with gift_card:read |
| Reader can list | GET | /admin/store-credit-accounts | 200 | Role with store_credit_account:read |
| Reader cannot write | POST | /admin/store-credit-accounts | 403 | Role with only read policies |
| Super admin can create | POST | /admin/store-credit-accounts | 200 | Full admin role |

Policy keys: gift_card:read, gift_card:create, gift_card:update, store_credit_account:read, store_credit_account:create, store_credit_account:update

## Store carts gift cards (store/carts.spec.ts)

| Declaration | Method | Path | Status | Notes |
|---|---|---|---|---|
| Add gift card to cart | POST | /store/carts/:id/gift-cards | 200 | Creates credit_line, adds to gift_cards array |
| Add non-existent gift card | POST | /store/carts/:id/gift-cards | 400 | message: "Gift card (:code) not found" |
| Add second gift card | POST | /store/carts/:id/gift-cards | 200 | Multiple gift cards accumulate |
| No add when total is 0 | POST | /store/carts/:id/gift-cards | 200 | Gift card ignored, no new credit_line |
| Remove gift card from cart | DELETE | /store/carts/:id/gift-cards | 200 | Body: { code }, removes credit_line |
| Remove non-existent gift card | DELETE | /store/carts/:id/gift-cards | 400 | message: "Gift card (:code) not found in cart" |
| Hook rejection | POST | /store/carts/:id/gift-cards | 400 | validate hook throws NOT_ALLOWED |
| Hide purchase reference | GET | /store/carts/:id | 200 | gift_cards do not expose reference/reference_id |
| Refresh on line item change | POST | /store/carts/:id/line-items | 200 | Recalculates credit_line amounts |
| Complete cart debits accounts | POST | /store/carts/:id/complete | 200 | Debits anonymous store_credit_account |
| Payment auth failure restores | POST | /store/carts/:id/complete | 400 | Balance restored on payment failure |
| Completed cart rejects changes | POST/DELETE | /store/carts/:id/gift-cards | 400 | message: "Cart :id is already completed." |
| Concurrent remove during complete | DELETE | /store/carts/:id/gift-cards | 200 | Debits match order credit_lines |
| Multi gift card order | POST | /store/carts/:id/complete | 200 | Partial redemption across multiple cards |
| Gift card across 2 orders | POST | /store/carts/:id/complete | 200 | Balance carries between orders |
| Empty balance rejected | POST | /store/carts/:id/gift-cards | 400 | message: "Gift card (:code) has no balance" |
| Insufficient funds at complete | POST | /store/carts/:id/complete | 400 | message: "Insufficient balance" |
| Add store credits to cart | POST | /store/carts/:id/store-credits | 200 | Authenticated customer, replaces previous credit_line |
| Exceeds account balance | POST | /store/carts/:id/store-credits | 400 | message: "Amount is greater than the store credit account balance" |
| Wrong cart owner | POST | /store/carts/:id/store-credits | 400 | message: "Store credits can only be added to a cart that belongs to the authenticated customer" |
| Remove store credits (amount=0) | POST | /store/carts/:id/store-credits | 200 | Clears credit_lines |
| Cap at cart total | POST | /store/carts/:id/complete | 200 | Credit capped to original_total |
| Region change removes foreign currency GC | POST | /store/carts/:id | 200 | Gift cards in different currency removed |
| Region change removes foreign currency SC | POST | /store/carts/:id | 200 | Store credits in different currency removed |

## Store gift cards (store/gift-cards.spec.ts)

| Declaration | Method | Path | Status | Notes |
|---|---|---|---|---|
| Get gift card by code | GET | /store/gift-cards/:code | 200 | Returns gift_card with store_credit_account |
| Hide purchase reference | GET | /store/gift-cards/:code | 200 | reference and reference_id not exposed |
| Invalid code | GET | /store/gift-cards/:code | 404 | message: "Gift card not found" |

## Store orders credit lines (store/orders.spec.ts)

| Declaration | Method | Path | Status | Notes |
|---|---|---|---|---|
| Refund to guest rejected | POST | /admin/orders/:id/credit-lines | 400 | message: "Store credit refunds can only be issued to registered customers" |
| Refund creates account | POST | /admin/orders/:id/credit-lines | 200 | Creates store_credit_account for customer, negative amount |
| Multiple refunds accumulate | POST | /admin/orders/:id/credit-lines | 200 | Credits accumulate on same account |

Request body: `{ amount (negative), reference, reference_id }`

## Store store credit accounts (store/store-credit-accounts.spec.ts)

| Declaration | Method | Path | Status | Notes |
|---|---|---|---|---|
| List customer accounts | GET | /store/store-credit-accounts | 200 | Filtered by currency_code, returns only caller's accounts |
| Unauthenticated list | GET | /store/store-credit-accounts | 401 | message: "Unauthorized" |
| Get specific account | GET | /store/store-credit-accounts/:id | 200 | Returns account for caller |
| Unauthenticated get | GET | /store/store-credit-accounts/:id | 401 | message: "Unauthorized" |
| Claim anonymous account | POST | /store/store-credit-accounts/claim | 200 | Transfers balance from anonymous to customer account |

Claim request body: `{ code }`
Anonymous account after claim: balance=0, debits=original_balance, customer_id=null
Customer account after claim: balance=original_balance, credits=original_balance, customer_id=caller
