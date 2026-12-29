CREATE FUNCTION shop.address_document(a public.customer_address) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', a.id, 'customer_id', a.customer_id, 'address_name', a.address_name,
        'first_name', a.first_name, 'last_name', a.last_name, 'company', a.company,
        'metadata', coalesce(a.metadata, '{}'::jsonb), 'phone', coalesce(a.phone, ''),
        'is_default_billing', a.is_default_billing, 'is_default_shipping', a.is_default_shipping,
        'name', btrim(concat_ws(' ', a.first_name, a.last_name)),
        'line1', a.address_1, 'line2', coalesce(a.address_2, ''), 'city', a.city,
        'country', a.country_code, 'postal', a.postal_code, 'state', coalesce(a.province, ''),
        'address_1', a.address_1, 'address_2', coalesce(a.address_2, ''),
        'country_code', a.country_code, 'postal_code', a.postal_code, 'province', coalesce(a.province, ''),
        'created_at', a.created_at, 'updated_at', a.updated_at
    );
$$;

CREATE FUNCTION shop.address_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    body := coalesce(body, '{}'::jsonb);
    IF jsonb_typeof(body) <> 'object'
       OR body - ARRAY['limit','offset','q','city','country_code','postal_code'] <> '{}'::jsonb
       OR (body ? 'limit' AND (body->>'limit' ~ '^[0-9]{1,7}$') IS NOT TRUE)
       OR (body ? 'offset' AND (body->>'offset' ~ '^[0-9]{1,7}$') IS NOT TRUE)
       OR (body ? 'q' AND (jsonb_typeof(body->'q') = 'string' AND body->>'q' <> '') IS NOT TRUE)
    THEN PERFORM shop.reject(400); END IF;

    IF EXISTS (
        SELECT FROM jsonb_each(body - ARRAY['limit','offset','q']) f
        CROSS JOIN LATERAL jsonb_array_elements(
            CASE WHEN jsonb_typeof(f.value) = 'array' THEN f.value ELSE jsonb_build_array(f.value) END
        ) item
        WHERE jsonb_typeof(item) <> 'string' OR item = '""'::jsonb
    ) THEN PERFORM shop.reject(400); END IF;

    page_limit := coalesce((body->>'limit')::integer, 50);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit > 1000 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;

    WITH matches AS (
        SELECT a AS entry, a.created_at, a.id
        FROM public.customer_address a
        JOIN public.customer c ON c.id = a.customer_id
        WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
          AND c.has_account AND c.deleted_at IS NULL AND a.deleted_at IS NULL
          AND (NOT body ? 'q' OR strpos(lower(concat_ws(' ', a.first_name, a.last_name,
               a.address_1, a.address_2, a.city, a.postal_code, a.phone)), lower(body->>'q')) > 0)
          AND (NOT body ? 'city' OR body->'city' ? a.city)
          AND (NOT body ? 'country_code' OR body->'country_code' ? a.country_code)
          AND (NOT body ? 'postal_code' OR body->'postal_code' ? a.postal_code)
    ), page AS (
        SELECT * FROM matches ORDER BY created_at, id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object(
        'addresses', coalesce(jsonb_agg(shop.address_document(entry) ORDER BY created_at, id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matches), 'offset', page_offset, 'limit', page_limit
    ) INTO result FROM page;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.address_get(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT jsonb_build_object('address', shop.address_document(a)) INTO result
    FROM public.customer_address a
    JOIN public.customer c ON c.id = a.customer_id
    WHERE a.id = rid AND a.deleted_at IS NULL AND c.deleted_at IS NULL AND c.has_account
      AND c.metadata->>'tenant' = t AND c.metadata->>'subject' = who;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.address_owner(t text, who text) RETURNS text
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    owner_id text;
BEGIN
    SELECT c.id INTO STRICT owner_id FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
      AND c.has_account AND c.deleted_at IS NULL
    FOR UPDATE;
    RETURN owner_id;
EXCEPTION WHEN no_data_found THEN
    PERFORM shop.reject(404);
END;
$$;

CREATE FUNCTION shop.address_save(t text, who text, target text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    legacy boolean := body ? 'name';
    owner_id text;
    saved public.customer_address;
    field_key text;
    field_value jsonb;
    field_text text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
    THEN PERFORM shop.reject(400); END IF;

    IF legacy THEN
        IF NOT body ?& ARRAY['name','line1','line2','city','state','postal','country','phone']
           OR body - ARRAY['name','line1','line2','city','state','postal','country','phone'] <> '{}'::jsonb
           OR EXISTS (SELECT FROM jsonb_each(body) WHERE jsonb_typeof(value) <> 'string')
        THEN PERFORM shop.reject(400); END IF;
        body := jsonb_build_object('first_name', body->>'name', 'last_name', '',
            'address_1', body->>'line1', 'address_2', body->>'line2', 'city', body->>'city',
            'province', body->>'state', 'postal_code', body->>'postal',
            'country_code', body->>'country', 'phone', body->>'phone');
    END IF;

    IF body - ARRAY['address_name','company','first_name','last_name','address_1','address_2','city',
                    'province','postal_code','country_code','phone','metadata',
                    'is_default_billing','is_default_shipping'] <> '{}'::jsonb
    THEN PERFORM shop.reject(400); END IF;

    FOR field_key, field_value IN SELECT key, value FROM jsonb_each(body) LOOP
        IF field_key = 'metadata' THEN
            IF jsonb_typeof(field_value) <> 'object' THEN PERFORM shop.reject(400); END IF;
        ELSIF field_key IN ('is_default_billing', 'is_default_shipping') THEN
            IF jsonb_typeof(field_value) <> 'boolean' THEN PERFORM shop.reject(400); END IF;
        ELSE
            field_text := field_value #>> '{}';
            IF jsonb_typeof(field_value) <> 'string'
               OR octet_length(field_text) > (CASE
                    WHEN field_key IN ('first_name','last_name','address_1','address_2') THEN 256
                    WHEN field_key IN ('postal_code','phone') THEN 32
                    ELSE 128 END)
               OR (field_text <> '' AND field_text !~ '[^[:space:]]')
               OR (field_key IN ('address_1','city','postal_code') AND field_text = '')
               OR (field_key = 'country_code' AND field_text COLLATE "C" !~ '^[a-z]{2}$')
            THEN PERFORM shop.reject(400); END IF;
        END IF;
    END LOOP;

    owner_id := shop.address_owner(t, who);
    IF target IS NOT NULL THEN
        SELECT a.* INTO saved FROM public.customer_address a
        WHERE a.id = target AND a.customer_id = owner_id AND a.deleted_at IS NULL
        FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    ELSE
        saved.id := shop.uid(CASE WHEN legacy THEN 'address_' ELSE 'addr_' END);
        saved.customer_id := owner_id;
    END IF;

    saved := jsonb_populate_record(saved, body - 'metadata');
    IF octet_length(btrim(concat_ws(' ', saved.first_name, saved.last_name))) NOT BETWEEN 1 AND 256
       OR concat_ws(' ', saved.first_name, saved.last_name) !~ '[^[:space:]]'
    THEN PERFORM shop.reject(400); END IF;
    saved.metadata := coalesce(saved.metadata, '{}'::jsonb) || coalesce(body->'metadata', '{}'::jsonb);

    -- The customer lock serializes default reassignment and the subsequent save.
    IF saved.is_default_shipping THEN
        UPDATE public.customer_address SET is_default_shipping = false, updated_at = CURRENT_TIMESTAMP
        WHERE customer_id = owner_id AND id <> saved.id AND is_default_shipping;
    END IF;
    IF saved.is_default_billing THEN
        UPDATE public.customer_address SET is_default_billing = false, updated_at = CURRENT_TIMESTAMP
        WHERE customer_id = owner_id AND id <> saved.id AND is_default_billing;
    END IF;

    IF target IS NULL THEN
        INSERT INTO public.customer_address (
            id, customer_id, address_name, company, first_name, last_name, address_1, address_2, city,
            province, postal_code, country_code, phone, metadata, is_default_billing, is_default_shipping
        ) VALUES (
            saved.id, saved.customer_id, saved.address_name, saved.company, saved.first_name, saved.last_name,
            saved.address_1, saved.address_2, saved.city, saved.province, saved.postal_code, saved.country_code,
            saved.phone, saved.metadata, coalesce(saved.is_default_billing, false), coalesce(saved.is_default_shipping, false)
        ) RETURNING * INTO saved;
    ELSE
        UPDATE public.customer_address
        SET address_name = saved.address_name, company = saved.company, first_name = saved.first_name,
            last_name = saved.last_name, address_1 = saved.address_1, address_2 = saved.address_2, city = saved.city,
            province = saved.province, postal_code = saved.postal_code, country_code = saved.country_code,
            phone = saved.phone, metadata = saved.metadata, is_default_billing = saved.is_default_billing,
            is_default_shipping = saved.is_default_shipping, updated_at = CURRENT_TIMESTAMP
        WHERE id = target AND customer_id = owner_id AND deleted_at IS NULL
        RETURNING * INTO saved;
    END IF;

    IF legacy THEN RETURN jsonb_build_object('address', shop.address_document(saved)); END IF;
    RETURN shop.customer_get(t, who, '', '{}'::jsonb);
END;
$$;

CREATE FUNCTION shop.address_create(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.address_save(t, who, NULL, body);
END;
$$;

CREATE FUNCTION shop.address_update(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF coalesce(rid, '') = '' THEN PERFORM shop.reject(404); END IF;
    RETURN shop.address_save(t, who, rid, body);
END;
$$;

CREATE FUNCTION shop.address_delete(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    owner_id text := shop.address_owner(t, who);
BEGIN
    UPDATE public.customer_address
    SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP,
        is_default_billing = false, is_default_shipping = false
    WHERE id = rid AND customer_id = owner_id AND deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object(
        'id', rid, 'object', 'address', 'deleted', true,
        'parent', shop.customer_get(t, who, '', '{}'::jsonb)->'customer',
        'address', jsonb_build_object('id', rid, 'deleted', true)
    );
END;
$$;
