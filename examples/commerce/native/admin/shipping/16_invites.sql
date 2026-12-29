CREATE FUNCTION shop.invite_document(row_data public.invite, fresh_token text DEFAULT NULL)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', row_data.metadata->>'external_id',
        'object', 'invite',
        'email', row_data.email,
        'role', row_data.metadata->>'role',
        'created_at', row_data.created_at,
        'sent_at', row_data.updated_at,
        'expires_at', row_data.expires_at,
        'metadata', row_data.metadata->'profile',
        'roles', COALESCE((
            SELECT jsonb_agg(jsonb_build_object('role', seat.role, 'scope', seat.scope,
                'scope_id', seat.scope_id) ORDER BY seat.role, seat.scope NULLS FIRST, seat.scope_id)
            FROM (
                SELECT CASE WHEN l.rbac_role_id LIKE 'store:%'
                            THEN split_part(l.rbac_role_id, ':', 3) ELSE l.rbac_role_id END AS role,
                    CASE WHEN l.rbac_role_id LIKE 'store:%' THEN 'store' END AS scope,
                    NULLIF(split_part(l.rbac_role_id, ':', 2), '') AS scope_id
                FROM public.invite_rbac_role l
                WHERE l.invite_id = row_data.id AND l.deleted_at IS NULL
            ) seat
        ), '[]'::jsonb)
    ) || CASE WHEN fresh_token IS NULL THEN '{}'::jsonb
            ELSE jsonb_build_object('token', fresh_token) END;
$$;

CREATE FUNCTION shop.api_get_invites(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    WITH owned AS (
        SELECT i FROM public.invite i
        WHERE i.metadata->>'tenant' = t AND NOT i.accepted AND i.deleted_at IS NULL
    ), page AS (
        SELECT owned.i FROM owned
        ORDER BY (owned.i).created_at, (owned.i).id LIMIT 50
    )
    SELECT jsonb_build_object(
        'invites', COALESCE(jsonb_agg(shop.invite_document(page.i)
            ORDER BY (page.i).created_at, (page.i).id), '[]'::jsonb),
        'count', (SELECT count(*) FROM owned), 'offset', 0, 'limit', 50)
    FROM page;
$$;

CREATE FUNCTION shop.api_get_invites_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    SELECT shop.invite_document(i) INTO result FROM public.invite i
    WHERE i.id = shop.pid(t, rid) AND i.metadata->>'tenant' = t
      AND NOT i.accepted AND i.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('invite', result);
END $$;

CREATE FUNCTION shop.invite_seats(t text, entries jsonb)
RETURNS text[] LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    seats text[] := ARRAY[]::text[];
    entry jsonb;
    scope_value jsonb;
    seat_role text;
    store_id text;
    seat_key text;
BEGIN
    IF jsonb_typeof(entries) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(entries) NOT BETWEEN 1 AND 8 THEN PERFORM shop.reject(400); END IF;

    FOR entry IN SELECT value FROM jsonb_array_elements(entries) LOOP
        seat_role := entry->>'role_id';
        IF jsonb_typeof(entry) IS DISTINCT FROM 'object'
           OR entry - ARRAY['role_id', 'scopes'] <> '{}'::jsonb
           OR COALESCE(seat_role, '') NOT IN ('admin', 'staff', 'viewer') THEN
            PERFORM shop.reject(400);
        END IF;

        IF NOT (entry ? 'scopes') THEN
            IF seat_role = ANY(seats) OR cardinality(seats) >= 8 THEN PERFORM shop.reject(400); END IF;
            seats := array_append(seats, seat_role);
            CONTINUE;
        END IF;

        IF jsonb_typeof(entry->'scopes') IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(entry->'scopes') NOT BETWEEN 1 AND 8 THEN PERFORM shop.reject(400); END IF;

        FOR scope_value IN SELECT value FROM jsonb_array_elements(entry->'scopes') LOOP
            store_id := scope_value->>'id';
            IF jsonb_typeof(scope_value) IS DISTINCT FROM 'object'
               OR scope_value - ARRAY['type', 'id'] <> '{}'::jsonb
               OR scope_value->>'type' IS DISTINCT FROM 'store'
               OR jsonb_typeof(scope_value->'id') IS DISTINCT FROM 'string'
               OR COALESCE(store_id, '') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
                PERFORM shop.reject(400);
            END IF;
            IF NOT EXISTS (
                SELECT FROM public.store s
                WHERE s.deleted_at IS NULL AND (
                    (s.id = shop.pid(t, store_id) AND s.metadata->>'tenant' = t)
                    OR (s.id = store_id AND s.id = 'store_' || t)
                )
                FOR SHARE
            ) THEN
                PERFORM shop.reject(404);
            END IF;
            seat_key := 'store:' || store_id || ':' || seat_role;
            IF seat_key = ANY(seats) OR cardinality(seats) >= 8 THEN PERFORM shop.reject(400); END IF;
            seats := array_append(seats, seat_key);
        END LOOP;
    END LOOP;
    RETURN seats;
END $$;

CREATE FUNCTION shop.api_post_invites(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    external_id text := body->>'id';
    email_address text := body->>'email';
    invite_role text := body->>'role';
    seats text[] := ARRAY[]::text[];
    fresh_token text := gen_random_uuid()::text;
    created public.invite;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['id', 'email', 'role', 'roles', 'metadata'] <> '{}'::jsonb
       OR COALESCE(jsonb_typeof(body->'metadata'), 'null') NOT IN ('object', 'null')
       OR octet_length((body->'metadata')::text) > 2048
       OR jsonb_typeof(body->'email') IS DISTINCT FROM 'string'
       OR octet_length(email_address) NOT BETWEEN 1 AND 254
       OR email_address COLLATE "C" !~ '^[^@]+@[^@.]+([.][^@.]+)+$'
       OR email_address COLLATE "C" ~ '[^!-~]'
       OR (body ? 'id' AND (jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
           OR external_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'))
       OR (body ? 'role' AND (COALESCE(invite_role, '') NOT IN ('admin', 'staff', 'viewer') OR body ? 'roles')) THEN
        PERFORM shop.reject(400);
    END IF;

    IF body ? 'roles' THEN seats := shop.invite_seats(t, body->'roles'); END IF;
    external_id := COALESCE(external_id, shop.uid('invite_'));

    -- Medusa reserves active invite and user emails globally. Serialize the
    -- folded invite email check so case differences cannot bypass it.
    PERFORM pg_advisory_xact_lock(hashtextextended('shop.invite:' || lower(email_address), 0));
    IF EXISTS (SELECT FROM public.invite i WHERE lower(i.email) = lower(email_address)
               AND NOT i.accepted AND i.deleted_at IS NULL)
       OR EXISTS (SELECT FROM public."user" u WHERE lower(u.email) = lower(email_address)
                  AND u.deleted_at IS NULL) THEN
        PERFORM shop.reject(400);
    END IF;

    INSERT INTO public.invite (id, email, token, expires_at, metadata)
    VALUES (shop.pid(t, external_id), email_address, encode(sha256(convert_to(fresh_token, 'UTF8')), 'hex'),
            statement_timestamp() + interval '7 days',
            jsonb_build_object('tenant', t, 'external_id', external_id,
                               'role', invite_role, 'profile', body->'metadata'))
    ON CONFLICT DO NOTHING
    RETURNING * INTO created;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.invite_rbac_role (invite_id, rbac_role_id, id)
    SELECT created.id, seat, shop.uid('irr_') FROM unnest(seats) AS seat;

    RETURN jsonb_build_object('invite', shop.invite_document(created, fresh_token));
END $$;

CREATE FUNCTION shop.api_post_invites_one_resend(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    fresh_token text := gen_random_uuid()::text;
    resent public.invite;
BEGIN
    UPDATE public.invite i
    SET token = encode(sha256(convert_to(fresh_token, 'UTF8')), 'hex'),
        updated_at = statement_timestamp(), expires_at = statement_timestamp() + interval '7 days'
    WHERE i.id = shop.pid(t, rid) AND i.metadata->>'tenant' = t
      AND NOT i.accepted AND i.deleted_at IS NULL
    RETURNING i.* INTO resent;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    RETURN jsonb_build_object('invite', shop.invite_document(resent, fresh_token));
END $$;

CREATE FUNCTION shop.api_delete_invites_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    removed_id text;
BEGIN
    DELETE FROM public.invite i
    WHERE i.id = shop.pid(t, rid) AND i.metadata->>'tenant' = t
      AND NOT i.accepted AND i.deleted_at IS NULL
    RETURNING i.id INTO removed_id;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    DELETE FROM public.invite_rbac_role l WHERE l.invite_id = removed_id;
    RETURN jsonb_build_object('id', rid, 'object', 'invite', 'deleted', true);
END $$;

CREATE FUNCTION shop.api_invite_accept(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := COALESCE(NULLIF(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    invite_token text := query->>'token';
    offered public.invite;
    user_role text;
    result jsonb;
BEGIN
    IF query - 'token' <> '{}'::jsonb
       OR jsonb_typeof(query->'token') IS DISTINCT FROM 'string'
       OR invite_token COLLATE "C" !~ '^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$'
       OR jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['first_name', 'last_name'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (
        SELECT FROM jsonb_each(body)
        WHERE jsonb_typeof(value) <> 'string' OR octet_length(value#>>'{}') > 128
           OR (value#>>'{}') !~ '[^[:space:]]'
    ) THEN PERFORM shop.reject(400); END IF;

    SELECT i.* INTO offered FROM public.invite i
    WHERE i.metadata->>'tenant' = t AND NOT i.accepted AND i.deleted_at IS NULL
      AND i.token = encode(sha256(convert_to(invite_token, 'UTF8')), 'hex')
      AND i.expires_at > clock_timestamp()
      AND EXISTS (
          SELECT FROM public.customer c
          WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
            AND c.has_account AND c.deleted_at IS NULL AND lower(c.email) = lower(i.email)
      )
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT COALESCE(offered.metadata->>'role', min(l.rbac_role_id), 'viewer')
    INTO user_role FROM public.invite_rbac_role l
    WHERE l.invite_id = offered.id AND l.deleted_at IS NULL AND l.rbac_role_id NOT LIKE 'store:%';

    PERFORM shop.api_post_users(t, who, '', '', '', jsonb_build_object(
        'id', who, 'email', offered.email, 'role', user_role,
        'first_name', COALESCE(body->>'first_name', ''), 'last_name', COALESCE(body->>'last_name', '')));

    INSERT INTO public.user_rbac_role (user_id, rbac_role_id, id)
    SELECT shop.pid(t, who), l.rbac_role_id, shop.uid('urr_') || ':' || (offered.metadata->>'external_id')
    FROM public.invite_rbac_role l WHERE l.invite_id = offered.id AND l.deleted_at IS NULL;

    DELETE FROM public.invite_rbac_role l WHERE l.invite_id = offered.id;
    DELETE FROM public.invite i WHERE i.id = offered.id;

    result := shop.api_get_users_one(t, who, who, '', '', '{}'::jsonb);
    RETURN result;
END $$;

REVOKE EXECUTE ON FUNCTION
    shop.api_get_invites(text,text,text,text,text,jsonb),
    shop.api_get_invites_one(text,text,text,text,text,jsonb),
    shop.api_post_invites(text,text,text,text,text,jsonb),
    shop.api_post_invites_one_resend(text,text,text,text,text,jsonb),
    shop.api_delete_invites_one(text,text,text,text,text,jsonb),
    shop.api_invite_accept(text,text,text,text,text,jsonb)
FROM PUBLIC;
