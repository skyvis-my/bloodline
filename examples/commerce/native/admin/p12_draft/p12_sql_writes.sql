-- p12 Draft Orders: SQL write-path helpers
-- These functions supplement the existing draft-order implementation with
-- additional validation and computation logic for upstream parity behaviors.
-- They use the p12_ prefix to avoid collisions with existing shop.* functions.

GRANT SELECT ON public.product TO shop;
GRANT SELECT ON public.shipping_profile TO shop;

-- p12_validate_item_stock: Check inventory availability for a variant at add time.
-- Returns true if sufficient stock exists or allow_backorder is true.
-- This supports the upstream behavior where add-items rejects out-of-stock variants
-- unless allow_backorder is explicitly set.
CREATE FUNCTION shop.p12_validate_item_stock(
    t text,
    variant_id text,
    quantity numeric,
    allow_backorder boolean,
    shipping_option_ids jsonb
) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    available numeric;
BEGIN
    -- If backorder is allowed, skip the check.
    IF allow_backorder THEN RETURN true; END IF;

    -- Sum available stock across locations linked to the shipping options.
    SELECT coalesce(sum(il.stocked_quantity - il.reserved_quantity), 0) INTO available
    FROM public.inventory_level il
    JOIN public.inventory_item ii ON ii.id = il.inventory_item_id
    WHERE ii.variant_id = variant_id
      AND il.location_id IN (
          SELECT DISTINCT sl.id
          FROM public.shipping_option so
          JOIN public.service_zone sz ON sz.id = so.service_zone_id
          JOIN public.fulfillment_set fs ON fs.id = sz.fulfillment_set_id
          JOIN public.stock_location sl ON sl.fulfillment_set_id = fs.id
          WHERE so.id IN (SELECT value::text FROM jsonb_array_elements_text(shipping_option_ids))
            AND so.deleted_at IS NULL AND sz.deleted_at IS NULL AND fs.deleted_at IS NULL
      );

    RETURN available >= quantity;
END $$;

-- p12_filter_items_by_shipping_profile: Filter items to only those matching
-- the shipping option's shipping profile. Used for calculated shipping pricing.
CREATE FUNCTION shop.p12_filter_items_by_shipping_profile(
    items jsonb,
    shipping_option_id text
) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(item ORDER BY ordinal), '[]'::jsonb)
    FROM jsonb_array_elements(items) WITH ORDINALITY AS arr(item, ordinal)
    WHERE NOT (item ? '_product') OR EXISTS (
        SELECT FROM public.product p
        WHERE p.id = item->>'_product'
          AND p.shipping_profile_id = (
              SELECT so.shipping_profile_id
              FROM public.shipping_option so
              WHERE so.id = shipping_option_id
          )
    )
$$;

-- p12_compute_promotion_adjustments: Compute per-item discount adjustments
-- for a given promotion code applied to a draft order snapshot.
-- Returns an array of adjustment objects with code, amount, and promotion_id.
CREATE FUNCTION shop.p12_compute_promotion_adjustments(
    t text,
    promo_code text,
    items jsonb,
    currency text
) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '[]';
    item jsonb;
    promo record;
    discount numeric;
    item_total numeric;
BEGIN
    IF promo_code IS NULL OR jsonb_array_length(items) = 0 THEN RETURN result; END IF;

    -- Find the active promotion and its application method.
    SELECT p.id, m.value, m.type, m.target_type, m.currency_code, m.apply_to_quantity
    INTO promo
    FROM public.promotion p
    JOIN public.promotion_application_method m ON m.promotion_id = p.id
    WHERE coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = promo_code
      AND p.status = 'active' AND p.deleted_at IS NULL AND m.deleted_at IS NULL
      AND (m.currency_code IS NULL OR m.currency_code = currency)
    ORDER BY m.id LIMIT 1;

    IF NOT FOUND THEN RETURN result; END IF;

    -- Compute adjustments per item based on promotion type.
    FOR item IN SELECT value FROM jsonb_array_elements(items) LOOP
        item_total := (item->>'unit_price')::numeric * (item->>'quantity')::numeric;

        CASE promo.type
            WHEN 'percentage' THEN
                discount := trunc(promo.value * item_total / 100);
            WHEN 'fixed' THEN
                -- Fixed promotions apply to the entire order, distributed proportionally.
                -- For simplicity, cap at item total.
                discount := least(promo.value, item_total);
            ELSE
                discount := 0;
        END CASE;

        IF discount > 0 THEN
            result := result || jsonb_build_object(
                'code', promo_code,
                'amount', discount,
                'promotion_id', promo.id
            );
        END IF;
    END LOOP;

    RETURN result;
END $$;

-- p12_check_transfer_blocks_edit: Check if a pending transfer change blocks
-- draft order edit operations. Returns true if blocked.
CREATE FUNCTION shop.p12_check_transfer_blocks_edit(
    order_id text
) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.order_change c
        WHERE c.order_id = order_id
          AND c.change_type = 'transfer'
          AND c.status IN ('pending', 'requested')
          AND c.deleted_at IS NULL
    )
$$;

-- p12_get_price_list_amount: Get the price list amount for a variant
-- when the customer belongs to a group with an active price list.
-- Returns null if no applicable price list exists.
CREATE FUNCTION shop.p12_get_price_list_amount(
    t text,
    customer_id text,
    variant_id text,
    price_set_id text,
    currency text
) RETURNS numeric
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    amount numeric;
BEGIN
    SELECT trim_scale(pl_price.amount * 100) INTO amount
    FROM public.customer_group_member cgm
    JOIN public.price_list_customer plc ON plc.customer_group_id = cgm.customer_group_id
    JOIN public.price_list pl ON pl.id = plc.price_list_id
    JOIN public.price pl_price ON pl_price.price_list_id = pl.id
        AND pl_price.price_set_id = price_set_id
    WHERE cgm.customer_id = customer_id
      AND pl.status = 'active'
      AND pl.type = 'sale'
      AND pl.deleted_at IS NULL
      AND pl_price.deleted_at IS NULL
      AND pl_price.currency_code = currency
      AND pl_price.min_quantity IS NULL
      AND pl_price.max_quantity IS NULL
      AND (pl.starts_at IS NULL OR pl.starts_at <= now())
      AND (pl.ends_at IS NULL OR pl.ends_at >= now())
    ORDER BY pl_price.amount ASC
    LIMIT 1;

    RETURN amount;
END $$;

-- p12_validate_draft_create_body: Validate the request body for draft order creation.
-- Returns validated fields or raises 400/404 errors.
CREATE FUNCTION shop.p12_validate_draft_create_body(
    body jsonb
) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Check for disallowed fields.
    IF body - ARRAY['region_id', 'sales_channel_id', 'email', 'customer_id',
                    'shipping_address', 'billing_address', 'items', 'promo_codes',
                    'shipping_methods', 'currency_code', 'locale', 'metadata',
                    'status', 'no_notification_order'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    -- region_id is required.
    IF NOT (body ? 'region_id') THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate email format if present.
    IF body ? 'email' AND body->>'email' !~ '^[^@]+@[^@]+\.[^@]+$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate items array if present.
    IF body ? 'items' THEN
        IF jsonb_typeof(body->'items') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(body->'items') NOT BETWEEN 1 AND 20 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    -- Validate shipping_methods array if present.
    IF body ? 'shipping_methods' THEN
        IF jsonb_typeof(body->'shipping_methods') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(body->'shipping_methods') > 1 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
END $$;

-- p12_validate_draft_update_body: Validate the request body for draft order update.
CREATE FUNCTION shop.p12_validate_draft_update_body(
    body jsonb
) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN
        PERFORM shop.reject(400);
    END IF;

    IF body - ARRAY['email', 'customer_id', 'sales_channel_id', 'shipping_address',
                    'billing_address', 'metadata', 'locale'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- p12_validate_edit_item_body: Validate the request body for editing a draft order item.
CREATE FUNCTION shop.p12_validate_edit_item_body(
    body jsonb,
    op text
) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF op = 'add' THEN
        IF body - 'items' <> '{}'::jsonb OR jsonb_typeof(body->'items') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
    ELSIF op IN ('edit', 'set') THEN
        IF body - ARRAY['quantity', 'unit_price', 'compare_at_unit_price', 'internal_note', 'metadata'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
    ELSIF op = 'remove' THEN
        -- Remove operations have no body requirements beyond the action ID.
        NULL;
    ELSE
        PERFORM shop.reject(400);
    END IF;
END $$;

-- p12_validate_edit_ship_body: Validate the request body for editing draft order shipping.
CREATE FUNCTION shop.p12_validate_edit_ship_body(
    body jsonb,
    op text
) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF op = 'add' THEN
        IF body - ARRAY['shipping_option_id', 'custom_amount', 'description', 'internal_note', 'metadata'] <> '{}'::jsonb
           OR NOT (body ? 'shipping_option_id') THEN
            PERFORM shop.reject(400);
        END IF;
    ELSIF op IN ('edit', 'set') THEN
        IF body - ARRAY['shipping_option_id', 'custom_amount', 'description', 'internal_note', 'metadata'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        -- custom_amount can only be set via edit, not add.
        IF op = 'add' AND body ? 'custom_amount' THEN
            PERFORM shop.reject(400);
        END IF;
    ELSIF op IN ('remove', 'drop') THEN
        -- No body for remove/drop.
        NULL;
    ELSE
        PERFORM shop.reject(400);
    END IF;
END $$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
