GRANT SELECT (item_id, version, amount, code, promotion_id, deleted_at)
    ON public.order_line_item_adjustment TO shop;
GRANT UPDATE (is_tax_inclusive) ON public.order_line_item TO shop;

CREATE FUNCTION shop.edit_discounts(placed public."order", amounts jsonb, sources jsonb, freight numeric)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    -- Carry redeemed allocations in their original order. A reduction can
    -- lower an allocation, and a new line has no previous allocation.
    WITH snapshot AS (
        SELECT CASE WHEN jsonb_typeof(placed.metadata->'pricing_applied') = 'object'
            THEN placed.metadata->'pricing_applied' ELSE '{}'::jsonb END AS applied
    ), offers AS (
        SELECT value AS offer, position, snapshot.applied ? 'offers' AS stacked
        FROM snapshot, jsonb_array_elements(coalesce(snapshot.applied->'offers', jsonb_build_array(
            snapshot.applied || jsonb_build_object(
                'code', coalesce(placed.metadata->>'pricing_promotion_code',
                    nullif(placed.metadata#>>'{details,coupon}', '')),
                'shipping_discount', coalesce(placed.metadata->'pricing_shipping_discount', '0'::jsonb)
            )))) WITH ORDINALITY AS prior(value, position)
    ), previous_items AS (
        SELECT line.id, line.gross, a.amount * 100 AS amount, a.code, a.promotion_id
        FROM jsonb_to_recordset(amounts) AS line(id text, gross numeric)
        JOIN public.order_line_item_adjustment a ON a.item_id = sources->>line.id
            AND a.version = placed.version AND a.deleted_at IS NULL
    ), rated AS (
        SELECT o.position, a.id, a.gross, sum(a.amount) AS amount
        FROM offers o JOIN previous_items a ON NOT o.stacked
            OR (a.code IS NOT DISTINCT FROM o.offer->>'code'
                AND a.promotion_id IS NOT DISTINCT FROM o.offer->>'promotion_id')
        GROUP BY o.position, a.id, a.gross
    ), limited AS (
        SELECT position, id, greatest(0, least(amount, gross - coalesce(
            sum(amount) OVER (PARTITION BY id ORDER BY position ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING),
            0))) AS amount
        FROM rated
    ), freight_offers AS (
        SELECT position, offer, coalesce((offer->>'shipping_discount')::numeric, 0) AS amount
        FROM offers
    ), freight_limited AS (
        SELECT position, offer, greatest(0, least(amount, freight - coalesce(
            sum(amount) OVER (ORDER BY position ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0))) AS amount
        FROM freight_offers
    ), adjusted AS (
        SELECT o.position, o.amount AS shipping_discount,
            o.amount + coalesce(sum(l.amount), 0) AS discount,
            o.offer || jsonb_build_object('shipping_discount', o.amount,
                'discount', o.amount + coalesce(sum(l.amount), 0), 'line_discounts', coalesce(
                    jsonb_object_agg(l.id, l.amount) FILTER (WHERE l.amount > 0), '{}'::jsonb)) AS offer
        FROM freight_limited o LEFT JOIN limited l USING (position)
        GROUP BY o.position, o.amount, o.offer
    ), item_totals AS (
        SELECT id, sum(amount) AS amount FROM limited GROUP BY id HAVING sum(amount) > 0
    )
    SELECT CASE WHEN coalesce(snapshot.applied ? 'offers', false) THEN
        jsonb_build_object('offers', coalesce((SELECT jsonb_agg(offer ORDER BY position) FROM adjusted
            WHERE discount > 0), '[]'::jsonb),
            'line_discounts', coalesce((SELECT jsonb_object_agg(id, amount) FROM item_totals), '{}'::jsonb),
            'discount', coalesce((SELECT sum(discount) FROM adjusted), 0),
            'shipping_discount', coalesce((SELECT sum(shipping_discount) FROM adjusted), 0))
    ELSE (SELECT offer FROM adjusted) END
    FROM snapshot;
$$;

CREATE FUNCTION shop.edit_tax(placed public."order", amounts jsonb, subtotal numeric, discount numeric,
                              line_discounts jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    source public.cart;
    country text := lower(placed.metadata#>>'{details,country}' COLLATE "C");
    province text := placed.metadata#>>'{details,province}';
    address record;
    region text;
BEGIN
    IF country IS NULL OR province IS NULL THEN
        SELECT lower(a.country_code COLLATE "C") AS country_code, shop.tax_province(a.province) AS province INTO address
        FROM public.order_address a WHERE a.id = placed.shipping_address_id AND a.deleted_at IS NULL;
        country := coalesce(country, address.country_code);
        IF address.country_code = country THEN province := coalesce(province, address.province); END IF;
    END IF;
    source.metadata := placed.metadata;
    source.region_id := placed.region_id;
    source.currency_code := placed.currency_code;
    BEGIN
        region := shop.cart_pricing_region(source, country);
        RETURN shop.pricing_line_tax(placed.metadata->>'tenant', country, province, region, placed.currency_code,
            amounts, subtotal, subtotal - discount, line_discounts);
    EXCEPTION WHEN SQLSTATE 'BC400' THEN
        PERFORM shop.reject(409);
        RETURN NULL;
    END;
END;
$$;
