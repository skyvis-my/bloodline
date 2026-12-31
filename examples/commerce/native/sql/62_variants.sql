CREATE FUNCTION shop.variant_sites(t text, product_key text, chosen text)
RETURNS text[] LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT ARRAY(SELECT site.location_id FROM shop.stock_locations(t,
        CASE WHEN coalesce(current_setting('shop.store_key', true), '') <> '' THEN ARRAY(
            SELECT scope.sales_channel_id FROM public.product_sales_channel scope
            WHERE scope.product_id = product_key AND scope.deleted_at IS NULL
              AND (chosen IS NULL OR scope.sales_channel_id = chosen)
              AND nullif(current_setting('shop.channels',true),'')::jsonb ? scope.sales_channel_id
        ) END
    ) site)
$$;

CREATE FUNCTION shop.available_units(t text, variant_key text, sites text[])
RETURNS numeric LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(min(CASE WHEN link.required > 0
        THEN floor(coalesce(level.available, 0) / link.required) ELSE 0 END), 0)
    FROM shop.variant_components(t, variant_key) link
    LEFT JOIN LATERAL (
        SELECT sum(l.available) AS available FROM shop.stock_levels(sites) l
        WHERE l.item_id = link.item_id
    ) level ON true
$$;

CREATE FUNCTION shop.variant_rows(t text, product_key text, variant_key text, chosen text DEFAULT NULL)
RETURNS TABLE (id text, document jsonb, options jsonb)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT v.id, jsonb_build_object(
        'id', v.id, 'product_id', p.metadata->>'external_id', 'title', v.title,
        'sku', coalesce(v.metadata->>'sku', v.sku), 'unit_price', trim_scale(price.amount * 100),
        'allow_backorder', v.allow_backorder) ||
        -- An unmanaged variant has no availability to report, so the field is absent rather than
        -- zero: a store reading 0 would refuse a sale the merchant never limited.
        CASE WHEN v.manage_inventory THEN jsonb_build_object(
            'inventory_quantity', shop.available_units(t,v.id,shop.variant_sites(t,p.id,chosen)))
            ELSE '{}'::jsonb END,
        coalesce(nullif(v.metadata->'options', 'null'), '{}'::jsonb)
    FROM public.product p
    JOIN public.product_variant v ON v.product_id = p.id AND v.deleted_at IS NULL
    CROSS JOIN LATERAL shop.variant_base_price(v.id, 'usd') price
    WHERE p.metadata->>'tenant' = t AND p.status = 'published' AND shop.channel_allows(p.id,chosen) AND p.deleted_at IS NULL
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
    area public.region;
    amount numeric;
BEGIN
    IF rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;
    SELECT jsonb_build_object('variant', v.document) INTO result FROM shop.variant_rows(t, NULL, rid) v;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF 'calculated_price' = ANY(string_to_array(body->>'fields',',')) THEN
        area := shop.store_region(t,coalesce(body->>'region_id','reg_us'));
        IF area.id IS NULL THEN PERFORM shop.reject(404); END IF;
        SELECT trim_scale(price.amount * 100) INTO amount FROM shop.variant_base_price(rid,area.currency_code) price;
        result := jsonb_set(result,'{variant,calculated_price}',CASE WHEN amount IS NULL THEN 'null'::jsonb
            ELSE jsonb_build_object('calculated_amount',amount,'currency_code',area.currency_code) END);
    END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.variant_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    named jsonb := coalesce(body->'sales_channel_id', body->'sales_channel_id[]');
    places integer;
BEGIN
    -- Availability is the minimum across the locations a single channel reaches, so the router
    -- refuses to guess when the query names more than one channel. A publishable key holding
    -- several channels stays usable: naming one of them resolves the question.
    SELECT count(DISTINCT value #>> '{}') INTO places
        FROM jsonb_array_elements(CASE WHEN jsonb_typeof(named) = 'array' THEN named
            ELSE jsonb_build_array(named) END)
        WHERE coalesce(value #>> '{}', '') <> '';
    IF places > 1 THEN
        PERFORM shop.refuse('invalid_data',
            'Inventory availability cannot be calculated in the given context. Either provide a single sales channel id or configure a single sales channel in the publishable key');
    END IF;
    RETURN (SELECT jsonb_build_object('variants', coalesce(jsonb_agg(v.document ORDER BY v.id), '[]'::jsonb),
        'count', count(*)) FROM shop.variant_rows(t, NULL, NULL,shop.requested_channel(t,body)) v);
END;
$$;
