# P08 Payment -- Consolidated Patch Proposals

Ordered, deduplicated set of shared-file edits for the serial integrator.
Each entry is self-contained: file, anchor, change, reason.
Entries that depend on schema migrations are marked; apply migrations first.

---

## A. Route dispatch: 90_request.sql CASE additions

### A1. Add p08_partial_capture action

**File:** `native/sql/90_request.sql`

**Find anchor (line 59):**
```sql
        WHEN 'capture' THEN SELECT * INTO STRICT result, pending FROM shop.capture(t,who,rid,body);
```

**Add immediately after:**
```sql
        WHEN 'p08_partial_capture' THEN SELECT * INTO STRICT result, pending FROM shop.p08_partial_capture(t,who,rid,body);
```

**Reason:** Declaration 2 requires partial capture with optional `amount` field. The existing `shop.capture` does not parse an amount from the body.

### A2. Add p08_refund_enhanced action

**File:** `native/sql/90_request.sql`

**Find anchor (line 60):**
```sql
        WHEN 'refund' THEN SELECT * INTO STRICT result, pending FROM shop.refund(t,who,rid,body);
```

**Add immediately after:**
```sql
        WHEN 'p08_refund_enhanced' THEN SELECT * INTO STRICT result, pending FROM shop.p08_refund_enhanced(t,who,rid,body);
```

**Reason:** Declarations 5, 8-11, 15-17, 19, 21 require idempotency keys, credit lines, epsilon tolerance, and order-change blocking. The existing `shop.refund` rejects `idempotency_key` as an unknown field.

---

## B. Route dispatch: admin_bridge.blood action renames

### B1. Capture route uses p08 partial capture

**File:** `native/admin_bridge.blood`

**Find anchor (line 6):**
```blood
        admin.routes.POST_PAYMENTS_ONE_CAPTURE => "capture",
```

**Replace with:**
```blood
        admin.routes.POST_PAYMENTS_ONE_CAPTURE => "p08_partial_capture",
```

**Reason:** Routes capture requests to the enhanced SQL function that supports optional amount.

### B2. Refund route uses p08 enhanced refund

**File:** `native/admin_bridge.blood`

**Find anchor (line 7):**
```blood
        admin.routes.POST_PAYMENTS_ID_REFUND => "refund",
```

**Replace with:**
```blood
        admin.routes.POST_PAYMENTS_ID_REFUND => "p08_refund_enhanced",
```

**Reason:** Routes refund requests to the enhanced SQL function with idempotency, credit lines, epsilon, and order-change checks.

---

## C. Read endpoint wiring: 91_admin.sql

### C1. GET /admin/payments (route 350) -- optional replacement

**File:** `native/sql/91_admin.sql`

**Find anchor (line 177):**
```sql
WHEN 350 THEN result := shop.api_get_payments(t,who,rid,sub_id,third_id,filters);
```

**Replace with (only if Medusa shape `{payments, count, offset, limit}` is required):**
```sql
WHEN 350 THEN result := shop.p08_admin_payments_list(t,who,rid,sub_id,third_id,filters);
```

**Reason:** Declaration 38 area. The existing `api_get_payments` returns `payment_sessions` view; Medusa spec expects individual payment records with pagination. Keep existing if other lanes depend on the current shape.

### C2. GET /admin/payment-collections -- new route

**File:** `admin/admin/adminroutes.blood` -- add constant:
```blood
pub const GET_PAYMENT_COLLECTIONS: u32 = <next_available_id>
```

**File:** `admin/operations.blood` -- add operation entry:
```blood
        .GetPaymentCollections => get(GET_PAYMENT_COLLECTIONS, "/admin/payment-collections",
```

**File:** `native/sql/91_admin.sql` -- add CASE entry:
```sql
WHEN <new_route_id> THEN result := shop.p08_admin_payment_collections_list(t,who,rid,sub_id,third_id,filters);
```

**Reason:** Declaration 38 requires `GET /admin/payment-collections`. Currently no such route exists.

---

## D. Session creation: region validation and account holder

### D1. Region-provider validation in admin session creation

**File:** `native/admin/orders/40_payments.sql`

**Find anchor (inside `shop.api_payadmin_session`, after line 214, before the `orders_payment_lock` call):**

**Add:**
```sql
    -- Validate provider is enabled in the target region (declarations 51-53)
    -- Skip for offline/system providers
    IF provider NOT IN ('offline', 'pp_system_default') THEN
        DECLARE target_for_region text := collected.metadata->>'cart_id';
        DECLARE is_order boolean := EXISTS (SELECT FROM public."order" o WHERE o.id = target_for_region);
        PERFORM shop.p08_validate_provider_for_region(target_for_region, provider, is_order);
    END IF;
```

**Reason:** Declarations 51-53 require provider to be enabled in the cart/order region.

### D2. Session replacement guards in admin session creation

**File:** `native/admin/orders/40_payments.sql`

**Find anchor (inside `shop.api_payadmin_session`, lines 229-235):**
```sql
    SELECT s.* INTO opened FROM public.payment_session s
    WHERE s.payment_collection_id = rid AND s.deleted_at IS NULL FOR UPDATE;
    IF FOUND THEN
        IF opened.status <> 'pending'
           OR shop.orders_payment_provider(opened.provider_id, opened.metadata) <> provider THEN
            PERFORM shop.reject(409);
        END IF;
```

**Replace with:**
```sql
    SELECT s.* INTO opened FROM public.payment_session s
    WHERE s.payment_collection_id = rid AND s.deleted_at IS NULL FOR UPDATE;
    IF FOUND THEN
        IF NOT shop.p08_can_replace_session(opened.id) THEN
            PERFORM shop.reject(409);
        END IF;
        IF shop.orders_payment_provider(opened.provider_id, opened.metadata) <> provider THEN
            PERFORM shop.reject(409);
        END IF;
```

**Reason:** Declarations 56, 59, 60 require refund-state-aware replacement guards. The existing `status <> 'pending'` check is too strict (rejects fully-refunded and canceled sessions that should be replaceable) and too loose (does not check partial refund state).

### D3. Account holder linkage in store session creation

**File:** The store session creation SQL binding (likely in `native/sql/` or `native/http/`)

**Add after session INSERT, for authenticated customers:**
```sql
    -- Link session to account holder (declarations 44-45)
    IF customer_id IS NOT NULL THEN
        DECLARE holder_id text := shop.p08_ensure_account_holder(customer_id, provider, external_id);
        PERFORM shop.p08_link_session_to_holder(session_id, holder_id);
    END IF;
```

**Reason:** Declarations 44-45 require account holder creation and reuse after provider init failure.

---

## E. Mark-as-paid RBAC

### E1. Permission check before mark-as-paid

**File:** `native/admin/payments/payadmin.blood` or the `settle` function entry point

**Add before the settle logic:**
```sql
    IF NOT shop.p08_check_capture_create_permission(t, who) THEN
        PERFORM shop.reject(403);
    END IF;
```

**Reason:** Declarations 49-50 require capture:create permission for mark-as-paid. The native example uses a flat admin flag; this adds the granular check point.

---

## F. Schema migrations (apply before SQL functions)

### F1. refund.idempotency_key column

```sql
ALTER TABLE public.refund ADD COLUMN IF NOT EXISTS idempotency_key text;
CREATE INDEX IF NOT EXISTS idx_refund_idempotency_key
    ON public.refund(idempotency_key)
    WHERE deleted_at IS NULL AND status IN ('pending', 'succeeded');
```

**Required by:** `shop.p08_refund_enhanced`, `shop.p08_refund_idempotency_check`, `shop.p08_refund_idempotency_conflict`.

### F2. payment_account_holder table

```sql
CREATE TABLE IF NOT EXISTS public.payment_account_holder (
    id text PRIMARY KEY,
    customer_id text NOT NULL,
    provider_id text NOT NULL,
    external_id text,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz
);
CREATE INDEX IF NOT EXISTS idx_pah_customer_provider
    ON public.payment_account_holder(customer_id, provider_id)
    WHERE deleted_at IS NULL;
```

**Required by:** `shop.p08_ensure_account_holder`, `shop.p08_replace_account_holder`.

### F3. region_payment_provider junction table

```sql
CREATE TABLE IF NOT EXISTS public.region_payment_provider (
    id text PRIMARY KEY,
    region_id text NOT NULL REFERENCES public.region(id),
    payment_provider_id text NOT NULL REFERENCES public.payment_provider(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now(),
    deleted_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS idx_rpp_region_provider
    ON public.region_payment_provider(region_id, payment_provider_id)
    WHERE deleted_at IS NULL;
```

**Required by:** `shop.p08_provider_enabled_in_region`, `shop.p08_validate_provider_for_region`.

---

## G. Duplicate SQL function cleanup

The following functions are defined in BOTH `p08_sql_policy.sql` and `p08_sql_writes.sql` with identical signatures. One definition must be removed to avoid "function already exists" errors at install time.

| Function | Keep in | Remove from |
|----------|---------|-------------|
| `shop.p08_order_has_active_change(text)` | p08_sql_writes.sql | p08_sql_policy.sql |
| `shop.p08_provider_enabled_in_region(text, text)` | p08_sql_writes.sql | p08_sql_policy.sql |
| `shop.p08_ensure_account_holder(text, text, text)` | p08_sql_writes.sql | p08_sql_policy.sql |

**Note:** `p08_sql_policy.sql` also references `shop.p08_provider_enabled_in_region` inside `shop.p08_validate_provider_for_region`. After removing the duplicate, the policy function will call the writes-file version, which is fine since both are in the `shop` schema.

---

## H. study.blood wiring

**File:** `native/admin/p08_payment/study.blood`

**Current content:**
```blood
namespace storefront.verify

priv fn p08_study() needs { http.Client } fails { Failure } {
    p08_smoke()?
}
```

**Replace with:**
```blood
namespace storefront.verify

priv fn p08_study() needs { http.Client } fails { Failure } {
    p08_smoke()?
    p08_read_checks()?
    p08_write_checks()?
    p08_deny_checks()?
}
```

**Reason:** The read, write, and deny check functions exist but are not called from the entry point. Without this wiring, none of the p08 checks execute during the test run.

---

## Items NOT proposed (foundational gaps)

The following behaviors cannot be patched into the existing route structure:

1. **Webhook endpoint** `/hooks/payment/{provider}` (6 declarations): Requires a new HTTP route, provider dispatch, and event bus integration. Not a SQL or binding change.
2. **Workflow hooks** paymentCaptured / paymentRefunded (2 declarations): Requires workflow engine infrastructure absent from the native example.
3. **Half-written refund recovery** (2 declarations): Requires two-phase refund with idempotency journal table.

---

## Errata: corrections to previous PATCHES.md versions

The following function names referenced in earlier PATCHES.md entries do NOT exist in any SQL file and should not be used:

- `shop.p08_validate_capture_body` -- does not exist; body validation is inside `shop.p08_partial_capture`
- `shop.p08_validate_refund_body` -- does not exist; body validation is inside `shop.p08_refund_enhanced`
- `shop.p08_idempotency_check` -- does not exist; use `shop.p08_refund_idempotency_check`
- `shop.p08_validate_session_update_body` -- does not exist
- `shop.p08_session_updatable` -- does not exist
- `shop.p08_validate_idempotency_key` -- does not exist; validation is inline in `shop.p08_refund_enhanced`
- `shop.p08_check_idempotency_amount` -- does not exist; use `shop.p08_refund_idempotency_conflict`
- `shop.p08_within_currency_epsilon` -- does not exist; use `shop.p08_within_epsilon`
- `shop.p08_replace_stale_account_holder` -- does not exist; use `shop.p08_replace_account_holder`
