CREATE FUNCTION shop.requested_channel(t text, body jsonb) RETURNS text
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    channel text := coalesce(body->>'sales_channel_id',body->>'sales_channel_id[]',body->>'sales_channel_id[0]');
BEGIN
    IF channel IS NOT NULL THEN
        IF num_nonnulls(body->>'sales_channel_id',body->>'sales_channel_id[]',body->>'sales_channel_id[0]') <> 1
            OR channel = '' THEN PERFORM shop.reject(400); END IF;
        IF NOT coalesce(nullif(current_setting('shop.channels',true),'')::jsonb ? shop.pid(t,channel),false)
            THEN RAISE SQLSTATE 'BC422'; END IF;
    END IF;
    RETURN shop.pid(t,channel);
END $$;

CREATE FUNCTION shop.product_rows(t text, storefront boolean, sought_id text)
RETURNS TABLE (internal_id text, id text, title text, unit_price numeric, stock numeric, metadata jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT p.id, p.metadata->>'external_id', p.title, trim_scale(price.amount * 100),
           trim_scale(level.stocked_quantity), p.metadata - ARRAY['tenant', 'external_id']
    FROM public.product p
    JOIN public.product_variant v ON v.id = 'variant_' || p.id AND v.product_id = p.id
        AND v.deleted_at IS NULL
    JOIN public.product_variant_price_set vp ON vp.variant_id = v.id AND vp.deleted_at IS NULL
    JOIN public.price_set prices ON prices.id = vp.price_set_id AND prices.deleted_at IS NULL
    JOIN public.price price ON price.id = 'price_' || p.id AND price.price_set_id = prices.id
        AND price.currency_code = 'usd' AND price.price_list_id IS NULL AND price.deleted_at IS NULL
    JOIN public.product_variant_inventory_item vi ON vi.variant_id = v.id
        AND vi.inventory_item_id = 'iitem_' || p.id AND vi.deleted_at IS NULL
    JOIN public.inventory_item item ON item.id = vi.inventory_item_id AND item.deleted_at IS NULL
    JOIN public.inventory_level level ON level.id = 'ilevel_' || p.id
        AND level.inventory_item_id = item.id AND level.deleted_at IS NULL
    WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL
      AND (NOT storefront OR (p.status = 'published' AND shop.channel_allows(p.id)))
      AND (sought_id IS NULL OR (
          p.id = shop.pid(t, sought_id) AND p.metadata->>'external_id' = sought_id));
$$;

CREATE FUNCTION shop.product_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;

    SELECT jsonb_build_object('product', (to_jsonb(p) - 'internal_id') || jsonb_build_object(
        'images', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', i.id, 'url', i.url) ORDER BY i.id)
            FROM public.image i WHERE i.product_id = p.internal_id AND i.deleted_at IS NULL
        ), '[]'::jsonb))) INTO result
    FROM shop.product_rows(t, coalesce((body->>'storefront')::boolean, true), rid) p;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.product_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    storefront boolean := coalesce((body->>'storefront')::boolean, true);
    term text := body->>'q';
    channel text := shop.requested_channel(t,body);
    requested_limit text := body->>'limit';
    requested_offset text := body->>'offset';
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF (requested_limit IS NOT NULL AND requested_limit !~ '^[0-9]{1,7}$')
       OR (requested_offset IS NOT NULL AND requested_offset !~ '^[0-9]{1,7}$')
       OR (term IS NOT NULL AND (octet_length(term) NOT BETWEEN 1 AND 64
           OR term <> btrim(term) OR term ~ '[[:cntrl:]]')) THEN
        PERFORM shop.reject(400);
    END IF;

    page_limit := coalesce(requested_limit::integer, CASE WHEN term IS NULL THEN 50 ELSE 20 END);
    page_offset := coalesce(requested_offset::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 50 OR page_offset NOT BETWEEN 0 AND 10000 THEN
        PERFORM shop.reject(400);
    END IF;

    WITH matches AS (
        SELECT p.id, p.title, p.unit_price, p.stock
        FROM shop.product_rows(t, storefront, NULL) p
        WHERE (term IS NULL OR strpos(lower(p.title), lower(term)) > 0)
          AND (channel IS NULL OR shop.channel_allows(p.internal_id,channel))
    ), page AS (
        SELECT * FROM matches ORDER BY id
        LIMIT CASE WHEN storefront OR term IS NOT NULL OR requested_limit IS NOT NULL
            OR requested_offset IS NOT NULL THEN page_limit END OFFSET page_offset
    )
    SELECT jsonb_build_object('count', (SELECT count(*) FROM matches),
        'products', coalesce(jsonb_agg(to_jsonb(page) ORDER BY page.id), '[]'::jsonb))
        INTO result FROM page;

    IF storefront OR term IS NOT NULL OR requested_limit IS NOT NULL OR requested_offset IS NOT NULL THEN
        result := result || jsonb_build_object('limit', page_limit, 'offset', page_offset);
    END IF;
    IF term IS NOT NULL THEN result := result || jsonb_build_object('q', term); END IF;
    RETURN result;
END;
$$;
