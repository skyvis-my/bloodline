CREATE FUNCTION shop.order_payment(placed public."order") RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN EXISTS (
        SELECT FROM public.order_payment_collection link
        JOIN public.payment_collection p ON p.id = link.payment_collection_id AND p.deleted_at IS NULL
        WHERE link.order_id = placed.id AND link.deleted_at IS NULL
          AND p.metadata->>'tenant' = placed.metadata->>'tenant'
          AND p.metadata->>'subject' = coalesce(placed.metadata->>'payment_subject', placed.metadata->>'subject')
          AND (p.authorized_amount IS NOT NULL
               OR p.status IN ('authorized', 'partially_captured', 'completed'))
    ) THEN 'authorized' ELSE 'pending' END;
$$;

CREATE FUNCTION shop.order_document(placed public."order", admin_view boolean) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', placed.id, 'status', placed.metadata->>'status',
        'payment', shop.order_payment(placed), 'currency', placed.currency_code,
        'region_id', (SELECT coalesce(r.metadata->>'external_id', r.id)
                      FROM public.region r WHERE r.id = placed.region_id),
        'quote', placed.metadata->'quote', 'items', lines.items
    ) || shop.checkout_totals(placed.metadata->'quote', 0) || CASE WHEN admin_view THEN
        jsonb_build_object('subject', placed.metadata->>'subject', 'lines', lines.items)
    ELSE
        jsonb_build_object('currency_code', placed.currency_code)
    END
    FROM LATERAL (
        SELECT coalesce(jsonb_agg(
            jsonb_build_object(
                'product_id', p.metadata->>'external_id', 'title', l.title,
                'quantity', trim_scale(i.quantity),
                'unit_price', trim_scale(coalesce(i.unit_price, l.unit_price) * 100)
            ) || CASE WHEN l.variant_id <> 'variant_' || l.product_id THEN
                jsonb_build_object('variant_id', l.variant_id, 'variant_title', l.variant_title, 'variant_sku', l.variant_sku)
            ELSE '{}'::jsonb END
            || CASE WHEN coalesce(l.metadata, '{}'::jsonb) <> '{}'::jsonb THEN
                jsonb_build_object('metadata', l.metadata)
            ELSE '{}'::jsonb END
            ORDER BY p.metadata->>'external_id', l.variant_id, l.id
        ), '[]'::jsonb) AS items
        FROM public.order_item i
        JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
        LEFT JOIN public.product p ON p.id = l.product_id
            AND p.metadata->>'tenant' = placed.metadata->>'tenant'
        WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
    ) lines;
$$;

CREATE FUNCTION shop.order_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    admin_view boolean := coalesce(body->>'admin' = 'true', false);
    result jsonb;
BEGIN
    SELECT jsonb_build_object('order', shop.order_document(o, admin_view)) INTO result
    FROM public."order" o
    WHERE o.id = rid AND o.deleted_at IS NULL AND NOT o.is_draft_order
      AND o.metadata->>'tenant' = t AND (admin_view OR o.metadata->>'subject' = who);

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF admin_view THEN RETURN result; END IF;
    RETURN jsonb_build_object('type', 'order') || result;
END;
$$;

CREATE FUNCTION shop.order_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    limit_text text := body->>'limit';
    offset_text text := body->>'offset';
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF (body->>'admin' = 'true') IS NOT TRUE THEN
        SELECT jsonb_build_object('orders', coalesce(jsonb_agg(jsonb_build_object(
            'id', o.id, 'status', o.metadata->>'status', 'payment', shop.order_payment(o.entry),
            'currency', o.currency_code, 'total', o.metadata->'quote'->'total',
            'placed', o.created_at
        ) ORDER BY o.created_at DESC, o.id), '[]'::jsonb)) INTO result
        FROM (
            SELECT placed AS entry, placed.id, placed.metadata, placed.currency_code, placed.created_at
            FROM public."order" placed
            WHERE placed.metadata->>'tenant' = t AND placed.metadata->>'subject' = who
              AND placed.deleted_at IS NULL AND NOT placed.is_draft_order
            ORDER BY placed.created_at DESC, placed.id LIMIT 100
        ) o;
        RETURN result;
    END IF;

    IF (limit_text IS NOT NULL AND limit_text !~ '^[0-9]{1,7}$')
       OR (offset_text IS NOT NULL AND offset_text !~ '^[0-9]{1,7}$') THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce(limit_text::integer, 15);
    page_offset := coalesce(offset_text::integer, 0);
    IF page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;

    WITH matches AS (
        SELECT o AS entry, o.id FROM public."order" o
        WHERE o.metadata->>'tenant' = t AND o.deleted_at IS NULL AND NOT o.is_draft_order
    ), page AS (
        SELECT o.* FROM matches o ORDER BY o.id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object(
        'orders', coalesce(jsonb_agg(shop.order_document(o.entry, true) ORDER BY o.id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matches), 'limit', page_limit, 'offset', page_offset
    ) INTO result FROM page o;
    RETURN result;
END;
$$;
