-- The quote is the amount accepted by checkout. An unquoted cart can still
-- show merchandise value, but must not reuse allocations from a prior version.
CREATE FUNCTION shop.checkout_totals(quote jsonb, unquoted numeric) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'subtotal', coalesce((quote->>'subtotal')::numeric, unquoted),
        'discount_total', coalesce((quote->>'discount')::numeric, 0),
        'tax_total', coalesce((quote->>'tax')::numeric, 0),
        'shipping_total', coalesce((quote->>'shipping')::numeric, 0),
        'total', coalesce((quote->>'total')::numeric, unquoted))
$$;

CREATE FUNCTION shop.cart_get(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
    held public.cart;
    preview jsonb;
    applied jsonb;
BEGIN
    SELECT * INTO held FROM public.cart c
    WHERE c.id = rid AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
      AND c.metadata->>'subject' = who;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF jsonb_typeof(held.metadata->'quote') = 'object' THEN
        applied := held.metadata->'pricing_applied';
    ELSIF held.metadata->'details' ? 'coupons' THEN
        preview := shop.pricing_snapshot(held, held.metadata->'details', false, true);
        applied := preview->'applied';
    END IF;
    SELECT jsonb_build_object('cart', jsonb_build_object(
        'promotions', shop.cart_promotion_rows(t, applied),
        'id', c.id,
        'region_id', (SELECT coalesce(r.metadata->>'external_id', r.id)
            FROM public.region r WHERE r.id = c.region_id),
        'currency_code', c.currency_code,
        'version', c.metadata->'version',
        'completed', c.completed_at IS NOT NULL,
        'quote', c.metadata->'quote',
        'items', COALESCE(lines.items, '[]'::jsonb)
    ) || shop.checkout_totals(c.metadata->'quote', lines.total) ||
        CASE WHEN preview IS NULL THEN '{}'::jsonb ELSE jsonb_build_object(
            'discount_total', (applied->>'discount')::numeric,
            'total', lines.total - (applied->>'discount')::numeric) END) INTO result
    FROM (SELECT held.*) c
    CROSS JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object(
            'id', l.id,
            'product_id', p.metadata->>'external_id',
            'variant_id', l.variant_id,
            'title', l.title,
            'quantity', l.quantity,
            'unit_price', (pricing.unit_price * 100)::bigint,
            'compare_at_unit_price', (l.compare_at_unit_price * 100)::bigint,
            'is_tax_inclusive', CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object'
                THEN l.is_tax_inclusive ELSE false END,
            'metadata', COALESCE(l.metadata, '{}'::jsonb),
            'subtotal', amounts.gross,
            'adjustments', shop.cart_promotion_adjustments(t, l.id, applied, NULL),
            'discount_total', amounts.discount,
            'tax_total', amounts.tax,
            'total', amounts.gross - amounts.discount + amounts.tax
        ) ORDER BY p.metadata->>'external_id', l.variant_id, l.id) AS items,
        -- A missing base price leaves the cart without a complete subtotal.
        CASE WHEN count(amounts.gross) = count(*) THEN coalesce(sum(amounts.gross)::bigint, 0)
            END AS total
        FROM public.cart_line_item l
        JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
        LEFT JOIN LATERAL (
            SELECT price.amount FROM shop.variant_base_price(l.variant_id, c.currency_code) price
            WHERE jsonb_typeof(c.metadata->'quote') IS DISTINCT FROM 'object'
        ) base ON true
        CROSS JOIN LATERAL (
            -- An invalidated quote can leave its member prices on stored lines.
            SELECT CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object' THEN l.unit_price
                ELSE coalesce((preview->'units'->>l.id)::numeric, base.amount)
                END AS unit_price
        ) pricing
        CROSS JOIN LATERAL (
            SELECT (pricing.unit_price * l.quantity * 100)::bigint AS gross,
                coalesce((applied->'line_discounts'->>l.id)::numeric::bigint, 0) AS discount,
                CASE WHEN jsonb_typeof(c.metadata->'quote') = 'object'
                    THEN coalesce((c.metadata->'pricing_line_taxes'->l.id->>'amount')::numeric::bigint, 0)
                    ELSE 0 END AS tax
        ) amounts
        WHERE l.cart_id = c.id AND l.deleted_at IS NULL
    ) lines;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.cart_create(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    cart_id text;
    channel text;
    handle text := nullif(current_setting('shop.store_key',true),'');
    area public.region;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['sales_channel_id','region_id'] <> '{}'
       OR (body ? 'sales_channel_id' AND
           (jsonb_typeof(body->'sales_channel_id') <> 'string' OR body->>'sales_channel_id' = ''))
       OR (body ? 'region_id' AND
           (jsonb_typeof(body->'region_id') <> 'string' OR octet_length(body->>'region_id') NOT BETWEEN 1 AND 255)) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'region_id' THEN
        area := shop.store_region(t, body->>'region_id');
        IF area.id IS NULL THEN PERFORM shop.reject(404); END IF;
    END IF;
    IF handle IS NOT NULL THEN
        SELECT c.id INTO channel FROM public.sales_channel c
        WHERE c.metadata->>'tenant'=t AND c.deleted_at IS NULL AND NOT c.is_disabled
          AND nullif(current_setting('shop.channels',true),'')::jsonb ? c.id
          AND (NOT body ? 'sales_channel_id' OR coalesce(c.metadata->>'external_id',c.id)=body->>'sales_channel_id')
        ORDER BY c.id LIMIT 1;
        IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
    ELSIF body ? 'sales_channel_id' THEN
        PERFORM shop.reject(400);
    END IF;

    cart_id := shop.uid('cart_');
    INSERT INTO public.cart (id, region_id, currency_code, sales_channel_id, metadata)
    VALUES (cart_id, area.id, coalesce(area.currency_code, 'usd'), channel, jsonb_build_object('store_key',handle,
        'tenant', t, 'subject', who, 'version', 1,
        'quote', NULL, 'details', NULL
    ));
    RETURN shop.cart_get(t, who, cart_id, '{}'::jsonb);
END;
$$;
