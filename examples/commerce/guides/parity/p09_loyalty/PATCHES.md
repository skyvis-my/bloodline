# p09 Loyalty - Consolidated Shared File Patches

Ordered, deduplicated set of edits for the serial integrator. Apply in sequence.

---

## Phase 0: Bug fixes in p09_loyalty SQL files (must apply before anything else)

These are defects in the p09 SQL files that would prevent installation or cause runtime failures.

### 0a. Fix shop.reject arity in p09_sql_writes.sql

`shop.reject()` accepts exactly 1 argument (the status code). Calls like `shop.reject(400, 'invalid_data', 'message')` will fail. Replace with `shop.api_error(status, kind, detail)` which accepts 3 arguments and formats the Medusa error shape.

Affected lines in `p09_sql_writes.sql`:
- Line 121: `PERFORM shop.reject(400, 'invalid_data', 'Field ''currency_code'' is required')` -> `PERFORM shop.api_error(400, 'invalid_data', 'Field ''currency_code'' is required')`
- Line 166: `PERFORM shop.reject(400, 'invalid_data', 'Amount must be greater than 0')` -> `PERFORM shop.api_error(400, 'invalid_data', 'Amount must be greater than 0')`
- Line 169: same pattern
- Line 205: same pattern
- Line 208: same pattern
- Line 217: `PERFORM shop.reject(400, 'invalid_data', 'Insufficient balance')` -> `PERFORM shop.api_error(400, 'invalid_data', 'Insufficient balance')`

### 0b. Fix shop.reject arity in p09_sql_validate.sql

Same issue. Many calls use `shop.reject(400)` which is correct (1 arg), but some use `RAISE EXCEPTION USING ERRCODE = 'BC400'` directly which bypasses the error formatting. These should use `shop.api_error(400, 'invalid_data', message)` for Medusa-shaped responses.

### 0c. Add deleted_at columns to p09 tables

The p09_sql_writes.sql tables (`p09_store_credit_account`, `p09_store_credit_transaction`, `p09_gift_card`) lack `deleted_at` columns, but the write functions filter on `deleted_at IS NULL` (e.g., line 84, 268, 339, 376, 396). Either:
- Add `deleted_at timestamptz` to each table, OR
- Remove the `deleted_at IS NULL` filters from the functions.

Recommendation: add the column to match Medusa soft-delete convention.

### 0d. Resolve function name conflicts

`shop.p09_validate_amount` is defined in both:
- `p09_sql_validate.sql:149` as `(amount_val jsonb, operation text) -> bigint`
- `p09_sql_policy.sql:165` as `(amount bigint, max_amount bigint) -> void`

PostgreSQL allows overloading by argument types, but the semantics differ. Rename the policy version to `p09_enforce_amount` to avoid confusion.

Three code-generation functions exist with overlapping purpose:
- `p09_giftcard_code` in p09_sql_writes.sql:65
- `p09_generate_gift_card_code` in p09_sql_policy.sql:75
- `p09_gift_card_generate_code` in p09_sql_validate.sql:57

Consolidate to one canonical function. Recommend keeping `p09_giftcard_code` from writes.sql and removing the other two.

### 0e. Align read-path SQL with write-path tables

`p09_sql_reads.sql` projects from `customer.metadata->'credit'` (the native model). `p09_sql_writes.sql` creates dedicated tables (`shop.p09_store_credit_account`). These are disconnected. Either:
- Rewrite reads to query the p09 tables, OR
- Add parallel read functions for the p09 tables (e.g., `p09_sca_admin_list`, `p09_sca_admin_get`).

Recommendation: add parallel reads for p09 tables since the metadata-based reads serve the existing CREDIT_LIST route.

---

## Phase 1: admin/operations.blood

### 1a. Add admin operation enum variants

**Anchor:** After `CreditIssue,` (line ~107 in the enum block)
**Add:**
```blood
    GiftcardList, GiftcardCreate, GiftcardGet, GiftcardUpdate, GiftcardDelete,
    ScaList, ScaCreate, ScaGet, ScaCredit, ScaDebit, ScaTransactions, ScaDelete,
```

### 1b. Add storefront operation enum variants

**Anchor:** After `CreditList,` (line ~105 in the enum block)
**Add:**
```blood
    StoreGiftcardGet, StoreCartGiftcardsAdd, StoreCartGiftcardsRemove,
    StoreCartStorecreditsAdd, StoreStorecreditaccountsList, StoreStorecreditaccountsGet,
    StoreStorecreditaccountsClaim,
```

### 1c. Add admin route definitions

**Anchor:** After the `.CreditIssue` route definition (line ~1057)
**Add:**
```blood
        .GiftcardList => get(GIFTCARD_LIST, "/admin/gift-cards",
            .Extended(.Giftcard), .Admin, .Empty),
        .GiftcardCreate => post(GIFTCARD_CREATE, "/admin/gift-cards",
            .Extended(.Giftcard), .Admin, .Body, .Required),
        .GiftcardGet => get(GIFTCARD_GET, "/admin/gift-cards/{id}",
            .Extended(.Giftcard), .Admin, .Empty),
        .GiftcardUpdate => post(GIFTCARD_UPDATE, "/admin/gift-cards/{id}",
            .Extended(.Giftcard), .Admin, .Body, .Optional),
        .GiftcardDelete => delete(GIFTCARD_DELETE, "/admin/gift-cards/{id}",
            .Extended(.Giftcard), .Admin, .Empty),
        .ScaList => get(SCA_LIST, "/admin/store-credit-accounts",
            .Extended(.Sca), .Admin, .Query),
        .ScaCreate => post(SCA_CREATE, "/admin/store-credit-accounts",
            .Extended(.Sca), .Admin, .Body, .Required),
        .ScaGet => get(SCA_GET, "/admin/store-credit-accounts/{id}",
            .Extended(.Sca), .Admin, .Empty),
        .ScaCredit => post(SCA_CREDIT, "/admin/store-credit-accounts/{id}/credit",
            .Extended(.Sca), .Admin, .Body, .Required),
        .ScaDebit => post(SCA_DEBIT, "/admin/store-credit-accounts/{id}/debit",
            .Extended(.Sca), .Admin, .Body, .Required),
        .ScaTransactions => get(SCA_TRANSACTIONS, "/admin/store-credit-accounts/{id}/transactions",
            .Extended(.Sca), .Admin, .Query),
        .ScaDelete => delete(SCA_DELETE, "/admin/store-credit-accounts/{id}",
            .Extended(.Sca), .Admin, .Empty),
```

### 1d. Add storefront route definitions

**Anchor:** After the `.CreditList` route definition (line ~1035)
**Add:**
```blood
        .StoreGiftcardGet => get(STORE_GIFTCARD_GET, "/store/gift-cards/{code}",
            .Standard(.StoreGiftcardGet), .Authenticated, .Empty),
        .StoreCartGiftcardsAdd => post(STORE_CART_GIFTCARDS_ADD, "/store/carts/{id}/gift-cards",
            .Standard(.StoreCartGiftcardsAdd), .Authenticated, .Body, .Required),
        .StoreCartGiftcardsRemove => delete(STORE_CART_GIFTCARDS_REMOVE, "/store/carts/{id}/gift-cards",
            .Standard(.StoreCartGiftcardsRemove), .Authenticated, .Body, .Required),
        .StoreCartStorecreditsAdd => post(STORE_CART_STORECREDITS_ADD, "/store/carts/{id}/store-credits",
            .Standard(.StoreCartStorecreditsAdd), .Authenticated, .Body, .Required),
        .StoreStorecreditaccountsList => get(STORE_STORECREDITACCOUNTS_LIST, "/store/store-credit-accounts",
            .Standard(.StoreStorecreditaccountsList), .Authenticated, .Query),
        .StoreStorecreditaccountsGet => get(STORE_STORECREDITACCOUNTS_GET, "/store/store-credit-accounts/{id}",
            .Standard(.StoreStorecreditaccountsGet), .Authenticated, .Empty),
        .StoreStorecreditaccountsClaim => post(STORE_STORECREDITACCOUNTS_CLAIM, "/store/store-credit-accounts/claim",
            .Standard(.StoreStorecreditaccountsClaim), .Authenticated, .Body, .Required),
```

Note: `.StoreStorecreditaccountsList` will conflict with the existing `.CreditList` route at the same path `/store/store-credit-accounts`. The integrator must decide whether to replace `.CreditList` or merge the two.

---

## Phase 2: admin/routes.blood

### 2a. Add const IDs for admin loyalty operations

**Anchor:** After the existing KEYADMIN consts section
**Add:**
```blood
pub const GIFTCARD_LIST: u32 = 200
pub const GIFTCARD_CREATE: u32 = 201
pub const GIFTCARD_GET: u32 = 202
pub const GIFTCARD_UPDATE: u32 = 203
pub const GIFTCARD_DELETE: u32 = 204
pub const SCA_LIST: u32 = 210
pub const SCA_CREATE: u32 = 211
pub const SCA_GET: u32 = 212
pub const SCA_CREDIT: u32 = 213
pub const SCA_DEBIT: u32 = 214
pub const SCA_TRANSACTIONS: u32 = 215
pub const SCA_DELETE: u32 = 216
```

### 2b. Add const IDs for storefront loyalty operations

**Anchor:** After existing CREDIT_* consts
**Add:**
```blood
pub const STORE_GIFTCARD_GET: u32 = 220
pub const STORE_CART_GIFTCARDS_ADD: u32 = 221
pub const STORE_CART_GIFTCARDS_REMOVE: u32 = 222
pub const STORE_CART_STORECREDITS_ADD: u32 = 223
pub const STORE_STORECREDITACCOUNTS_LIST: u32 = 224
pub const STORE_STORECREDITACCOUNTS_GET: u32 = 225
pub const STORE_STORECREDITACCOUNTS_CLAIM: u32 = 226
```

### 2c. Add operation imports

**Anchor:** In the import/use section where CreditList and CreditIssue are imported
**Add:**
```blood
    GiftcardList, GiftcardCreate, GiftcardGet, GiftcardUpdate, GiftcardDelete,
    ScaList, ScaCreate, ScaGet, ScaCredit, ScaDebit, ScaTransactions, ScaDelete,
    StoreGiftcardGet, StoreCartGiftcardsAdd, StoreCartGiftcardsRemove,
    StoreCartStorecreditsAdd, StoreStorecreditaccountsList, StoreStorecreditaccountsGet,
    StoreStorecreditaccountsClaim,
```

---

## Phase 3: Admin bridge dispatch wiring

The admin bridge (or equivalent handler dispatch) must route new operation IDs to the p09 SQL functions:

| Operation ID | SQL Function | Status |
|---|---|---|
| GIFTCARD_CREATE | `shop.p09_giftcard_create` | Exists in p09_sql_writes.sql |
| GIFTCARD_GET | needs `shop.p09_giftcard_get` | NOT IMPLEMENTED |
| GIFTCARD_LIST | needs `shop.p09_giftcard_list` | NOT IMPLEMENTED |
| GIFTCARD_UPDATE | `shop.p09_giftcard_update` | Exists in p09_sql_writes.sql |
| GIFTCARD_DELETE | `shop.p09_giftcard_delete` | Exists in p09_sql_writes.sql |
| SCA_CREATE | `shop.p09_sca_create` | Exists in p09_sql_writes.sql |
| SCA_GET | needs `shop.p09_sca_get` (from p09 tables) | NOT IMPLEMENTED |
| SCA_LIST | needs `shop.p09_sca_list` (from p09 tables) | NOT IMPLEMENTED |
| SCA_CREDIT | `shop.p09_sca_credit` | Exists in p09_sql_writes.sql |
| SCA_DEBIT | `shop.p09_sca_debit` | Exists in p09_sql_writes.sql |
| SCA_TRANSACTIONS | needs `shop.p09_sca_transactions` | NOT IMPLEMENTED |
| SCA_DELETE | `shop.p09_sca_delete` | Exists in p09_sql_writes.sql |

---

## Phase 4: SQL grants

After all p09 functions are installed, grant execute to the bridge role:

```sql
GRANT EXECUTE ON FUNCTION
    shop.p09_sca_create, shop.p09_sca_credit, shop.p09_sca_debit, shop.p09_sca_delete,
    shop.p09_giftcard_create, shop.p09_giftcard_update, shop.p09_giftcard_delete,
    shop.p09_giftcard_code, shop.p09_sca_lock, shop.p09_sca_document,
    shop.p09_credit_admin_list, shop.p09_credit_admin_get,
    shop.p09_credit_store_list, shop.p09_credit_store_get,
    shop.p09_credit_document, shop.p09_credit_fields
TO ${bridge_role};
```

Plus all validation and policy functions if called directly from handlers.

---

## Phase 5: study.blood wiring (p09_loyalty internal)

The `study.blood` entry point currently only calls `p09_smoke()` -> `p09_sql_wires()`. The `05-study-body.txt` proposes adding `p09_read_checks()`, `p09_write_checks()`, `p09_deny_checks()`, and `p09_sql_policy_study()`. These cannot pass until the routes exist.

---

## Not yet implemented (required SQL functions)

These SQL functions are referenced by the route wiring but do not exist:

1. `shop.p09_giftcard_list(t, who, rid, sub_id, third_id, body)` - List gift cards with pagination
2. `shop.p09_giftcard_get(t, who, rid, sub_id, third_id, body)` - Get gift card by ID
3. `shop.p09_sca_get(t, who, rid, sub_id, third_id, body)` - Get SCA by ID from p09 tables
4. `shop.p09_sca_list(t, who, rid, sub_id, third_id, body)` - List SCAs from p09 tables
5. `shop.p09_sca_transactions(t, who, rid, sub_id, third_id, body)` - List transactions for an SCA
6. Cart credit_line integration SQL (modifies `native/sql/20_cart.sql` - outside p09 ownership)
7. Cart completion debit SQL (modifies completion workflow - outside p09 ownership)
8. Anonymous SCA claim SQL
9. Order refund to SCA automation SQL

---

## Conflicts and decisions for the integrator

1. **Store SCA list route conflict**: Both `.CreditList` (existing) and `.StoreStorecreditaccountsList` (proposed) map to `GET /store/store-credit-accounts`. Replace or merge?
2. **Data model split**: p09_sql_reads.sql reads from `customer.metadata->'credit'`; p09_sql_writes.sql writes to dedicated tables. Which is the source of truth?
3. **Const ID collisions**: The proposed const IDs (200-226) may collide with IDs assigned by other lanes. The integrator must verify uniqueness across all lane proposals.
