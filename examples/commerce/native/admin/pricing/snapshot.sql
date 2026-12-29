-- A STABLE calculation keeps all policy reads on the same statement snapshot.
-- Quote and checkout both hold the cart lock before asking for this calculation.
CREATE FUNCTION shop.pricing_snapshot(held public.cart, details jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    t text := held.metadata->>'tenant';
    destination text := details->>'country';
    area text;
    customer_aliases jsonb;
    region_aliases jsonb;
    channel_aliases jsonb;
    audiences jsonb;
    units jsonb;
    promotion text;
    subtotal numeric;
    discount numeric;
    net numeric;
    tax numeric;
    shipping numeric;
    total numeric;
BEGIN
    SELECT r.id, jsonb_build_array(r.id, r.metadata->>'external_id') INTO area, region_aliases
    FROM public.region r
    WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL
      AND r.currency_code = held.currency_code
      AND (r.metadata->>'country' = destination OR (r.metadata->'countries') ? destination)
    ORDER BY (r.id = held.region_id) DESC NULLS LAST, r.updated_at DESC, r.id LIMIT 1;
    IF area IS NULL AND destination = 'us' THEN
        area := 'reg_us';
        region_aliases := jsonb_build_array(area);
    END IF;

    SELECT jsonb_build_array(c.id, c.metadata->>'subject', shop.pricing_rules_external(t, c.id))
    INTO customer_aliases
    FROM public.customer c
    WHERE c.id = held.customer_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t;
    SELECT jsonb_build_array(c.id, c.metadata->>'external_id', shop.pricing_rules_external(t, c.id))
    INTO channel_aliases
    FROM public.sales_channel c
    WHERE c.id = held.sales_channel_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t;
    SELECT coalesce(jsonb_agg(DISTINCT member.id), '[]'::jsonb) INTO audiences
    FROM shop.pricing_groups(t, held.customer_id) g
    CROSS JOIN LATERAL (VALUES (g.id), (g.external_id), (shop.pricing_rules_external(t, g.id))) member(id)
    WHERE member.id IS NOT NULL;

    WITH priced AS MATERIALIZED (
        SELECT l.id, l.quantity,
            shop.pricing_unit(t, base.price_set_id, base.amount, held.currency_code,
                l.quantity, area, audiences) AS amount
        FROM public.cart_line_item l
        JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
            AND p.status = 'published' AND p.deleted_at IS NULL
        JOIN public.product_variant v ON v.id = l.variant_id AND v.product_id = p.id AND v.deleted_at IS NULL
        CROSS JOIN LATERAL shop.variant_base_price(v.id, held.currency_code) base
        WHERE l.cart_id = held.id AND l.deleted_at IS NULL AND l.quantity > 0
    )
    SELECT jsonb_object_agg(id, amount), sum(quantity * amount * 100)
    INTO units, subtotal FROM priced
    HAVING count(amount) = (
        SELECT count(*) FROM public.cart_line_item WHERE cart_id = held.id AND deleted_at IS NULL
    );
    IF subtotal IS NULL THEN PERFORM shop.reject(400); END IF;

    SELECT offer.promotion_id, offer.discount INTO promotion, discount
    FROM shop.pricing_coupon(t, details->>'coupon', subtotal, held.currency_code,
        jsonb_strip_nulls(jsonb_build_object(
            'customer', customer_aliases,
            'customer_group', CASE WHEN customer_aliases IS NOT NULL THEN audiences END,
            'region', region_aliases, 'sales_channel', channel_aliases,
            'country', jsonb_build_array(destination),
            'currency_code', jsonb_build_array(held.currency_code)
        ))) offer;
    net := subtotal - discount;
    tax := shop.pricing_tax(held, destination, area, units, subtotal, net);
    shipping := CASE WHEN net >= 3000 THEN 0 ELSE 300 END;
    total := net + tax + shipping;
    IF total IS NULL OR discount NOT BETWEEN 0 AND subtotal OR tax < 0
       OR greatest(subtotal, total) > 9223372036854775807 THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN jsonb_build_object('units', units, 'promotion_id', promotion, 'quote', jsonb_build_object(
        'subtotal', subtotal::bigint, 'discount', discount::bigint, 'tax', tax::bigint,
        'shipping', shipping::bigint, 'total', total::bigint, 'currency', held.currency_code,
        'delivery', 'ground'
    ));
END;
$$;
