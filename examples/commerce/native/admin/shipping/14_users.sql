CREATE FUNCTION shop.staff_user_id(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(value COLLATE "C" ~ '^[a-z0-9_-]{1,64}$' AND value NOT IN ('-', '_'), false)
$$;

CREATE FUNCTION shop.staff_user_email(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(octet_length(value) <= 254 AND
        value ~ '^[^@[:space:]]+@[^@.[:space:]][^@[:space:]]*[.][^@[:space:]]*[^@.[:space:]]$', false)
$$;

CREATE FUNCTION shop.staff_user_name(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(octet_length(value) <= 128 AND (value = '' OR value ~ '[^[:space:]]'), false)
$$;

CREATE FUNCTION shop.staff_user_document(t text, u public."user") RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', CASE WHEN t = 'demo' THEN u.id ELSE substr(u.id, length(t) + 2) END,
        'email', u.email, 'first_name', u.first_name, 'last_name', u.last_name,
        'role', u.metadata->>'role', 'created_at', u.created_at, 'updated_at', u.updated_at)
$$;

CREATE FUNCTION shop.api_get_users(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    term text := body->>'q';
    wanted_email text := body->>'email';
    wanted_first_name text := body->>'first_name';
    wanted_last_name text := body->>'last_name';
    wanted_role text := body->>'role_id';
    width_text text := coalesce(body->>'limit', '50');
    start_text text := coalesce(body->>'offset', '0');
    width integer;
    start_at integer;
    filter_name text;
    filter_value jsonb;
    id_value jsonb;
    ids text[] := ARRAY[]::text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR
        width_text !~ '^[0-9]{1,7}$' OR start_text !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;
    width := width_text::integer;
    start_at := start_text::integer;
    IF width > 100 OR start_at > 10000 OR
        (body ? 'q' AND (octet_length(term) > 64 OR term !~ '[^[:space:]]')) OR
        (body ? 'email' AND NOT shop.staff_user_email(wanted_email)) OR
        (body ? 'first_name' AND (wanted_first_name = '' OR NOT shop.staff_user_name(wanted_first_name))) OR
        (body ? 'last_name' AND (wanted_last_name = '' OR NOT shop.staff_user_name(wanted_last_name))) OR
        (body ? 'role_id' AND wanted_role COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,31}$') THEN
        PERFORM shop.reject(400);
    END IF;

    FOR filter_name, filter_value IN SELECT key, value FROM jsonb_each(body) LOOP
        IF filter_name IN ('q', 'email', 'first_name', 'last_name', 'limit', 'offset', 'role_id') THEN
            IF jsonb_typeof(filter_value) <> 'string' THEN PERFORM shop.reject(400); END IF;
        ELSIF filter_name IN ('id', 'id[]') OR filter_name ~ '^id\[([0-9]|1[0-5])\]$' THEN
            IF jsonb_typeof(filter_value) <> 'array' THEN
                filter_value := jsonb_build_array(filter_value);
            END IF;
            IF jsonb_array_length(filter_value) = 0 OR
               cardinality(ids) + jsonb_array_length(filter_value) > 16 THEN
                PERFORM shop.reject(400);
            END IF;
            FOR id_value IN SELECT value FROM jsonb_array_elements(filter_value) LOOP
                IF jsonb_typeof(id_value) <> 'string' OR NOT shop.staff_user_id(id_value#>>'{}') THEN
                    PERFORM shop.reject(400);
                END IF;
                ids := array_append(ids, shop.pid(t, id_value#>>'{}'));
            END LOOP;
        ELSE
            PERFORM shop.reject(400);
        END IF;
    END LOOP;

    RETURN (
        WITH matches AS (
            SELECT u AS staff FROM public."user" u
            WHERE u.metadata->>'tenant' = t AND u.deleted_at IS NULL
                AND (cardinality(ids) = 0 OR u.id = ANY(ids))
                AND (wanted_email IS NULL OR u.email = wanted_email)
                AND (wanted_first_name IS NULL OR u.first_name = wanted_first_name)
                AND (wanted_last_name IS NULL OR u.last_name = wanted_last_name)
                AND (wanted_role IS NULL OR EXISTS (SELECT 1 FROM public.user_rbac_role seat
                    WHERE seat.user_id = u.id AND seat.deleted_at IS NULL
                        AND coalesce(nullif(split_part(seat.rbac_role_id, ':', 3), ''),
                            seat.rbac_role_id) = wanted_role))
                AND (term IS NULL OR strpos(lower(u.email), lower(term)) > 0
                    OR strpos(lower(u.first_name), lower(term)) > 0
                    OR strpos(lower(u.last_name), lower(term)) > 0)
        ), page AS (
            SELECT staff FROM matches ORDER BY (staff).id LIMIT width OFFSET start_at
        )
        SELECT jsonb_build_object(
            'users', coalesce(jsonb_agg(shop.staff_user_document(t, staff) ORDER BY (staff).id), '[]'::jsonb),
            'count', (SELECT count(*) FROM matches), 'offset', start_at, 'limit', width)
        FROM page
    );
END $$;

CREATE FUNCTION shop.api_get_users_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT shop.staff_user_document(t, u) INTO result FROM public."user" u
    WHERE u.id = shop.pid(t, rid) AND u.metadata->>'tenant' = t AND u.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('user', result);
END $$;

CREATE FUNCTION shop.api_post_users(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    staff public."user";
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR
        NOT (body ?& ARRAY['id', 'email', 'first_name', 'last_name', 'role']) OR
        body - ARRAY['id', 'email', 'first_name', 'last_name', 'role'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF NULLIF(t, '') IS NULL OR
        EXISTS (SELECT FROM jsonb_each(body) WHERE jsonb_typeof(value) <> 'string') OR
        NOT shop.staff_user_id(body->>'id') OR NOT shop.staff_user_email(body->>'email') OR
        NOT shop.staff_user_name(body->>'first_name') OR NOT shop.staff_user_name(body->>'last_name') OR
        (body->>'role') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,31}$' THEN
        PERFORM shop.reject(400);
    END IF;

    INSERT INTO public."user" (id, email, first_name, last_name, metadata)
    VALUES (shop.pid(t, body->>'id'), body->>'email',
        nullif(body->>'first_name', ''), nullif(body->>'last_name', ''),
        jsonb_build_object('tenant', t, 'role', body->>'role'))
    ON CONFLICT DO NOTHING RETURNING * INTO staff;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN jsonb_build_object('user', shop.staff_user_document(t, staff));
END $$;

CREATE FUNCTION shop.api_post_users_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    staff public."user";
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb OR
        body - ARRAY['first_name', 'last_name'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (
        SELECT FROM jsonb_each(body) WHERE value <> 'null'::jsonb
        AND (jsonb_typeof(value) <> 'string' OR NOT shop.staff_user_name(value#>>'{}'))
    ) THEN PERFORM shop.reject(400); END IF;

    UPDATE public."user" u SET
        first_name = CASE WHEN body ? 'first_name' THEN nullif(body->>'first_name', '') ELSE u.first_name END,
        last_name = CASE WHEN body ? 'last_name' THEN nullif(body->>'last_name', '') ELSE u.last_name END,
        updated_at = CURRENT_TIMESTAMP
    WHERE u.id = shop.pid(t, rid) AND u.metadata->>'tenant' = t AND u.deleted_at IS NULL
    RETURNING u.* INTO staff;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('user', shop.staff_user_document(t, staff));
END $$;

CREATE FUNCTION shop.api_delete_users_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    user_key text := shop.pid(t, rid);
BEGIN
    IF rid = who AND rid <> '' THEN PERFORM shop.reject(400); END IF;
    PERFORM FROM public."user" u
    WHERE u.id = user_key AND u.metadata->>'tenant' = t AND u.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF shop.identity_strands_super(user_key, ARRAY[shop.identity_super_role()]) THEN PERFORM shop.reject(400); END IF;
    DELETE FROM public.auth_password_reset_token r USING public.auth_identity a
    WHERE a.app_metadata->>'tenant' = t AND a.app_metadata->>'user_id' = user_key
        AND r.auth_identity_id = a.id;
    DELETE FROM public.auth_identity a
    WHERE a.app_metadata->>'tenant' = t AND a.app_metadata->>'user_id' = user_key
        AND a.app_metadata->'staff_provider_links' = 'true'::jsonb;
    UPDATE public.auth_identity a SET app_metadata = a.app_metadata - 'user_id', updated_at = CURRENT_TIMESTAMP
    WHERE a.app_metadata->>'tenant' = t AND a.app_metadata->>'user_id' = user_key;
    DELETE FROM public.user_rbac_role WHERE user_id = user_key;
    DELETE FROM public.user_preference WHERE user_id = user_key;
    DELETE FROM public."user" WHERE id = user_key AND metadata->>'tenant' = t;
    RETURN jsonb_build_object('id', rid, 'object', 'user', 'deleted', true);
END $$;

CREATE FUNCTION shop.api_staff_reset(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    user_key text := shop.pid(t, rid);
    provider public.provider_identity;
    secret text;
BEGIN
    IF rid IS NULL OR rid COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' THEN PERFORM shop.reject(400); END IF;
    PERFORM FROM public."user" u
    WHERE u.id = user_key AND u.metadata->>'tenant' = t AND u.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT p.* INTO provider FROM public.provider_identity p
    JOIN public.auth_identity a ON a.id = p.auth_identity_id
    WHERE a.app_metadata->>'tenant' = t AND a.app_metadata->>'user_id' = user_key
        AND a.deleted_at IS NULL AND p.deleted_at IS NULL AND p.provider = 'emailpass'
    ORDER BY p.id LIMIT 1 FOR UPDATE OF a, p;
    IF NOT FOUND THEN PERFORM shop.reject(400); END IF;

    DELETE FROM public.auth_password_reset_token r USING public.auth_identity a, public.provider_identity p
    WHERE a.app_metadata->>'tenant' = t AND a.app_metadata->>'user_id' = user_key
        AND p.auth_identity_id = a.id AND p.provider = 'emailpass'
        AND r.auth_identity_id = a.id AND r.provider_identity_id = p.id;
    secret := gen_random_uuid()::text;
    INSERT INTO public.auth_password_reset_token (id, auth_identity_id, provider_identity_id, entity_id, token_hash, expires_at)
    VALUES (shop.uid('reset_'), provider.auth_identity_id, provider.id, provider.entity_id,
        encode(sha256(convert_to(secret, 'UTF8')), 'hex'), clock_timestamp() + interval '5 minutes');
    RETURN jsonb_build_object('token', secret);
END $$;

REVOKE EXECUTE ON FUNCTION
    shop.api_get_users(text,text,text,text,text,jsonb),
    shop.api_get_users_one(text,text,text,text,text,jsonb),
    shop.api_post_users(text,text,text,text,text,jsonb),
    shop.api_post_users_one(text,text,text,text,text,jsonb),
    shop.api_delete_users_one(text,text,text,text,text,jsonb),
    shop.api_staff_reset(text,text,text,text,text,jsonb)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    shop.api_get_users(text,text,text,text,text,jsonb),
    shop.api_get_users_one(text,text,text,text,text,jsonb),
    shop.api_post_users(text,text,text,text,text,jsonb),
    shop.api_post_users_one(text,text,text,text,text,jsonb),
    shop.api_delete_users_one(text,text,text,text,text,jsonb),
    shop.api_staff_reset(text,text,text,text,text,jsonb)
TO shop;
