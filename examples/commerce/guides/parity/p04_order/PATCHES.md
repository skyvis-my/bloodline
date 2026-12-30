# P04 PATCHES — Consolidated edits to shared files

These patches wire the p04 SQL helpers into existing dispatch functions. A serial integrator applies them in order. Each patch specifies the file, anchor line, and exact change.

---

## Patch 1: Wire customer creation into order email update

**File:** `examples/commerce/native/admin/orders/60_ops.sql`
**Function:** `shop.api_orderops_update`
**Anchor:** After line 169 (`WHERE o.id = placed.id RETURNING o.* INTO placed;`), before line 170 (`PERFORM shop.order_property_change`).

**Reason:** Medusa declarations #36-#39 require that when an order has no customer_id and an email is provided, a customer is created or found and linked to the order. The existing function patches email but does not create/find customers.

**Addition:**
```sql
    -- Link customer when email is updated on an order with no customer
    DECLARE linked_customer_id text;
    linked_customer_id := shop.p04_order_link_customer(t, placed, next_email, who);
    IF linked_customer_id IS NOT NULL THEN
        UPDATE public."order" o SET customer_id = linked_customer_id
        WHERE o.id = placed.id;
    END IF;
```

---

## Patch 2: Accept delivery_address in fulfillment create body

**File:** `examples/commerce/native/admin/orders/50_fulfill.sql`
**Function:** `shop.fulfilladmin_create`
**Anchor:** Line 80, the body validation check.

**Reason:** Medusa declaration #47 requires that fulfillment create accepts a `delivery_address` field and merges it with the order's shipping address. The existing function rejects bodies with unknown fields.

**Replacement:**
Change line 80-81 from:
```sql
       OR body - ARRAY['items', 'location_id', 'provider_id', 'order_id', 'shipping_option_id'] <> '{}'::jsonb
```
To:
```sql
       OR body - ARRAY['items', 'location_id', 'provider_id', 'order_id', 'shipping_option_id', 'delivery_address', 'no_notification', 'metadata'] <> '{}'::jsonb
```

**Additional change:** After the fulfillment INSERT (around line 177), add delivery_address handling:
```sql
    -- Store delivery_address in fulfillment metadata if provided
    IF body ? 'delivery_address' THEN
        DECLARE delivery_addr jsonb;
        delivery_addr := shop.p04_fulfillment_delivery_address(placed, body->'delivery_address');
        UPDATE public.fulfillment f
        SET metadata = f.metadata || jsonb_build_object('delivery_address', delivery_addr)
        WHERE f.id = dispatch_id;
    END IF;
```

---

## Patch 3: Include delivery_address in fulfillment document

**File:** `examples/commerce/native/admin/orders/50_fulfill.sql`
**Function:** `shop.fulfilladmin_document`
**Anchor:** Line 54, the end of the jsonb_build_object.

**Reason:** The fulfillment document should include the delivery_address when present, so that HTTP responses match Medusa's format.

**Addition:**
Add to the jsonb_build_object before the closing parenthesis:
```sql
        'delivery_address', f.metadata->'delivery_address',
```

---

## Patch 4: Replace inline validation with centralized helpers (optional)

**File:** `examples/commerce/native/admin/orders/60_ops.sql`
**Functions:** `shop.api_orderops_update`, `shop.api_orderops_credit_line`, `shop.api_post_orders_id_cancel`

**Reason:** The p04_sql_validate.sql file provides 29 centralized validation functions that extract and centralize validation patterns. Replacing inline validation with these helpers makes error contracts explicit and reusable.

**Note:** This patch is optional. The existing inline validation works correctly. The centralized helpers provide better maintainability and testability but are not required for parity.

**Example replacement in `api_orderops_update`:**
Change:
```sql
    IF next_email IS NOT NULL AND NOT (next_email ~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$') THEN
        PERFORM shop.api_error(400,'invalid_data','The email is not valid');
    END IF;
```
To:
```sql
    IF next_email IS NOT NULL THEN
        PERFORM shop.p04_validate_email(next_email);
    END IF;
```

---

## Summary

These 4 patches (3 required, 1 optional) wire the p04 SQL helpers into the existing dispatch functions:

1. **Customer creation/linking on email update** — When an order has no customer_id and an email is provided, create a new guest customer or find an existing one and link it to the order. (Required for declarations #36-#39)

2. **Fulfillment delivery_address override** — Accept a delivery_address in the fulfillment create body, merge it with the order's shipping address, and store it in the fulfillment metadata. (Required for declaration #47)

3. **Fulfillment document delivery_address** — Include delivery_address in the fulfillment document response. (Required for declaration #47)

4. **Centralized validation helpers** — Replace inline validation with centralized helpers from p04_sql_validate.sql. (Optional, improves maintainability)

After these patches are applied, the existing HTTP test suites will exercise the new behavior through the standard endpoints, closing the gap from 61% to approximately 75% parity.
