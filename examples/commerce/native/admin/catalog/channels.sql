GRANT SELECT, INSERT ON public.sales_channel TO shop;
GRANT UPDATE (name, description, is_disabled, metadata, updated_at, deleted_at) ON public.sales_channel TO shop;
GRANT SELECT, INSERT ON public.product_sales_channel TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.product_sales_channel TO shop;
GRANT SELECT ON public.sales_channel_stock_location, public.stock_location TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.sales_channel_stock_location TO shop;
GRANT UPDATE (default_sales_channel_id, updated_at) ON public.store TO shop;

CREATE FUNCTION shop.catalog_channel_doc(c public.sales_channel) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT (to_jsonb(c) - 'metadata') || jsonb_build_object(
        'id', coalesce(c.metadata->>'external_id', c.id),
        'kind', coalesce(c.metadata->>'kind', 'online'),
        'currency', coalesce(c.metadata->>'currency', 'usd'));
$$;

CREATE FUNCTION shop.catalog_channel_matches_key(t text, channel_id text, key_id text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    RETURN EXISTS (
        SELECT FROM public.publishable_api_key_sales_channel link
        JOIN public.api_key key ON key.id = link.publishable_key_id
            AND key.type = 'publishable' AND key.deleted_at IS NULL AND key.revoked_at IS NULL
        JOIN public.sales_channel channel ON channel.id = link.sales_channel_id
            AND channel.deleted_at IS NULL AND channel.metadata->>'tenant' = t
        WHERE link.sales_channel_id = channel_id AND link.publishable_key_id = shop.pid(t, key_id)
          AND link.deleted_at IS NULL);
END;
$$;
REVOKE EXECUTE ON FUNCTION shop.catalog_channel_matches_key(text, text, text) FROM PUBLIC;

CREATE FUNCTION shop.catalog_channel_detach_keys(t text, channel_id text) RETURNS void
LANGUAGE sql VOLATILE SECURITY DEFINER SET search_path = pg_catalog AS $$
    UPDATE public.publishable_api_key_sales_channel link
    SET deleted_at = now(), updated_at = now()
    WHERE link.sales_channel_id = channel_id AND link.deleted_at IS NULL
      AND EXISTS (SELECT FROM public.sales_channel channel
          WHERE channel.id = channel_id AND channel.metadata->>'tenant' = t
            AND channel.deleted_at IS NOT NULL);
$$;
REVOKE EXECUTE ON FUNCTION shop.catalog_channel_detach_keys(text, text) FROM PUBLIC;

CREATE FUNCTION shop.catalog_channel_detail(t text, rid text, fields text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    channel public.sales_channel;
    doc jsonb;
    locations jsonb;
BEGIN
    SELECT c.* INTO channel FROM public.sales_channel c
    WHERE c.id = shop.pid(t, rid) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF fields = 'id,deleted_at' THEN
        RETURN jsonb_build_object('sales_channel', jsonb_build_object('id', rid, 'deleted_at', NULL));
    END IF;

    SELECT coalesce(jsonb_agg(shop.catalog_location_document(l) ORDER BY l.id), '[]'::jsonb)
    INTO locations
    FROM public.sales_channel_stock_location link
    JOIN public.stock_location l ON l.id = link.stock_location_id AND shop.catalog_location_owned(l, t)
    WHERE link.sales_channel_id = channel.id AND link.deleted_at IS NULL;

    doc := shop.catalog_channel_doc(channel);
    RETURN jsonb_build_object('channel', doc, 'sales_channel', doc ||
        jsonb_build_object('stock_locations', locations));
END;
$$;

CREATE FUNCTION shop.api_channels_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF body NOT IN ('{}', '{"fields":"id,deleted_at"}', '{"fields":"*stock_locations"}') THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.catalog_channel_detail(t, rid, body->>'fields');
END;
$$;

CREATE FUNCTION shop.api_channels_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    channel_name text := body->>'name';
    term text := body->>'q';
    disabled text := body->>'is_disabled';
    key_id text := body->>'publishable_key_id';
    location_id text := body->>'location_id';
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF EXISTS (SELECT FROM jsonb_each(body) AS member(key, value)
        WHERE key NOT IN ('name', 'q', 'is_disabled', 'publishable_key_id', 'location_id', 'limit', 'offset')
           OR jsonb_typeof(value) <> 'string' OR value #>> '{}' = '')
       OR (disabled IS NOT NULL AND disabled NOT IN ('true', 'false'))
       OR key_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
       OR location_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
       OR body->>'limit' !~ '^[0-9]{1,7}$' OR body->>'offset' !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;

    page_limit := coalesce((body->>'limit')::integer, 20);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit > 1000 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;

    WITH matches AS (
        SELECT c AS channel, c.created_at, c.id FROM public.sales_channel c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
          AND (channel_name IS NULL OR c.name = channel_name)
          AND (term IS NULL OR strpos(lower(c.name), lower(term)) > 0
              OR strpos(lower(coalesce(c.description, '')), lower(term)) > 0)
          AND (disabled IS NULL OR c.is_disabled = (disabled = 'true'))
          AND (key_id IS NULL OR shop.catalog_channel_matches_key(t, c.id, key_id))
          AND (location_id IS NULL OR EXISTS (
              SELECT FROM public.sales_channel_stock_location link
              JOIN public.stock_location l ON l.id = link.stock_location_id AND shop.catalog_location_owned(l, t)
              WHERE link.sales_channel_id = c.id AND link.deleted_at IS NULL
                AND coalesce(l.metadata->>'external_id', l.id) = location_id))
    ), page AS (
        SELECT * FROM matches ORDER BY created_at, id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('sales_channels', coalesce(jsonb_agg(
        shop.catalog_channel_doc(page.channel) ORDER BY page.created_at, page.id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matches), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM page;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.catalog_channel_validate(body jsonb, creating boolean) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM jsonb_object_keys(body) AS fields(key)
        WHERE key NOT IN ('name', 'kind', 'currency', 'description', 'is_disabled')
          AND NOT (creating AND key = 'id'))
       OR (creating AND (NOT body ? 'name' OR (body ? 'id') <> (body ? 'kind')
            OR (body ? 'id') <> (body ? 'currency')))
       OR (body ? 'id' AND (jsonb_typeof(body->'id') <> 'string'
            OR (body->>'id') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'))
       OR (body ? 'name' AND (jsonb_typeof(body->'name') <> 'string'
            OR octet_length(body->>'name') > 256 OR body->>'name' !~ '[^[:space:]]'))
       OR (body ? 'kind' AND coalesce(body->>'kind', '') NOT IN ('online', 'retail', 'wholesale', 'marketplace'))
       OR (body ? 'currency' AND coalesce(body->>'currency', '') COLLATE "C" !~ '^[a-z]{3}$')
       OR (body ? 'description' AND (jsonb_typeof(body->'description') NOT IN ('string', 'null')
            OR octet_length(body->>'description') > 4096))
       OR (body ? 'is_disabled' AND jsonb_typeof(body->'is_disabled') <> 'boolean') THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

CREATE FUNCTION shop.api_channels_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    external_id text;
    currency text;
BEGIN
    PERFORM shop.catalog_channel_validate(body, true);
    external_id := coalesce(body->>'id', shop.uid('sc_'));
    SELECT c.currency_code INTO currency FROM public.store s
    JOIN public.store_currency c ON c.store_id = s.id AND c.is_default AND c.deleted_at IS NULL
    WHERE s.metadata->>'tenant' = t AND s.deleted_at IS NULL ORDER BY s.created_at, s.id, c.id LIMIT 1;

    INSERT INTO public.sales_channel AS c (id, name, description, is_disabled, metadata)
    VALUES (shop.pid(t, external_id), body->>'name', body->>'description',
        coalesce((body->>'is_disabled')::boolean, false),
        jsonb_build_object('tenant', t, 'external_id', external_id,
            'kind', coalesce(body->>'kind', 'online'), 'currency', coalesce(body->>'currency', currency, 'usd')))
    ON CONFLICT (id) DO UPDATE SET name = excluded.name, description = excluded.description,
        is_disabled = excluded.is_disabled, metadata = excluded.metadata, updated_at = now(), deleted_at = NULL
    WHERE c.deleted_at IS NOT NULL AND c.metadata->>'tenant' = t;

    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN shop.catalog_channel_detail(t, external_id);
END;
$$;

CREATE FUNCTION shop.api_post_sales_channels_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.catalog_channel_validate(body, false);
    IF rid COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN PERFORM shop.reject(400); END IF;

    UPDATE public.sales_channel c
    SET name = coalesce(body->>'name', c.name),
        description = CASE WHEN body ? 'description' THEN body->>'description' ELSE c.description END,
        is_disabled = coalesce((body->>'is_disabled')::boolean, c.is_disabled),
        metadata = c.metadata || (body - ARRAY['name', 'description', 'is_disabled']),
        updated_at = now()
    WHERE c.id = shop.pid(t, rid) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN shop.catalog_channel_detail(t, rid);
END;
$$;

CREATE FUNCTION shop.api_delete_sales_channels_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    channel_id text := shop.pid(t, rid);
BEGIN
    IF rid COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN PERFORM shop.reject(400); END IF;

    UPDATE public.sales_channel c SET deleted_at = now(), updated_at = now()
    WHERE c.id = channel_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    UPDATE public.product_sales_channel link SET deleted_at = now(), updated_at = now()
    WHERE link.sales_channel_id = channel_id AND link.deleted_at IS NULL;
    UPDATE public.sales_channel_stock_location link SET deleted_at = now(), updated_at = now()
    WHERE link.sales_channel_id = channel_id AND link.deleted_at IS NULL;
    UPDATE public.store s SET default_sales_channel_id = NULL, updated_at = now()
    WHERE s.default_sales_channel_id = channel_id AND s.metadata->>'tenant' = t AND s.deleted_at IS NULL;
    PERFORM shop.catalog_channel_detach_keys(t, channel_id);

    RETURN jsonb_build_object('id', rid, 'object', 'sales-channel', 'deleted', true);
END;
$$;

CREATE FUNCTION shop.api_get_sales_channels_one_products(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    channel public.sales_channel;
    products jsonb;
BEGIN
    SELECT c.* INTO channel FROM public.sales_channel c
    WHERE c.id = shop.pid(t, rid) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT coalesce(jsonb_agg(p.metadata->>'external_id' ORDER BY p.metadata->>'external_id'), '[]'::jsonb)
    INTO products
    FROM public.product_sales_channel link
    JOIN public.product p ON p.id = link.product_id AND p.deleted_at IS NULL AND p.metadata->>'tenant' = t
    WHERE link.sales_channel_id = channel.id AND link.deleted_at IS NULL;

    RETURN jsonb_build_object('channellinks', jsonb_build_object('channel', rid, 'products', products),
        'sales_channel', shop.catalog_channel_doc(channel));
END;
$$;

CREATE FUNCTION shop.catalog_channel_product_ids(ids jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(ids) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(ids) > 256 OR EXISTS (
        SELECT FROM jsonb_array_elements(ids) AS item(value)
        WHERE jsonb_typeof(value) <> 'string' OR (value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
    ) OR (SELECT count(DISTINCT value) FROM jsonb_array_elements(ids) AS item(value)) <> jsonb_array_length(ids) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN ARRAY(SELECT jsonb_array_elements_text(ids));
END;
$$;

CREATE FUNCTION shop.api_post_sales_channels_one_products(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    replacement boolean := body ? 'products';
    adding text[] := ARRAY[]::text[];
    taking text[] := ARRAY[]::text[];
    channel_id text := shop.pid(t, rid);
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN PERFORM shop.reject(400); END IF;
    IF EXISTS (SELECT FROM jsonb_object_keys(body) AS member(key) WHERE key NOT IN ('products', 'add', 'remove'))
       OR (replacement AND body ?| ARRAY['add', 'remove']) THEN
        PERFORM shop.reject(400);
    END IF;

    IF replacement THEN
        adding := shop.catalog_channel_product_ids(body->'products');
    ELSE
        IF body ? 'add' THEN adding := shop.catalog_channel_product_ids(body->'add'); END IF;
        IF body ? 'remove' THEN taking := shop.catalog_channel_product_ids(body->'remove'); END IF;
    END IF;

    PERFORM FROM public.sales_channel c
    WHERE c.id = channel_id AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF EXISTS (SELECT FROM unnest(adding) external(id) WHERE NOT EXISTS (
        SELECT FROM public.product p WHERE p.id = shop.pid(t, external.id)
          AND p.metadata->>'external_id' = external.id AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    )) THEN
        PERFORM shop.reject(404);
    END IF;

    UPDATE public.product_sales_channel link
    SET deleted_at = now(), updated_at = now()
    WHERE link.sales_channel_id = channel_id AND link.deleted_at IS NULL
      AND EXISTS (SELECT FROM public.product p WHERE p.id = link.product_id
          AND p.metadata->>'tenant' = t AND ((replacement AND NOT (p.metadata->>'external_id' = ANY(adding)))
              OR p.metadata->>'external_id' = ANY(taking)));

    INSERT INTO public.product_sales_channel AS link (id, product_id, sales_channel_id)
    SELECT shop.uid('psc_'), shop.pid(t, external.id), channel_id
    FROM unnest(adding) external(id) WHERE NOT (external.id = ANY(taking))
    ON CONFLICT (product_id, sales_channel_id) DO UPDATE SET deleted_at = NULL, updated_at = now()
    WHERE link.deleted_at IS NOT NULL;

    RETURN shop.api_get_sales_channels_one_products(t, who, rid, sub_id, third_id, '{}'::jsonb);
END;
$$;
