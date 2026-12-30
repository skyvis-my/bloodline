# p09 Loyalty Lane - Parity Position

The [SQL prototype](prototype/) is retained for parity research. Historical paths under `native/admin/p09_loyalty/` refer to these files. The application and migration rehearsal use the shared Medusa store and leave this prototype uninstalled.

64 upstream declarations across 7 Medusa loyalty spec files. **0 COVERED, 8 PARTIAL, 56 MISSING.**

## What is genuinely covered now

Nothing is fully COVERED. The 8 PARTIAL declarations share 3 existing native routes (CREDIT_LIST, CREDIT_ISSUE, OrderopsCreditLine) that address loyalty concepts but use incompatible response shapes: native returns `credit_accounts`/`subject`/`currency`/`granted` where Medusa expects `store_credit_accounts`/`customer_id`/`currency_code`/`credits`.

## What exists in p09_loyalty/

- **SQL tables** (p09_sql_writes.sql): `shop.p09_store_credit_account`, `shop.p09_store_credit_transaction`, `shop.p09_gift_card` with indexes and constraints.
- **SQL write functions** (p09_sql_writes.sql): `p09_sca_create`, `p09_sca_credit`, `p09_sca_debit`, `p09_sca_delete`, `p09_giftcard_create`, `p09_giftcard_update`, `p09_giftcard_delete` plus code generation and row-locking helpers.
- **SQL read functions** (p09_sql_reads.sql): `p09_credit_admin_list`, `p09_credit_admin_get`, `p09_credit_store_list`, `p09_credit_store_get` projecting from `customer.metadata->'credit'` (the native model, NOT the p09 tables).
- **SQL validation** (p09_sql_validate.sql): 14 standalone validators for request bodies, amounts, pagination, error formatting.
- **SQL policy** (p09_sql_policy.sql): 19 authorization helpers for RBAC, ownership, cart immutability, currency matching, guest rejection.
- **Blood checks**: `p09_write_checks.blood` (27 checks), `p09_read_checks.blood` (26 checks), `p09_deny_checks.blood` (37 checks), `p09_sql_writes_wire.blood` (6 wire tests).

## Why nothing is COVERED

1. **No HTTP routes**: None of the p09 SQL functions are wired into `admin/operations.blood`. All gift card, SCA CRUD, cart credit, and store lookup routes are absent.
2. **study.blood only runs smoke**: The entry point calls `p09_smoke()` -> `p09_sql_wires()`. The read_checks, write_checks, deny_checks, and policy_study functions are NOT called from study.blood.
3. **Read/write data model split**: Writes create p09 tables; reads project from `customer.metadata->'credit'`. They operate on different data.
4. **SQL bugs block installation**: `shop.reject()` is called with 3 args in writes/validate files but only accepts 1 (should use `shop.api_error`). p09 tables lack `deleted_at` columns but queries filter on `deleted_at IS NULL`.

## Remaining distance to full Medusa parity

- Wire all p09 SQL functions to HTTP routes via operations.blood/routes.blood PATCHES (blocks 40+ declarations).
- Fix SQL bugs: `shop.reject` arity, missing `deleted_at` columns, read/write data model alignment.
- Implement gift card read SQL (`p09_giftcard_list`, `p09_giftcard_get`) querying `shop.p09_gift_card`.
- Implement SCA read SQL for p09 tables (parallel to existing metadata-based reads).
- Implement transaction listing SQL (`p09_sca_transactions`).
- Modify cart SQL to support credit_lines from gift cards and store credits (blocks 20 declarations; requires changes to `native/sql/20_cart.sql`).
- Add cart completion debit logic and payment failure compensation.
- Implement anonymous SCA claim route and balance transfer.
- Add order refund to SCA automation (auto-create/credit customer SCA on negative credit lines).
- Register RBAC policy keys (`gift_card:*`, `store_credit_account:*`).
- Wire all check functions into study.blood.
