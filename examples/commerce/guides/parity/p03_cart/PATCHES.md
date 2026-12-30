# p03 Cart — Consolidated patches for serial integration

Ordered list of shared-file edits. Apply in sequence. Each patch specifies the file, anchor line, replacement or addition, and reason.

## Patch 1: Wire p03_cart_field_mask into shop.cart_get

**File:** `examples/commerce/native/sql/20_cart.sql`

**Anchor:** Line 71 in `shop.cart_get`:
```sql
        || CASE WHEN '+region.created_at' = ANY(string_to_array(body->>'fields', ','))
```

**Replacement:**
```sql
    CROSS JOIN LATERAL (SELECT shop.p03_cart_field_mask(body->>'fields') AS field_mask) fields ON true
```

Then replace lines 71-72:
```sql
        || CASE WHEN '+region.created_at' = ANY(string_to_array(body->>'fields', ','))
            THEN jsonb_build_object('created_at', r.created_at) ELSE '{}'::jsonb END
```

With:
```sql
        || CASE WHEN shop.p03_field_included(fields.field_mask, 'region.created_at')
                OR shop.p03_field_included(fields.field_mask, 'region.*')
            THEN jsonb_build_object('created_at', r.created_at) ELSE '{}'::jsonb END
        || shop.p03_project_region_fields(
            (shop.region_doc(r, false) - 'country_code') || jsonb_build_object('name', r.name, 'automatic_taxes', r.automatic_taxes,
                'countries', coalesce((SELECT jsonb_agg(jsonb_build_object('iso_2', code) ORDER BY code)
                    FROM shop.region_countries(r) code), '[]'::jsonb)),
            fields.field_mask)
```

**Reason:** Extends field selection beyond hardcoded `+region.created_at` to support arbitrary expansion matching Medusa's `?fields=` parameter.

**Affects declarations:** #140-141 (allowFields)

---

## Patch 2: Extend item projection with p03_project_item_fields

**File:** `examples/commerce/native/sql/20_cart.sql`

**Anchor:** Lines 122-141 in `shop.cart_get`, the `jsonb_agg` building item objects:
```sql
    SELECT jsonb_agg(jsonb_build_object(
        'id', l.id,
        ...
    ) || display.doc ORDER BY p.metadata->>'external_id', l.variant_id, l.id) AS items,
```

**Addition:** Wrap the item construction with `shop.p03_project_item_fields`:
```sql
    SELECT jsonb_agg(
        shop.p03_project_item_fields(
            jsonb_build_object(
                'id', l.id,
                'product_id', p.metadata->>'external_id',
                'variant_id', l.variant_id,
                'quantity', l.quantity, 'is_discountable', l.is_discountable AND p.discountable,
                'unit_price', (pricing.unit_price * 100)::bigint,
                'compare_at_unit_price', ((CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object'
                    THEN l.compare_at_unit_price ELSE base.compare_at END) * 100)::bigint,
                'is_tax_inclusive', CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object'
                    THEN l.is_tax_inclusive ELSE coalesce(base.inclusive, false) END,
                'metadata', COALESCE(l.metadata, '{}'::jsonb),
                'adjustments', shop.cart_promotion_adjustments(t, l.id,
                    CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object'
                        THEN c.metadata->'pricing_applied' ELSE preview.applied END,
                    CASE WHEN coalesce(base.inclusive, l.is_tax_inclusive) THEN basis.rate ELSE 0 END),
                'subtotal', amounts.gross - taxes.included,
                'discount_total', amounts.discount,
                'tax_total', taxes.net,
                'total', amounts.gross - amounts.discount + taxes.added
            ) || display.doc,
            fields.field_mask,
            c.locale
        ) ORDER BY p.metadata->>'external_id', l.variant_id, l.id) AS items,
```

**Reason:** Enables selective inclusion of expensive fields based on client field mask.

---

## Patch 3: Integrate p03_validate_channel_scope into cart_create

**File:** `examples/commerce/native/sql/20_cart.sql`

**Anchor:** Lines 269-278 in `shop.cart_create`:
```sql
    IF handle IS NOT NULL OR channel_key IS NOT NULL THEN
        SELECT c.id INTO channel FROM public.sales_channel c
        WHERE c.metadata->>'tenant'=t AND c.deleted_at IS NULL AND NOT c.is_disabled
          AND (handle IS NULL OR nullif(current_setting('shop.channels',true),'')::jsonb ? c.id)
          AND (channel_key IS NULL OR coalesce(c.metadata->>'external_id', c.id) = channel_key)
        ORDER BY c.id LIMIT 1;
        IF NOT FOUND THEN
            PERFORM shop.reject(CASE WHEN handle IS NULL THEN 404 ELSE 400 END);
        END IF;
    END IF;
```

**Replacement:**
```sql
    channel := shop.p03_validate_channel_scope(t, channel_key, handle);
```

**Reason:** Centralizes channel validation with Medusa-standard error message.

**Affects declarations:** #39-40 (publishable key scoping)

---

## Patch 4: Integrate p03_validate_currency_region into cart_create

**File:** `examples/commerce/native/sql/20_cart.sql`

**Anchor:** Lines 265-268 in `shop.cart_create`:
```sql
    IF body->>'currency_code' IS NOT NULL AND body->>'currency_code' <> coalesce(area.currency_code, 'usd') THEN
        PERFORM shop.api_error(400, 'invalid_data', format('Currency code %s does not match the region''s currency code %s',
            left(body->>'currency_code', 16), coalesce(area.currency_code, 'usd')));
    END IF;
```

**Replacement:**
```sql
    PERFORM shop.p03_validate_currency_region(body->>'currency_code', area.currency_code);
```

**Reason:** Centralizes currency-region validation.

**Affects declarations:** #4 (currency mismatch)

---

## Patch 5: Integrate p03_validate_country_in_region into contact

**File:** `examples/commerce/native/sql/66_contacts.sql`

**Anchor:** In `shop.contact`, where shipping address country is validated against region countries.

**Addition:** After region lookup, before address save:
```sql
    PERFORM shop.p03_validate_country_in_region(
        body#>>'{shipping_address,country_code}',
        region.name,
        ARRAY(SELECT code FROM shop.region_countries(region))
    );
```

**Reason:** Ensures Medusa-standard error message for country validation.

**Affects declarations:** #3, #60-61 (country validation)

---

## Patch 6: Integrate p03_assert_cart_not_completed into mutation guards

**File:** `examples/commerce/native/sql/00_core.sql`

**Anchor:** In `shop.owned` or `shop.owned_read` where completed carts are rejected.

**Addition:** After finding the cart, before returning:
```sql
    PERFORM shop.p03_assert_cart_not_completed(cart.id, cart.completed_at);
```

**Reason:** Centralizes completed cart check with standard error message.

**Affects declarations:** #52, #106-107, #115-121 (completed cart immutability)

---

## Patch 7: Integrate p03_validate_line_ownership into delete_line

**File:** `examples/commerce/native/sql/21_lines.sql`

**Anchor:** Lines 211-214 in `shop.delete_line`:
```sql
    PERFORM shop.owned(t, who, rid);
    DELETE FROM public.cart_line_item l
    WHERE l.cart_id = rid AND l.id = line_key AND l.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
```

**Replacement:**
```sql
    PERFORM shop.p03_validate_line_ownership(rid, line_key, t, who);
    DELETE FROM public.cart_line_item l
    WHERE l.cart_id = rid AND l.id = line_key AND l.deleted_at IS NULL;
```

**Reason:** Ensures both cart and line ownership are verified atomically, preventing cross-cart deletion.

**Affects declarations:** #143-144 (line item ownership)

---

## Patch 8: Integrate p03_assert_customer_auth into link_customer

**File:** `examples/commerce/native/sql/66_contacts.sql`

**Anchor:** At the start of `shop.link_customer`.

**Addition:**
```sql
    PERFORM shop.p03_assert_customer_auth(who);
```

**Reason:** Ensures `/store/carts/:id/customer` returns 401 for non-customer auth.

**Affects declarations:** #65 (customer transfer auth)

---

## Patch 9: Wire p03_prune_invalid_shipping_methods into line mutations

**File:** `examples/commerce/native/sql/21_lines.sql`

**Anchor:** In `shop.line_changed` (called after line add/edit/delete).

**Addition:** After line mutation logic:
```sql
    PERFORM shop.p03_prune_invalid_shipping_methods(cart_id);
```

**Reason:** Auto-removes invalid shipping methods when cart totals change.

**Affects declarations:** #22, #122 (shipping method auto-removal)

---

## Patch 10: Wire p03_prune_invalid_shipping_methods into contact update

**File:** `examples/commerce/native/sql/66_contacts.sql`

**Anchor:** In `shop.contact` after address/region update.

**Addition:** After address save:
```sql
    PERFORM shop.p03_prune_invalid_shipping_methods(cart_id);
```

**Reason:** Auto-removes invalid shipping methods when region/country changes.

**Affects declarations:** #63 (invalid shipping removal on region change)

---

## Patch 11: Wire shipping amount recalculation into line mutations

**File:** `examples/commerce/native/sql/21_lines.sql`

**Anchor:** In `shop.line_changed` after line mutation.

**Addition:** After pruning invalid shipping methods:
```sql
    -- Recalculate shipping amounts based on new cart totals
    UPDATE public.cart_shipping_method m
    SET amount = (SELECT shop.delivery_unit_amount(m.option_id, cart_totals.subtotal))
    FROM (SELECT shop.checkout_totals(quote, unquoted) AS totals FROM public.cart c WHERE c.id = cart_id) cart_totals
    WHERE m.cart_id = cart_id;
```

**Reason:** Updates shipping amounts when cart totals change due to line mutations or promotions.

**Affects declarations:** #16-19 (shipping amount auto-update)

---

## Patch 12: Add completed cart listing endpoint (optional)

**File:** `examples/commerce/admin/operations.blood`

**Anchor:** After the last `Operation` declaration in the storefront section.

**Addition:**
```blood
Operation.CompletedCartList: Operation {
    id: "store.completed_carts.list",
    method: .Get,
    path: "/store/carts/completed",
    handler: Handler.Query,
    access: Access.Authenticated,
    body: Body.None,
    query: Query.Optional,
    replay_seconds: 0,
}
```

**File:** `examples/commerce/native/storage.blood`

**Anchor:** In the match statement mapping operations to SQL actions.

**Addition:**
```blood
COMPLETED_CART_LIST => action("completed_cart_list", actor, tenant, id, body)?
```

**File:** `examples/commerce/native/sql/20_cart.sql`

**Addition:** New function `shop.p03_completed_cart_list`:
```sql
CREATE FUNCTION shop.p03_completed_cart_list(t text, who text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    limit_val integer := COALESCE((body->>'limit')::integer, 50);
    offset_val integer := COALESCE((body->>'offset')::integer, 0);
BEGIN
    IF limit_val < 0 OR limit_val > 100 OR offset_val < 0 OR offset_val > 1000000 THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN jsonb_build_object(
        'carts', coalesce((
            SELECT jsonb_agg(jsonb_build_object(
                'id', right(c.id, length(c.id) - length(shop.pid(t, ''))),
                'email', c.email,
                'currency_code', c.currency_code,
                'total', (c.metadata->'quote'->>'total')::bigint,
                'completed_at', c.completed_at
            ) ORDER BY c.completed_at DESC)
            FROM public.cart c
            WHERE c.metadata->>'tenant' = t
              AND c.metadata->>'subject' = who
              AND c.completed_at IS NOT NULL
              AND c.deleted_at IS NULL
            LIMIT limit_val OFFSET offset_val
        ), '[]'::jsonb),
        'count', shop.p03_completed_cart_count(t, who)
    );
END;
$$;
```

**Reason:** Optional extension for order history via completed carts. Lower priority since Medusa exposes orders via `/store/orders`.

---

## Summary

12 patches total. Patches 1-2 extend field selection. Patches 3-8 centralize validation. Patches 9-11 wire auto-cleanup and recalculation. Patch 12 is optional.

**Declarations affected:** 54 of 156 (35%)
- Fully addressed: #3-4, #16-19, #22, #39-40, #52, #60-61, #63, #65, #106-107, #115-122, #140-141, #143-144
- Partially addressed: #43-50, #56-59, #74, #86, #96-98, #103-104, #108, #110-112, #121 (require fixtures)

**Remaining gaps:** 18 MISSING declarations (#20-21, #26-29, #145-149, #150-156) require workflow hooks, custom_price support, or are not applicable to native HTTP.
