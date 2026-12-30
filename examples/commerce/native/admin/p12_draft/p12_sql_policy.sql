-- p12 Draft Orders -- Authorization and Policy Helpers
-- These functions provide policy checks for draft order operations.
-- They are designed to be called from route handlers but require wiring
-- into existing entry points (see guides/parity/p12_draft/PATCHES.md).

GRANT SELECT ON public.order_change TO shop;

-- Check if an order has a pending or requested transfer change.
-- Returns true if a transfer is in progress, false otherwise.
CREATE FUNCTION shop.p12_has_pending_transfer(order_id text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.order_change c
        WHERE c.order_id = order_id AND c.change_type = 'transfer'
          AND c.status IN ('pending', 'requested') AND c.deleted_at IS NULL
    )
$$;

-- Validate that a draft order can be edited: no pending transfer.
-- Raises 400 if a transfer is in progress.
CREATE FUNCTION shop.p12_check_no_pending_transfer(placed public."order") RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF shop.p12_has_pending_transfer(placed.id) THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Resolve a promotion by code, returning NULL instead of raising 404 when deleted.
-- This supports the upstream behavior where deleted promotions result in empty
-- promotion lists rather than errors.
CREATE FUNCTION shop.p12_promotion_id_optional(t text, wanted_code text) RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT p.id FROM public.promotion p
    WHERE coalesce(p.metadata #>> '{_bloodline,tenant}', p.metadata->>'tenant') = t
      AND p.deleted_at IS NULL AND p.status = 'active'
      AND coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = wanted_code
    ORDER BY p.id LIMIT 1;
$$;

-- Filter promo codes to only include those that still resolve to active promotions.
-- Deleted or inactive promotions are silently dropped, matching upstream behavior.
CREATE FUNCTION shop.p12_filter_valid_promo_codes(t text, codes jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '[]';
    code text;
BEGIN
    IF jsonb_typeof(codes) IS DISTINCT FROM 'array' THEN
        RETURN result;
    END IF;
    FOR code IN SELECT value FROM jsonb_array_elements_text(codes) LOOP
        IF shop.p12_promotion_id_optional(t, code) IS NOT NULL THEN
            result := result || to_jsonb(code);
        END IF;
    END LOOP;
    RETURN result;
END $$;

-- Compute per-item discount adjustments for a draft order preview.
-- Supports percentage and fixed promotions targeting items or orders.
CREATE FUNCTION shop.p12_item_adjustments(t text, snapshot jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '[]';
    item jsonb;
    promo_code text;
    promo record;
    discount numeric;
    item_total numeric;
BEGIN
    promo_code := snapshot->'promo_codes'->>0;
    IF promo_code IS NULL THEN RETURN result; END IF;

    -- Find the promotion and its application method.
    SELECT p.id, m.value, m.type, m.target_type
    INTO promo
    FROM public.promotion p
    JOIN public.promotion_application_method m ON m.promotion_id = p.id
    WHERE coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = promo_code
      AND p.status = 'active' AND p.deleted_at IS NULL AND m.deleted_at IS NULL
    ORDER BY m.id LIMIT 1;

    IF NOT FOUND THEN RETURN result; END IF;

    -- Compute adjustments per item.
    FOR item IN SELECT value FROM jsonb_array_elements(snapshot->'items') LOOP
        item_total := (item->>'unit_price')::numeric * (item->>'quantity')::numeric;

        CASE promo.target_type
            WHEN 'order' THEN
                -- For order-level promotions, distribute proportionally.
                discount := CASE promo.type
                    WHEN 'percentage' THEN trunc(promo.value * item_total / 100)
                    WHEN 'fixed' THEN trunc(promo.value * item_total / shop.p12_snapshot_subtotal(snapshot))
                    ELSE 0
                END;
            WHEN 'item' THEN
                -- For item-level promotions, apply directly.
                discount := CASE promo.type
                    WHEN 'percentage' THEN trunc(promo.value * item_total / 100)
                    WHEN 'fixed' THEN least(promo.value, item_total)
                    ELSE 0
                END;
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

-- Compute the subtotal of a draft snapshot (sum of unit_price * quantity for all items).
CREATE FUNCTION shop.p12_snapshot_subtotal(snapshot jsonb) RETURNS numeric
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(sum((line->>'unit_price')::numeric * (line->>'quantity')::numeric), 0)
    FROM jsonb_array_elements(snapshot->'items') AS line
$$;

-- Compute shipping method adjustments for a draft order preview.
-- Used when a shipping-targeted promotion is applied.
CREATE FUNCTION shop.p12_shipping_adjustments(t text, snapshot jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := '[]';
    method jsonb;
    promo_code text;
    promo record;
    discount numeric;
    shipping_total numeric;
BEGIN
    promo_code := snapshot->'promo_codes'->>0;
    IF promo_code IS NULL THEN RETURN result; END IF;

    -- Find shipping-targeted promotion.
    SELECT p.id, m.value, m.type
    INTO promo
    FROM public.promotion p
    JOIN public.promotion_application_method m ON m.promotion_id = p.id
    WHERE coalesce(p.metadata #>> '{_bloodline,code}', p.metadata->>'external_id', p.code) = promo_code
      AND p.status = 'active' AND p.deleted_at IS NULL AND m.deleted_at IS NULL
      AND m.target_type = 'shipping'
    ORDER BY m.id LIMIT 1;

    IF NOT FOUND THEN RETURN result; END IF;

    shipping_total := coalesce(sum((m->>'amount')::numeric), 0)
    FROM jsonb_array_elements(snapshot->'shipping_methods') m;

    IF shipping_total = 0 THEN RETURN result; END IF;

    -- Apply to each shipping method proportionally.
    FOR method IN SELECT value FROM jsonb_array_elements(snapshot->'shipping_methods') LOOP
        discount := CASE promo.type
            WHEN 'percentage' THEN trunc(promo.value * (method->>'amount')::numeric / 100)
            WHEN 'fixed' THEN trunc(promo.value * (method->>'amount')::numeric / shipping_total)
            ELSE 0
        END;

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

-- Check inventory availability for a variant at add time.
-- Returns true if sufficient stock is available across relevant locations.
-- This supports the upstream behavior of rejecting out-of-stock items at add time
-- unless allow_backorder is true.
CREATE FUNCTION shop.p12_check_stock_available(
    t text,
    variant_id text,
    quantity numeric,
    sales_channel text
) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    available numeric;
BEGIN
    -- Sum available stock across locations associated with the sales channel.
    SELECT coalesce(sum(il.stocked_quantity - il.reserved_quantity), 0) INTO available
    FROM public.inventory_item ii
    JOIN public.inventory_level il ON il.inventory_item_id = ii.id
    JOIN public.stock_location sl ON sl.id = il.location_id
    WHERE ii.variant_id = variant_id
      AND ii.deleted_at IS NULL
      AND il.deleted_at IS NULL
      AND sl.deleted_at IS NULL
      AND EXISTS (
          SELECT FROM public.sales_channel_location scl
          WHERE scl.sales_channel_id = sales_channel
            AND scl.location_id = sl.id
            AND scl.deleted_at IS NULL
      );

    RETURN available >= quantity;
END $$;

REVOKE EXECUTE ON FUNCTION
    shop.p12_has_pending_transfer(text),
    shop.p12_check_no_pending_transfer(public."order"),
    shop.p12_promotion_id_optional(text, text),
    shop.p12_filter_valid_promo_codes(text, jsonb),
    shop.p12_item_adjustments(text, jsonb),
    shop.p12_snapshot_subtotal(jsonb),
    shop.p12_shipping_adjustments(text, jsonb),
    shop.p12_check_stock_available(text, text, numeric, text)
FROM PUBLIC;
