CREATE FUNCTION shop.variant_rows(t text, product_key text, variant_key text)
RETURNS TABLE (id text, document jsonb, options jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT v.id, jsonb_build_object(
        'id', v.id, 'product_id', p.metadata->>'external_id', 'title', v.title,
        'sku', coalesce(v.metadata->>'sku', v.sku), 'unit_price', trim_scale(price.amount * 100),
        'allow_backorder', v.allow_backorder,
        'inventory_quantity', CASE WHEN v.manage_inventory THEN stock.available ELSE 0 END),
        coalesce(nullif(v.metadata->'options', 'null'), '{}'::jsonb)
    FROM public.product p
    JOIN public.product_variant v ON v.product_id = p.id AND v.deleted_at IS NULL
    CROSS JOIN LATERAL shop.variant_base_price(v.id, 'usd') price
    LEFT JOIN LATERAL (
        SELECT coalesce(min(CASE WHEN link.required > 0
            THEN floor(coalesce(level.available, 0) / link.required) ELSE 0 END), 0) AS available
        FROM shop.variant_components(t, v.id) link
        LEFT JOIN LATERAL (
            SELECT sum(l.available) AS available
            FROM shop.stock_levels(ARRAY(
                SELECT site.location_id FROM shop.stock_locations(t,
                    CASE WHEN coalesce(current_setting('shop.store_key', true), '') <> '' THEN ARRAY(
                        SELECT scope.sales_channel_id FROM public.product_sales_channel scope
                        WHERE scope.product_id = p.id AND scope.deleted_at IS NULL
                          AND nullif(current_setting('shop.channels',true),'')::jsonb ? scope.sales_channel_id
                    ) END
                ) site
            )) l
            WHERE l.item_id = link.item_id
        ) level ON true
    ) stock ON v.manage_inventory
    WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND shop.channel_allows(p.id) AND p.deleted_at IS NULL
      AND (product_key IS NULL OR (p.id = shop.pid(t, product_key) AND p.metadata->>'external_id' = product_key))
      AND (variant_key IS NULL OR v.id = variant_key);
$$;

CREATE FUNCTION shop.variants(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.product p
        WHERE p.id = shop.pid(t, rid) AND p.metadata->>'external_id' = rid
          AND p.metadata->>'tenant' = t AND p.status = 'published' AND shop.channel_allows(p.id) AND p.deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(404);
    END IF;

    RETURN (SELECT jsonb_build_object('product_id', rid, 'variants', coalesce(jsonb_agg(
        (v.document - ARRAY['product_id', 'allow_backorder', 'inventory_quantity']) ||
        jsonb_build_object('options', v.options) ORDER BY v.id), '[]'::jsonb))
        FROM shop.variant_rows(t, rid, NULL) v);
END;
$$;

CREATE FUNCTION shop.variant_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;
    SELECT jsonb_build_object('variant', v.document) INTO result FROM shop.variant_rows(t, NULL, rid) v;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.variant_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN (SELECT jsonb_build_object('variants', coalesce(jsonb_agg(v.document ORDER BY v.id), '[]'::jsonb),
        'count', count(*)) FROM shop.variant_rows(t, NULL, NULL) v);
END;
$$;
