-- Native Medusa rows without an ID namespace belong to the demo store.
CREATE FUNCTION shop.shipping_registry_tenant(row_id text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN strpos(row_id, ':') = 0 THEN 'demo' ELSE split_part(row_id, ':', 1) END;
$$;

CREATE FUNCTION shop.shipping_registry_id(t text, row_id text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT substr(row_id, length(shop.pid(t, '')) + 1);
$$;

-- Medusa's live name index is global. Created profiles use a tenant-scoped
-- storage name so separate stores can use the same label.
CREATE FUNCTION shop.shipping_profile_name_prefix(t text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT chr(31) || length(t)::text || ':' || t || ':';
$$;

CREATE FUNCTION shop.shipping_profile_label(t text, storage_name text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN starts_with(storage_name, shop.shipping_profile_name_prefix(t))
        THEN substr(storage_name, length(shop.shipping_profile_name_prefix(t)) + 1)
        ELSE storage_name END;
$$;

CREATE FUNCTION shop.shipping_profile_document(t text, profile public.shipping_profile) RETURNS jsonb
LANGUAGE sql STABLE STRICT SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', shop.shipping_registry_id(t, profile.id),
        'name', shop.shipping_profile_label(t, profile.name),
        'type', profile.type, 'metadata', profile.metadata,
        'created_at', profile.created_at, 'updated_at', profile.updated_at,
        'deleted_at', profile.deleted_at);
$$;

CREATE FUNCTION shop.shipping_type_document(t text, option_type public.shipping_option_type) RETURNS jsonb
LANGUAGE sql STABLE STRICT SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', shop.shipping_registry_id(t, option_type.id),
        'label', option_type.label, 'code', option_type.code, 'description', option_type.description,
        'created_at', option_type.created_at, 'updated_at', option_type.updated_at,
        'deleted_at', option_type.deleted_at);
$$;

CREATE FUNCTION shop.api_profiles_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    term text := lower(body->>'q');
    wanted_name text := body->>'name';
    wanted_type text := body->>'type';
    wanted_id text := body->>'id';
    requested_limit text := body->>'limit';
    requested_offset text := body->>'offset';
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['q','name','type','id','limit','offset'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM jsonb_each(body) entry WHERE jsonb_typeof(entry.value) <> 'string')
        OR (requested_limit IS NOT NULL AND requested_limit !~ '^[0-9]{1,7}$')
        OR (requested_offset IS NOT NULL AND requested_offset !~ '^[0-9]{1,7}$')
        OR EXISTS (
            SELECT FROM unnest(ARRAY[body->>'q', wanted_name, wanted_type, wanted_id]) input(value)
            WHERE octet_length(input.value) NOT BETWEEN 1 AND 256
        ) THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce(requested_limit::integer, 20);
    page_offset := coalesce(requested_offset::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 100 OR page_offset NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    WITH matched AS (
        SELECT p.* FROM public.shipping_profile p
        WHERE shop.shipping_registry_tenant(p.id) = t AND p.deleted_at IS NULL
          AND (wanted_id IS NULL OR p.id = shop.pid(t, wanted_id))
          AND (wanted_name IS NULL OR shop.shipping_profile_label(t, p.name) = wanted_name)
          AND (wanted_type IS NULL OR p.type = wanted_type)
          AND (term IS NULL OR strpos(lower(shop.shipping_profile_label(t, p.name)), term) > 0
            OR strpos(lower(coalesce(p.type, '')), term) > 0)
    ), page AS (
        SELECT p.* FROM matched p ORDER BY p.created_at, p.id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object(
        'shipping_profiles', coalesce(jsonb_agg(shop.shipping_profile_document(t, p)
            ORDER BY p.created_at, p.id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matched), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM page p;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_profiles_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT shop.shipping_profile_document(t, p) INTO result
    FROM public.shipping_profile p
    WHERE p.id = shop.pid(t, rid) AND strpos(rid, ':') = 0 AND p.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('shipping_profile', result);
END $$;

CREATE FUNCTION shop.shipping_profile_write(t text, rid text, body jsonb, creating boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    profile public.shipping_profile;
    storage_name text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['name','type','metadata'] <> '{}'::jsonb
        OR body = '{}'::jsonb
        OR (creating AND NOT body ?& ARRAY['name','type'])
        OR (body ? 'name' AND (jsonb_typeof(body->'name') <> 'string'
            OR body->>'name' !~ '[^[:space:]]' OR octet_length(body->>'name') > 256))
        OR (body ? 'type' AND (jsonb_typeof(body->'type') <> 'string'
            OR body->>'type' !~ '[^[:space:]]' OR octet_length(body->>'type') > 64))
        OR (body ? 'metadata' AND jsonb_typeof(body->'metadata') NOT IN ('object','null')) THEN
        PERFORM shop.reject(400);
    END IF;

    IF body ? 'name' THEN
        storage_name := shop.shipping_profile_name_prefix(t) || (body->>'name');
    END IF;
    IF creating THEN
        INSERT INTO public.shipping_profile (id, name, type, metadata)
        VALUES (shop.pid(t, shop.uid('sp_')), storage_name, body->>'type', nullif(body->'metadata', 'null'::jsonb))
        RETURNING * INTO profile;
    ELSE
        UPDATE public.shipping_profile p SET
            name = coalesce(storage_name, p.name),
            type = coalesce(body->>'type', p.type),
            metadata = CASE WHEN body ? 'metadata' THEN nullif(body->'metadata', 'null'::jsonb) ELSE p.metadata END,
            updated_at = current_timestamp
        WHERE p.id = shop.pid(t, rid) AND strpos(rid, ':') = 0 AND p.deleted_at IS NULL
        RETURNING p.* INTO profile;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;

    IF body ? 'name' AND EXISTS (
        SELECT FROM public.shipping_profile p
        WHERE p.name = body->>'name' AND p.id <> profile.id AND p.deleted_at IS NULL
          AND shop.shipping_registry_tenant(p.id) = t
          AND NOT starts_with(p.name, shop.shipping_profile_name_prefix(t))
    ) THEN
        PERFORM shop.reject(409);
    END IF;
    RETURN jsonb_build_object('shipping_profile', shop.shipping_profile_document(t, profile));
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(409);
END $$;

CREATE FUNCTION shop.api_profiles_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.shipping_profile_write(t, rid, body, true);
$$;

CREATE FUNCTION shop.api_post_shipping_profiles_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.shipping_profile_write(t, rid, body, false);
$$;

CREATE FUNCTION shop.api_delete_shipping_profiles_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.shipping_profile p SET deleted_at = current_timestamp, updated_at = current_timestamp
    WHERE p.id = shop.pid(t, rid) AND strpos(rid, ':') = 0 AND p.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('id', rid, 'object', 'shipping_profile', 'deleted', true);
END $$;

CREATE FUNCTION shop.api_get_shipping_option_types(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    term text := lower(body->>'q');
    wanted_code text := body->>'code';
    wanted_id text := body->>'id';
    requested_limit text := body->>'limit';
    requested_offset text := body->>'offset';
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['q','code','id','limit','offset'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM jsonb_each(body) entry WHERE jsonb_typeof(entry.value) <> 'string')
        OR (requested_limit IS NOT NULL AND requested_limit !~ '^[0-9]{1,7}$')
        OR (requested_offset IS NOT NULL AND requested_offset !~ '^[0-9]{1,7}$')
        OR EXISTS (
            SELECT FROM unnest(ARRAY[body->>'q', wanted_code, wanted_id]) input(value)
            WHERE octet_length(input.value) NOT BETWEEN 1 AND 256
        ) THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce(requested_limit::integer, 20);
    page_offset := coalesce(requested_offset::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 100 OR page_offset NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    WITH owned AS (
        SELECT s.* FROM public.shipping_option_type s
        WHERE shop.shipping_registry_tenant(s.id) = t AND s.deleted_at IS NULL
          AND s.id <> shop.pid(t, ':shipping-legacy')
          AND (wanted_id IS NULL OR s.id = shop.pid(t, wanted_id))
          AND (wanted_code IS NULL OR s.code = wanted_code)
          AND (term IS NULL OR strpos(lower(s.label), term) > 0 OR strpos(lower(s.code), term) > 0
            OR strpos(lower(s.description), term) > 0)
    ), page AS (
        SELECT s.* FROM owned s ORDER BY s.created_at, s.id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object(
        'shipping_option_types', coalesce(jsonb_agg(shop.shipping_type_document(t, s)
            ORDER BY s.created_at, s.id), '[]'::jsonb),
        'count', (SELECT count(*) FROM owned), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM page s;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_get_shipping_option_types_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT shop.shipping_type_document(t, s) INTO result
    FROM public.shipping_option_type s
    WHERE s.id = shop.pid(t, rid) AND strpos(rid, ':') = 0 AND s.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('shipping_option_type', result);
END $$;

CREATE FUNCTION shop.shipping_type_write(t text, rid text, body jsonb, creating boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    option_type public.shipping_option_type;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['label','code','description'] <> '{}'::jsonb
        OR body = '{}'::jsonb
        OR (creating AND NOT body ?& ARRAY['label','code'])
        OR (body ? 'label' AND (jsonb_typeof(body->'label') <> 'string'
            OR body->>'label' !~ '[^[:space:]]' OR octet_length(body->>'label') > 256))
        OR (body ? 'code' AND (jsonb_typeof(body->'code') <> 'string'
            OR body->>'code' !~ '[^[:space:]]' OR octet_length(body->>'code') > 256))
        OR (body ? 'description' AND (jsonb_typeof(body->'description') <> 'string'
            OR octet_length(body->>'description') > 4096)) THEN
        PERFORM shop.reject(400);
    END IF;

    IF creating THEN
        INSERT INTO public.shipping_option_type (id, label, code, description)
        VALUES (shop.pid(t, shop.uid('sotype_')), body->>'label', body->>'code', body->>'description')
        RETURNING * INTO option_type;
    ELSE
        UPDATE public.shipping_option_type s SET
            label = coalesce(body->>'label', s.label),
            code = coalesce(body->>'code', s.code),
            description = coalesce(body->>'description', s.description),
            updated_at = current_timestamp
        WHERE s.id = shop.pid(t, rid) AND strpos(rid, ':') = 0 AND s.deleted_at IS NULL
        RETURNING s.* INTO option_type;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;
    RETURN jsonb_build_object('shipping_option_type', shop.shipping_type_document(t, option_type));
END $$;

CREATE FUNCTION shop.api_post_shipping_option_types(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.shipping_type_write(t, rid, body, true);
$$;

CREATE FUNCTION shop.api_post_shipping_option_types_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.shipping_type_write(t, rid, body, false);
$$;

CREATE FUNCTION shop.api_delete_shipping_option_types_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.shipping_option_type s SET deleted_at = current_timestamp, updated_at = current_timestamp
    WHERE s.id = shop.pid(t, rid) AND strpos(rid, ':') = 0 AND s.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('id', rid, 'object', 'shipping_option_type', 'deleted', true);
END $$;

GRANT SELECT ON public.shipping_profile, public.shipping_option_type TO shop;
GRANT INSERT (id, name, type, metadata), UPDATE (name, type, metadata, deleted_at, updated_at)
    ON public.shipping_profile TO shop;
GRANT INSERT (id, label, code, description), UPDATE (label, code, description, deleted_at, updated_at)
    ON public.shipping_option_type TO shop;
