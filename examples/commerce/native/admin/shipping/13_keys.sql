-- Medusa API keys have no metadata field. Use the same tenant-qualified ID
-- as sales-channel filters and reserve pk_ handles for this registry.
CREATE FUNCTION shop.keyadmin_prefix(t text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT shop.pid(t, '');
$$;

CREATE FUNCTION shop.keyadmin_id(t text, rid text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF rid IS NULL OR rid COLLATE "C" !~ '^pk_[0-9a-f]{32}$' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.keyadmin_prefix(t) || rid;
END $$;

CREATE FUNCTION shop.keyadmin_title(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE title text := body->>'title';
BEGIN
    IF jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
       OR octet_length(title) NOT BETWEEN 1 AND 256
       OR title !~ '[^[:space:]]' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN title;
END $$;

CREATE FUNCTION shop.keyadmin_document(t text, k public.api_key) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', right(k.id, 35), 'type', k.type, 'title', k.title,
        'created_by', k.created_by, 'created_at', k.created_at, 'updated_at', k.updated_at,
        'revoked_at', k.revoked_at, 'revoked_by', k.revoked_by,
        'sales_channels', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', channels.external_id, 'name', channels.name)
                ORDER BY channels.external_id COLLATE "C")
            FROM (
                SELECT coalesce(c.metadata->>'external_id', c.id) AS external_id,
                    c.name
                FROM public.publishable_api_key_sales_channel binding
                JOIN public.sales_channel c ON c.id = binding.sales_channel_id
                WHERE binding.publishable_key_id = k.id AND binding.deleted_at IS NULL
                    AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
            ) channels
        ), '[]'::jsonb));
$$;

CREATE FUNCTION shop.keyadmin_lock(t text, rid text) RETURNS public.api_key
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE k public.api_key;
BEGIN
    SELECT * INTO k FROM public.api_key
    WHERE id = shop.keyadmin_id(t, rid) AND type = 'publishable' AND deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN k;
END $$;

-- Only these scoped entry points can access the protected Medusa relations as owner.
CREATE FUNCTION shop.api_keyadmin_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE tenant_prefix text := shop.keyadmin_prefix(t);
DECLARE result jsonb;
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(404); END IF;
    SELECT jsonb_build_object('api_keys', coalesce(jsonb_agg(shop.keyadmin_document(t, k)
        ORDER BY k.created_at DESC, k.id DESC), '[]'::jsonb), 'count', count(*)) INTO result
    FROM public.api_key k
    WHERE starts_with(k.id, tenant_prefix) AND char_length(k.id) = char_length(tenant_prefix) + 35
        AND right(k.id, 35) COLLATE "C" ~ '^pk_[0-9a-f]{32}$'
        AND k.type = 'publishable' AND k.deleted_at IS NULL;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_keyadmin_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE tenant_prefix text := shop.keyadmin_prefix(t);
DECLARE title_text text := shop.keyadmin_title(body);
DECLARE k public.api_key;
DECLARE publishable_token text := shop.uid('pk_');
BEGIN
    IF body - ARRAY['title','type'] <> '{}'::jsonb
       OR body->'type' IS DISTINCT FROM '"publishable"'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.api_key', t)::text, 0));
    IF (SELECT count(*) FROM public.api_key
        WHERE starts_with(id, tenant_prefix) AND char_length(id) = char_length(tenant_prefix) + 35
            AND right(id, 35) COLLATE "C" ~ '^pk_[0-9a-f]{32}$'
            AND type = 'publishable' AND deleted_at IS NULL) >= 32 THEN
        PERFORM shop.reject(400);
    END IF;
    INSERT INTO public.api_key (id, token, salt, redacted, title, type, created_by)
    VALUES (tenant_prefix || shop.uid('pk_'), publishable_token, '', left(publishable_token, 9) || '…',
        title_text, 'publishable', who)
    RETURNING * INTO k;
    RETURN jsonb_build_object('api_key', shop.keyadmin_document(t, k));
END $$;

CREATE FUNCTION shop.api_keyadmin_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE key_id text := shop.keyadmin_id(t, rid);
DECLARE k public.api_key;
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(404); END IF;
    SELECT * INTO k FROM public.api_key WHERE id = key_id AND type = 'publishable' AND deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('api_key', shop.keyadmin_document(t, k));
END $$;

CREATE FUNCTION shop.api_keyadmin_update(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE title_text text := shop.keyadmin_title(body);
DECLARE k public.api_key;
BEGIN
    IF body - 'title' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    k := shop.keyadmin_lock(t, rid);
    UPDATE public.api_key SET title = title_text, updated_at = CURRENT_TIMESTAMP
    WHERE id = k.id RETURNING * INTO k;
    RETURN jsonb_build_object('api_key', shop.keyadmin_document(t, k));
END $$;

CREATE FUNCTION shop.api_keyadmin_revoke(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE grace integer := 0;
DECLARE k public.api_key;
BEGIN
    IF body <> '{}'::jsonb THEN
        IF body - 'revoke_in' <> '{}'::jsonb
           OR jsonb_typeof(body->'revoke_in') IS DISTINCT FROM 'number'
           OR (body->>'revoke_in') COLLATE "C" !~ '^[0-9]{1,7}$' THEN
            PERFORM shop.reject(400);
        END IF;
        grace := (body->>'revoke_in')::integer;
        IF grace > 2592000 THEN PERFORM shop.reject(400); END IF;
    END IF;
    k := shop.keyadmin_lock(t, rid);
    IF k.revoked_at IS NOT NULL THEN PERFORM shop.reject(409); END IF;
    UPDATE public.api_key SET revoked_at = CURRENT_TIMESTAMP + grace * interval '1 second',
        revoked_by = who, updated_at = CURRENT_TIMESTAMP
    WHERE id = k.id RETURNING * INTO k;
    RETURN jsonb_build_object('api_key', shop.keyadmin_document(t, k));
END $$;

CREATE FUNCTION shop.api_keyadmin_channels(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE additions jsonb := body->'add';
DECLARE removals jsonb := coalesce(body->'remove', '[]'::jsonb);
DECLARE ids text[];
DECLARE channel_count integer;
DECLARE k public.api_key;
DECLARE card jsonb;
BEGIN
    IF body - ARRAY['add','remove'] <> '{}'::jsonb
       OR jsonb_typeof(additions) IS DISTINCT FROM 'array'
       OR jsonb_typeof(removals) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(additions) > 32 OR jsonb_array_length(removals) > 32
       OR jsonb_array_length(additions || removals) = 0
       OR EXISTS (
           SELECT 1 FROM jsonb_array_elements(additions || removals) AS input(value)
           WHERE jsonb_typeof(value) <> 'string' OR (value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
       ) THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT array_agg(DISTINCT shop.pid(t, external_id)) INTO ids
    FROM jsonb_array_elements_text(additions || removals) AS input(external_id);
    IF cardinality(ids) <> jsonb_array_length(additions || removals) THEN PERFORM shop.reject(400); END IF;

    k := shop.keyadmin_lock(t, rid);
    PERFORM 1 FROM public.sales_channel c
    WHERE c.id = ANY(ids) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    ORDER BY c.id FOR UPDATE;
    GET DIAGNOSTICS channel_count = ROW_COUNT;
    IF channel_count <> cardinality(ids) THEN PERFORM shop.reject(404); END IF;

    UPDATE public.publishable_api_key_sales_channel
    SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE publishable_key_id = k.id AND deleted_at IS NULL AND sales_channel_id IN (
        SELECT shop.pid(t, external_id) FROM jsonb_array_elements_text(removals) AS input(external_id)
    );
    INSERT INTO public.publishable_api_key_sales_channel (publishable_key_id, sales_channel_id, id)
    SELECT k.id, shop.pid(t, external_id), shop.uid('pksc_')
    FROM jsonb_array_elements_text(additions) AS input(external_id)
    ON CONFLICT (publishable_key_id, sales_channel_id) DO UPDATE
        SET deleted_at = NULL, updated_at = CURRENT_TIMESTAMP
        WHERE publishable_api_key_sales_channel.deleted_at IS NOT NULL;

    card := shop.keyadmin_document(t, k);
    IF jsonb_array_length(card->'sales_channels') > 32 THEN PERFORM shop.reject(400); END IF;
    RETURN jsonb_build_object('api_key', card);
END $$;

CREATE FUNCTION shop.api_keyadmin_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE k public.api_key;
BEGIN
    k := shop.keyadmin_lock(t, rid);
    UPDATE public.publishable_api_key_sales_channel
    SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE publishable_key_id = k.id AND deleted_at IS NULL;
    UPDATE public.api_key SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE id = k.id;
    RETURN jsonb_build_object('id', rid, 'object', 'api_key', 'deleted', true);
END $$;

REVOKE EXECUTE ON FUNCTION shop.api_keyadmin_list(text,text,text,text,text,jsonb),
    shop.api_keyadmin_create(text,text,text,text,text,jsonb),
    shop.api_keyadmin_get(text,text,text,text,text,jsonb),
    shop.api_keyadmin_update(text,text,text,text,text,jsonb),
    shop.api_keyadmin_revoke(text,text,text,text,text,jsonb),
    shop.api_keyadmin_channels(text,text,text,text,text,jsonb),
    shop.api_keyadmin_delete(text,text,text,text,text,jsonb) FROM PUBLIC;
