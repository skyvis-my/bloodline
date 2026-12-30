# P11 After-Sales: Consolidated Patches for Serial Integrator

This file documents all changes needed in files outside the p11_aftersales lane directory.
Apply these patches in order after reviewing them.

---

## Patch 1: Add Command Receipt Operations to operations.blood

**File:** `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/admin/operations.blood`

**Reason:** The p11 SQL policy layer introduces durable command receipt endpoints for testing after-sales operation recovery. These are p11-specific infrastructure, not Medusa-parity endpoints.

**Location:** After the OrderChangesCancel operation (line 253-254).

**Add to the Operation enum list (around line 19):**
```blood
AfterSalesReceiptCreate, AfterSalesReceiptGet, AfterSalesReceiptCommit,
AfterSalesReceiptFail, AfterSalesReceiptListPending,
```

**Add to the operations array (after OrderChangesCancel):**
```blood
.AfterSalesReceiptCreate => post(AFTERSALES_RECEIPT_CREATE, "/admin/after-sales/command-receipts",
    .OrderAction, .Admin, .Body, .Required),
.AfterSalesReceiptGet => get(AFTERSALES_RECEIPT_GET, "/admin/after-sales/command-receipts/{id}",
    .Managed(.AfterSalesReceiptGet), .Admin, .Empty),
.AfterSalesReceiptCommit => post(AFTERSALES_RECEIPT_COMMIT, "/admin/after-sales/command-receipts/{id}/commit",
    .OrderAction, .Admin, .Body, .Required),
.AfterSalesReceiptFail => post(AFTERSALES_RECEIPT_FAIL, "/admin/after-sales/command-receipts/{id}/fail",
    .OrderAction, .Admin, .Body, .Required),
.AfterSalesReceiptListPending => get(AFTERSALES_RECEIPT_LIST_PENDING, "/admin/after-sales/command-receipts/pending",
    .Managed(.AfterSalesReceiptListPending), .Admin, .Empty),
```

**Add route constants (near other route constants):**
```blood
AFTERSALES_RECEIPT_CREATE = "after_sales_receipt_create"
AFTERSALES_RECEIPT_GET = "after_sales_receipt_get"
AFTERSALES_RECEIPT_COMMIT = "after_sales_receipt_commit"
AFTERSALES_RECEIPT_FAIL = "after_sales_receipt_fail"
AFTERSALES_RECEIPT_LIST_PENDING = "after_sales_receipt_list_pending"
```

---

## Patch 2: Add Dispatcher Cases for Command Receipt Operations

**File:** `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/admin/routes.blood`

**Reason:** The dispatcher needs to route the new command receipt operations to their SQL handlers.

**Location:** In the dispatch function, after the OrderChangesCancel case.

**Add:**
```blood
.AfterSalesReceiptCreate => shop.p11_api_create_command_receipt(t, who, rid, sub_id, third_id, body),
.AfterSalesReceiptGet => shop.p11_api_get_command_receipt(t, who, rid, sub_id, third_id, body),
.AfterSalesReceiptCommit => shop.p11_api_commit_command_receipt(t, who, rid, sub_id, third_id, body),
.AfterSalesReceiptFail => shop.p11_api_fail_command_receipt(t, who, rid, sub_id, third_id, body),
.AfterSalesReceiptListPending => shop.p11_api_list_pending_receipts(t, who, rid, sub_id, third_id, body),
```

---

## Patch 3: Grant Execute on P11 SQL Functions

**File:** `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/grants.sql`

**Reason:** The p11_ SQL functions need execute grants for the application role.

**Location:** After existing function grants.

**Add:**
```sql
GRANT EXECUTE ON FUNCTION shop.p11_uid(text) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_check_store_return_authorization(text, text, text) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_validate_claim_cancellation_prerequisites(text) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_validate_exchange_request_items(text) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_check_carry_over_promotions(text) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_set_carry_over_promotions(text, boolean) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_api_create_command_receipt(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_api_get_command_receipt(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_api_commit_command_receipt(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_api_fail_command_receipt(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_api_list_pending_receipts(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_order_change_update_note(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_refund_reasons_batch_update(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_return_receive_with_status(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_claim_item_with_reason(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON FUNCTION shop.p11_exchange_request_validated(text, text, text, text, text, jsonb) TO application;
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA shop TO application;
```

Note: The last line grants all p11_ functions at once. The individual grants above are for clarity and can be omitted if the blanket grant is preferred.

---

## Patch 4: Integrate SQL Validators into Existing Handlers (Optional)

**Files:** 
- `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/orders/30_returns.sql`
- `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/orders/20_claims.sql`
- `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/edits/40_exchanges.sql`
- `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/edits/30_orders.sql`
- `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/orders/10_reasons.sql`

**Reason:** The p11_sql_validate.sql provides input validation helpers that can be called from existing handlers to improve error messages and consistency. These are optional enhancements.

**Integration points:**
- `shop.api_return_begin` can call `shop.p11_validate_return_begin` at the start
- `shop.api_claims_create` can call `shop.p11_validate_claim_create` at the start
- `shop.api_exchanges_create` can call `shop.p11_validate_exchange_create` at the start
- `shop.api_post_order_edits` can call `shop.p11_validate_order_edit_create` at the start
- `shop.api_reasons_create` can call `shop.p11_validate_return_reason_create` at the start
- `shop.api_post_refund_reasons` can call `shop.p11_validate_refund_reason_create` at the start

These validators return precise HTTP error codes (400, 404, 409) matching Medusa 2.25.6 behavior.

---

## Summary

These patches enable:
1. HTTP route registration for durable command receipt CRUD operations (p11-specific testing infrastructure)
2. Dispatcher wiring for the new operations
3. Database grants for all p11_ SQL functions
4. Optional integration of input validators into existing handlers

All functions use the `shop.` schema prefix and are prefixed with `p11_` to avoid collision with other lanes.

**Total patches:** 4 (3 required, 1 optional)
