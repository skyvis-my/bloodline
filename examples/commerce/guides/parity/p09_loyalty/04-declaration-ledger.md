# p09 Loyalty declaration ledger

64 upstream declarations across 7 spec files. 0 COVERED, 8 PARTIAL, 56 MISSING.

Native routes that address loyalty: GET /store/store-credit-accounts (CREDIT_LIST -> shop.credit_list), POST /admin/store-credit-accounts (CREDIT_ISSUE -> shop.credit_issue), POST /admin/orders/{id}/credit-lines (OrderopsCreditLine -> shop.api_orderops_credit_line). All other loyalty routes are absent from admin/operations.blood. The p09_sql_writes.sql tables and functions exist in the shop schema but have no HTTP dispatch.

| # | Spec file and line | Declaration | Method and path | Status | Evidence file and line | What is still required |
|---|---|---|---|---|---|---|
| 1 | admin/gift-cards.spec.ts:54 | List all gift cards | GET /admin/gift-cards | MISSING | no route in admin/operations.blood | Register GiftcardList route, implement shop.p09_giftcard_list SQL, wire dispatch |
| 2 | admin/gift-cards.spec.ts:64 | Get gift card by id | GET /admin/gift-cards/:id | MISSING | no route in admin/operations.blood | Register GiftcardGet route, implement shop.p09_giftcard_get SQL, wire dispatch |
| 3 | admin/gift-cards.spec.ts:79 | Gift card not found | GET /admin/gift-cards/:id 404 | MISSING | no route in admin/operations.blood | Same as #2 plus Medusa-shaped not-found error |
| 4 | admin/gift-cards.spec.ts:92 | Create gift card | POST /admin/gift-cards | MISSING | p09_sql_writes.sql:239 shop.p09_giftcard_create exists but no route | Register GiftcardCreate route, wire dispatch to shop.p09_giftcard_create |
| 5 | admin/gift-cards.spec.ts:100 | Create gift card with anonymous SCA | POST /admin/gift-cards | MISSING | p09_sql_writes.sql:283 creates SCA but no route | Same as #4; verify SCA appears in response |
| 6 | admin/gift-cards.spec.ts:133 | Duplicate code rejected | POST /admin/gift-cards 400 | MISSING | p09_sql_writes.sql:268 checks duplicate but no route | Register route; verify 400 with Medusa error shape |
| 7 | admin/gift-cards.spec.ts:143 | Auto-generate GIFT code | POST /admin/gift-cards | MISSING | p09_sql_writes.sql:65 shop.p09_giftcard_code exists but no route | Register route; verify GIFT-XXXX-XXXX-XXXX-XXXX format |
| 8 | admin/gift-cards.spec.ts:160 | Update gift card | POST /admin/gift-cards/:id | MISSING | p09_sql_writes.sql:327 shop.p09_giftcard_update exists but no route | Register GiftcardUpdate route, wire dispatch |
| 9 | admin/gift-cards.spec.ts:184 | Update missing gift card | POST /admin/gift-cards/:id 404 | MISSING | no route in admin/operations.blood | Same as #8 plus not-found error |
| 10 | admin/gift-cards.spec.ts:204 | Full workflow gift card + SCA | POST /admin/gift-cards | MISSING | p09_sql_writes.sql:239 creates both but no route | End-to-end HTTP test through registered route |
| 11 | admin/gift-cards.spec.ts:220 | Auto-generate default format | POST /admin/gift-cards | MISSING | p09_sql_writes.sql:65 generates code but no route | Verify format via HTTP |
| 12 | admin/gift-cards.spec.ts:233 | Auto-generate configured prefix | POST /admin/gift-cards | MISSING | no plugin options support | Plugin options for prefix/sections not implemented |
| 13 | admin/store-credit-accounts.spec.ts:69 | List all store credit accounts | GET /admin/store-credit-accounts | MISSING | no GET route; p09_credit_admin_list in p09_sql_reads.sql:34 not wired | Register ScaList route, wire dispatch |
| 14 | admin/store-credit-accounts.spec.ts:114 | Get SCA by id | GET /admin/store-credit-accounts/:id | MISSING | no route; p09_credit_admin_get in p09_sql_reads.sql:89 not wired | Register ScaGet route, wire dispatch |
| 15 | admin/store-credit-accounts.spec.ts:135 | SCA not found | GET /admin/store-credit-accounts/:id 404 | MISSING | no route | Register route; verify Medusa not-found shape |
| 16 | admin/store-credit-accounts.spec.ts:148 | Create SCA | POST /admin/store-credit-accounts | PARTIAL | admin/operations.blood:1056 CREDIT_ISSUE -> shop.credit_issue in native/sql/71_credit.sql:11 | Route exists but shape differs: credit_issue requires subject+amount+currency=usd, not customer_id+currency_code. Response uses credit_account not store_credit_account |
| 17 | admin/store-credit-accounts.spec.ts:165 | Unique customer_id+currency | POST /admin/store-credit-accounts 400 | MISSING | shop.credit_issue does not enforce uniqueness | Implement unique constraint check in handler |
| 18 | admin/store-credit-accounts.spec.ts:179 | Missing required fields | POST /admin/store-credit-accounts 400 | PARTIAL | native/sql/71_credit.sql:20 rejects bad input | Error message differs: native rejects currency!=usd, upstream requires currency_code field |
| 19 | admin/store-credit-accounts.spec.ts:192 | Credit SCA | POST /admin/store-credit-accounts/:id/credit | MISSING | no /credit subroute | Register ScaCredit route, wire to shop.p09_sca_credit |
| 20 | admin/store-credit-accounts.spec.ts:278 | List SCA transactions | GET /admin/store-credit-accounts/:id/transactions | MISSING | no /transactions subroute | Register ScaTransactions route, implement SQL read |
| 21 | admin/store-credit-accounts.spec.ts:330 | Negative credit rejected | POST /admin/store-credit-accounts/:id/credit 400 | MISSING | no /credit subroute | Register route; verify error message |
| 22 | admin/store-credit-accounts.spec.ts:373 | Debit SCA | POST /admin/store-credit-accounts/:id/debit | MISSING | no /debit subroute; shop.p09_sca_debit in p09_sql_writes.sql:194 exists but not wired | Register ScaDebit route, wire dispatch |
| 23 | admin/store-credit-accounts.spec.ts:402 | Insufficient balance | POST /admin/store-credit-accounts/:id/debit 400 | MISSING | no /debit subroute | Register route; verify error message |
| 24 | admin/store-credit-accounts.spec.ts:417 | Negative debit rejected | POST /admin/store-credit-accounts/:id/debit 400 | MISSING | no /debit subroute | Register route; verify error message |
| 25 | admin/store-credit-accounts.spec.ts:432 | Debit missing account | POST /admin/store-credit-accounts/:id/debit 404 | MISSING | no /debit subroute | Register route; verify 404 |
| 26 | admin/rbac.spec.ts:71 | Create loyalty policies | setup | MISSING | no policy registration in native | Register gift_card:* and store_credit_account:* policy keys |
| 27 | admin/rbac.spec.ts:83 | Forbid without loyalty policies | various 403 | PARTIAL | admin routes deny shoppers by default (admin/operations.blood uses .Admin policy) | Denial works but not via loyalty-specific policy keys; colleague/reader roles not tested |
| 28 | admin/rbac.spec.ts:107 | Reader can list not write | GET 200, POST 403 | MISSING | no fine-grained loyalty policies | Implement read-only role support for gift_card:read and store_credit_account:read |
| 29 | admin/rbac.spec.ts:130 | Super admin can create | POST /admin/store-credit-accounts 200 | PARTIAL | admin/operations.blood:1056 CREDIT_ISSUE allows admin | Works for admin but via credit_issue shape, not Medusa SCA shape |
| 30 | store/carts.spec.ts:127 | Add gift card to cart | POST /store/carts/:id/gift-cards | MISSING | no route in admin/operations.blood | Register StoreCartGiftcardsAdd route, implement cart credit_line logic |
| 31 | store/carts.spec.ts:238 | Add non-existent gift card | POST /store/carts/:id/gift-cards 400 | MISSING | no route | Register route; verify error message |
| 32 | store/carts.spec.ts:274 | Hook runs with cart and gift cards | POST /store/carts/:id/gift-cards | MISSING | no hook system for gift cards | Implement validate hook for gift card application |
| 33 | store/carts.spec.ts:290 | Hook rejection | POST /store/carts/:id/gift-cards 400 | MISSING | no hook system | Implement hook NOT_ALLOWED rejection |
| 34 | store/carts.spec.ts:317 | Hide purchase reference on cart | GET /store/carts/:id | MISSING | native/sql/20_cart.sql:80 credit_lines hardcoded empty | Cart response must include gift_cards without reference/reference_id |
| 35 | store/carts.spec.ts:387 | Remove gift card from cart | DELETE /store/carts/:id/gift-cards | MISSING | no route | Register StoreCartGiftcardsRemove route |
| 36 | store/carts.spec.ts:443 | Remove non-existent gift card | DELETE /store/carts/:id/gift-cards 400 | MISSING | no route | Verify error message |
| 37 | store/carts.spec.ts:491 | Refresh gift cards on line item change | POST /store/carts/:id/line-items | MISSING | native/sql/20_cart.sql:80 credit_lines hardcoded empty | Recalculate credit_line amounts when line items change |
| 38 | store/carts.spec.ts:597 | Complete cart debits accounts | POST /store/carts/:id/complete | MISSING | no debit logic in cart completion | Implement SCA debit during cart completion |
| 39 | store/carts.spec.ts:686 | Payment failure restores balance | POST /store/carts/:id/complete 400 | MISSING | no compensation logic | Implement balance restoration on payment auth failure |
| 40 | store/carts.spec.ts:757 | Completed cart rejects changes | POST/DELETE /store/carts/:id/gift-cards 400 | MISSING | no route | Verify completed cart immutability for gift cards |
| 41 | store/carts.spec.ts:810 | Concurrent remove during complete | DELETE /store/carts/:id/gift-cards | MISSING | no concurrent handling | Implement serialization for remove-during-complete |
| 42 | store/carts.spec.ts:854 | Multiple gift cards on order | POST /store/carts/:id/complete | MISSING | no multi-gift-card support | Implement partial redemption across multiple cards |
| 43 | store/carts.spec.ts:994 | Gift card across 2 orders | POST /store/carts/:id/complete | MISSING | no cross-order balance tracking | Implement balance carry between orders |
| 44 | store/carts.spec.ts:1204 | Insufficient funds at add | POST /store/carts/:id/gift-cards 400 | MISSING | no route | Verify empty balance rejection |
| 45 | store/carts.spec.ts:1287 | Add non-existent gift card (store credits section) | POST /store/carts/:id/store-credits 400 | MISSING | no route | Register StoreCartStorecreditsAdd route |
| 46 | store/carts.spec.ts:1356 | Add store credits to cart | POST /store/carts/:id/store-credits | MISSING | no route | Implement authenticated store credit application |
| 47 | store/carts.spec.ts:1471 | Exceeds account balance | POST /store/carts/:id/store-credits 400 | MISSING | no route | Verify balance check |
| 48 | store/carts.spec.ts:1499 | Wrong cart owner | POST /store/carts/:id/store-credits 400 | MISSING | no route | Verify ownership check |
| 49 | store/carts.spec.ts:1546 | Remove store credits (amount=0) | POST /store/carts/:id/store-credits | MISSING | no route | Implement zero-amount clearing |
| 50 | store/carts.spec.ts:1585 | Cap at cart total | POST /store/carts/:id/complete | MISSING | no capping logic | Implement credit capping at original_total |
| 51 | store/carts.spec.ts:1656 | Store credits across 2 orders | POST /store/carts/:id/complete | MISSING | no cross-order persistence | Implement persistent store credit usage |
| 52 | store/carts.spec.ts:1898 | Region change removes foreign currency GC | POST /store/carts/:id | MISSING | no currency cleanup logic | Implement gift card removal on region change |
| 53 | store/carts.spec.ts:1947 | Region change removes foreign currency SC | POST /store/carts/:id | MISSING | no currency cleanup logic | Implement store credit removal on region change |
| 54 | store/carts.spec.ts:1998 | No tax lines for gift card items | POST /store/carts/:id/line-items | MISSING | no gift card tax exemption | Implement is_giftcard tax exemption |
| 55 | store/gift-cards.spec.ts:40 | Get gift card by code | GET /store/gift-cards/:code | MISSING | no route | Register StoreGiftcardGet route, implement lookup by code |
| 56 | store/gift-cards.spec.ts:59 | Hide purchase reference | GET /store/gift-cards/:code | MISSING | no route | Strip reference/reference_id from response |
| 57 | store/gift-cards.spec.ts:84 | Invalid code not found | GET /store/gift-cards/:code 404 | MISSING | no route | Verify "Gift card not found" error |
| 58 | store/orders.spec.ts:166 | Refund to guest rejected | POST /admin/orders/:id/credit-lines 400 | PARTIAL | admin/operations.blood:318 OrderopsCreditLine exists | Route exists but does not check for registered customer; no guest rejection |
| 59 | store/orders.spec.ts:260 | Refund creates SCA | POST /admin/orders/:id/credit-lines | PARTIAL | admin/operations.blood:318 OrderopsCreditLine creates credit lines | Creates order credit lines but does not auto-create or credit customer SCA |
| 60 | store/store-credit-accounts.spec.ts:59 | List customer accounts | GET /store/store-credit-accounts | PARTIAL | admin/operations.blood:1034 CREDIT_LIST -> shop.credit_list in native/sql/71_credit.sql:3 | Route exists but response uses credit_accounts/subject instead of store_credit_accounts/customer_id |
| 61 | store/store-credit-accounts.spec.ts:91 | Unauthenticated list | GET /store/store-credit-accounts 401 | PARTIAL | admin/operations.blood:1034 uses .Authenticated policy | Returns 403 for unknown, upstream expects 401 with "Unauthorized" |
| 62 | store/store-credit-accounts.spec.ts:110 | Get specific account | GET /store/store-credit-accounts/:id | MISSING | no route | Register StoreStorecreditaccountsGet route |
| 63 | store/store-credit-accounts.spec.ts:140 | Unauthenticated get | GET /store/store-credit-accounts/:id 401 | MISSING | no route | Register route; verify 401 |
| 64 | store/store-credit-accounts.spec.ts:159 | Claim anonymous account | POST /store/store-credit-accounts/claim | MISSING | no route | Register StoreStorecreditaccountsClaim route, implement claim transfer |

## Summary

- COVERED: 0
- PARTIAL: 8 (rows 16, 18, 27, 29, 58, 59, 60, 61)
- MISSING: 56

Note: rows 58 and 59 share a route (OrderopsCreditLine) that exists but lacks the loyalty-specific behavior. Row 60 and 61 share CREDIT_LIST which exists but uses a different response shape.

## Top blockers to full parity

1. **Route registration** (blocks 40+ declarations): The p09 SQL functions for gift card CRUD, SCA CRUD, transactions, cart operations, and store lookups exist but have no HTTP dispatch. PATCHES.md proposes the route additions to admin/operations.blood and admin/routes.blood. The serial integrator must apply these before any loyalty check can pass.

2. **Gift card read-path SQL** (blocks 5 declarations): No shop.p09_giftcard_list or shop.p09_giftcard_get functions exist. The writes file creates the table but the reads file only covers store credit accounts from customer.metadata. Need new SQL functions querying shop.p09_gift_card.

3. **SCA read-path SQL for p09 tables** (blocks 3 declarations): The p09_sql_reads.sql functions project from customer.metadata->'credit', not from the new shop.p09_store_credit_account table. Need parallel read functions for the p09 tables.

4. **Transaction listing SQL** (blocks 1 declaration): No shop.p09_sca_transactions function exists. The transaction table exists (shop.p09_store_credit_transaction) but has no read projection.

5. **Cart credit_line integration** (blocks 20 declarations): Cart credit_lines are hardcoded empty in native/sql/20_cart.sql:80. Implementing gift card and store credit application to carts requires modifying the cart SQL and completion workflow, which is outside p09 file ownership.

6. **Cart completion debit logic** (blocks 8 declarations): Cart completion does not debit SCAs or handle payment failure compensation. This requires changes to the cart completion workflow.

7. **Anonymous SCA claim** (blocks 1 declaration): No claim route or transfer logic exists.

8. **Order refund to SCA** (blocks 2 declarations): The existing OrderopsCreditLine route does not auto-create or credit customer SCAs for negative credit lines.

9. **RBAC policy registration** (blocks 3 declarations): No gift_card:* or store_credit_account:* policy keys are registered in the native RBAC system.
