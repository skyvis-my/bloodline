CREATE FUNCTION shop.cart_get(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object('cart', jsonb_build_object(
        'id', c.id,
        'version', c.metadata->'version',
        'completed', c.completed_at IS NOT NULL,
        'quote', c.metadata->'quote',
        'items', COALESCE(lines.items, '[]'::jsonb),
        'total', COALESCE(lines.total, 0),
        'discount_total', 0
    )) INTO result
    FROM public.cart c
    CROSS JOIN LATERAL (
        SELECT jsonb_agg(jsonb_build_object(
            'id', l.id,
            'product_id', p.metadata->>'external_id',
            'variant_id', l.variant_id,
            'title', l.title,
            'quantity', l.quantity,
            'unit_price', (l.unit_price * 100)::bigint,
            'compare_at_unit_price', (l.compare_at_unit_price * 100)::bigint,
            'is_tax_inclusive', l.is_tax_inclusive,
            'metadata', COALESCE(l.metadata, '{}'::jsonb),
            'discount_total', 0,
            'total', (l.unit_price * l.quantity * 100)::bigint
        ) ORDER BY p.metadata->>'external_id', l.variant_id, l.id) AS items,
        sum(l.unit_price * l.quantity * 100)::bigint AS total
        FROM public.cart_line_item l
        JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
        WHERE l.cart_id = c.id AND l.deleted_at IS NULL
    ) lines
    WHERE c.id = rid AND c.deleted_at IS NULL
        AND c.metadata->>'tenant' = t AND c.metadata->>'subject' = who;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.cart_create(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    cart_id text;
    channel text;
    handle text := nullif(current_setting('shop.store_key',true),'');
BEGIN
    IF body - 'sales_channel_id' <> '{}' OR (body ? 'sales_channel_id' AND
       (jsonb_typeof(body->'sales_channel_id') <> 'string' OR body->>'sales_channel_id'='')) THEN
        PERFORM shop.reject(400);
    END IF;
    IF handle IS NOT NULL THEN
        SELECT c.id INTO channel FROM public.sales_channel c
        WHERE c.metadata->>'tenant'=t AND c.deleted_at IS NULL AND NOT c.is_disabled
          AND current_setting('shop.channels',true)::jsonb ? c.id
          AND (NOT body ? 'sales_channel_id' OR coalesce(c.metadata->>'external_id',c.id)=body->>'sales_channel_id')
        ORDER BY c.id LIMIT 1;
        IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
    ELSIF body ? 'sales_channel_id' THEN
        PERFORM shop.reject(400);
    END IF;

    cart_id := shop.uid('cart_');
    INSERT INTO public.cart (id, currency_code, sales_channel_id, metadata)
    VALUES (cart_id, 'usd', channel, jsonb_build_object('store_key',handle,
        'tenant', t, 'subject', who, 'version', 1,
        'quote', NULL, 'details', NULL
    ));
    RETURN shop.cart_get(t, who, cart_id, '{}'::jsonb);
END;
$$;
