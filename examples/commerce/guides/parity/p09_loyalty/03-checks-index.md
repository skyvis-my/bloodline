# p09 Loyalty checks index

## Entry functions

| Function | File | Purpose |
|---|---|---|
| `p09_study()` | native/admin/p09_loyalty/study.blood | Orchestrates all lane checks |
| `p09_smoke()` | (to be added) | Basic smoke tests for loyalty endpoints |
| `p09_sql_wires()` | (to be added) | SQL wiring verification |
| `p09_write_checks()` | native/admin/p09_loyalty/p09_write_checks.blood | Write path and lifecycle checks |

## Write checks coverage (p09_write_checks.blood)

### Admin gift cards
- `p09_admin_gift_card_create()` - Auto-generate GIFT-XXXX-XXXX-XXXX-XXXX code format
- `p09_admin_gift_card_duplicate()` - Duplicate code returns 400
- `p09_admin_gift_card_get()` - Retrieve by ID
- `p09_admin_gift_card_missing()` - Missing ID returns 404
- `p09_admin_gift_card_update()` - Update status and note
- `p09_admin_gift_cards_list()` - List all gift cards

### Admin store credit accounts
- `p09_admin_sca_create()` - Create with customer_id + currency_code, sc_acc_ prefix
- `p09_admin_sca_unique()` - Unique constraint on customer_id + currency_code
- `p09_admin_sca_missing_fields()` - Required field validation
- `p09_admin_sca_credit()` - Credit operation with balance tracking
- `p09_admin_sca_negative_credit()` - Negative amount rejected
- `p09_admin_sca_debit()` - Debit operation with balance check
- `p09_admin_sca_insufficient()` - Insufficient balance rejected
- `p09_admin_sca_negative_debit()` - Negative debit rejected
- `p09_admin_sca_missing()` - Missing account returns 404
- `p09_admin_sca_list()` - List all accounts

### Denial cases
- `p09_deny_anonymous_gift_cards()` - Anonymous gets 401
- `p09_deny_anonymous_sca()` - Anonymous gets 401
- `p09_deny_shopper_gift_cards()` - Shopper gets 403
- `p09_deny_shopper_sca()` - Shopper gets 403
- `p09_deny_cross_tenant_gift_cards()` - Cross-tenant isolation

### Store operations
- `p09_store_cart_add_gift_card()` - Add gift card to cart creates credit_line
- `p09_store_cart_missing_gift_card()` - Non-existent code returns 400
- `p09_store_cart_remove_gift_card()` - Remove gift card from cart
- `p09_store_get_gift_card()` - Lookup by code
- `p09_store_get_missing_gift_card()` - Invalid code returns 404
- `p09_store_sca_unauth_list()` - Unauthenticated list returns 401
- `p09_store_sca_unauth_get()` - Unauthenticated get returns 401

## Upstream declarations exercised

From admin/gift-cards.spec.ts: 8 declarations (list, get, get-missing, create, duplicate, auto-generate, update, update-missing)
From admin/store-credit-accounts.spec.ts: 12 declarations (list, get, get-missing, create, unique, missing-fields, credit, negative-credit, debit, insufficient, negative-debit, transactions-list)
From admin/rbac.spec.ts: 5 denial declarations (forbid without policy x4, reader-can-list, reader-cannot-write)
From store/carts.spec.ts: 10 declarations (add-gc, missing-gc, remove-gc, hook-rejection, hide-reference, complete-debits, auth-failure-restores, completed-rejects, multi-gc-order, gc-across-orders, add-sc, exceeds-balance, wrong-owner, remove-sc, cap-at-total, region-change)
From store/gift-cards.spec.ts: 3 declarations (get-by-code, hide-reference, invalid-code)
From store/orders.spec.ts: 2 declarations (refund-to-guest-rejected, refund-creates-account)
From store/store-credit-accounts.spec.ts: 5 declarations (list, unauth-list, get, unauth-get, claim)

Total upstream declarations: ~64
Declarations covered by write checks: 27 direct HTTP assertions across admin and store paths
