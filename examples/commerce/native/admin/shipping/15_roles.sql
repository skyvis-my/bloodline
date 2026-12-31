-- The directory owns user identity. Lock its row to serialize assignment and
-- provider changes against each other and against deletion.
CREATE FUNCTION shop.staffroles_user(t text, rid text, writing boolean) RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    physical_id text;
BEGIN
    IF rid IS NULL OR rid COLLATE "C" !~ '^[a-z0-9_-]{1,64}\Z' THEN
        PERFORM shop.reject(400);
    END IF;
    IF writing THEN
        SELECT u.id INTO physical_id FROM public."user" u
        WHERE u.id = shop.pid(t, rid) AND u.metadata->>'tenant' = t AND u.deleted_at IS NULL
        FOR UPDATE;
    ELSE
        SELECT u.id INTO physical_id FROM public."user" u
        WHERE u.id = shop.pid(t, rid) AND u.metadata->>'tenant' = t AND u.deleted_at IS NULL;
    END IF;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN physical_id;
END $$;

-- Medusa's join stores the role key and timestamps. Global keys are plain
-- handles. Scoped keys use separators outside the accepted handle alphabet.
-- The generated join ID carries the original granter for the response.
CREATE FUNCTION shop.staffroles_assignment(item jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    role_id text := item->>'role_id';
    scope_name text := item->>'scope';
    scope_id text := item->>'scope_id';
BEGIN
    IF jsonb_typeof(item) IS DISTINCT FROM 'object'
        OR jsonb_typeof(item->'role_id') IS DISTINCT FROM 'string'
        OR role_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,31}\Z'
        OR item - ARRAY['role_id', 'scope', 'scope_id'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF NOT (item ?| ARRAY['scope', 'scope_id']) THEN RETURN role_id; END IF;
    IF jsonb_typeof(item->'scope') IS DISTINCT FROM 'string'
        OR jsonb_typeof(item->'scope_id') IS DISTINCT FROM 'string'
        OR scope_name COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,31}\Z'
        OR scope_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}\Z' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN scope_name || ':' || scope_id || ':' || role_id;
END $$;

CREATE FUNCTION shop.staffroles_batch(body jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    assignments jsonb := body->'assignments';
    seats text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR jsonb_typeof(assignments) IS DISTINCT FROM 'array'
        OR body - 'assignments' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(assignments) NOT BETWEEN 1 AND 32 THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT array_agg(shop.staffroles_assignment(item) ORDER BY position) INTO seats
    FROM jsonb_array_elements(assignments) WITH ORDINALITY AS list(item, position);
    IF (SELECT count(DISTINCT seat) FROM unnest(seats) AS requested(seat)) <> cardinality(seats) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN seats;
END $$;

CREATE FUNCTION shop.staffroles_roster(physical_id text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'role', coalesce(nullif(split_part(g.rbac_role_id, ':', 3), ''), g.rbac_role_id),
        'scope', CASE WHEN strpos(g.rbac_role_id, ':') > 0 THEN split_part(g.rbac_role_id, ':', 1) END,
        'scope_id', nullif(split_part(g.rbac_role_id, ':', 2), ''),
        'granted_by', nullif(split_part(g.id, ':', 2), ''),
        'granted_at', g.created_at)
        ORDER BY (strpos(g.rbac_role_id, ':') > 0), g.rbac_role_id COLLATE "C"), '[]'::jsonb)
    FROM public.user_rbac_role g WHERE g.user_id = physical_id AND g.deleted_at IS NULL
$$;

CREATE FUNCTION shop.api_staffroles_me(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    physical_id text := shop.pid(t, who);
BEGIN
    RETURN shop.api_get_users_one(t, who, who, '', '', '{}'::jsonb)
        || shop.identity_availability(physical_id)
        || jsonb_build_object('roles', shop.identity_assigned(physical_id));
END $$;

CREATE FUNCTION shop.api_staffroles_me_revise(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR jsonb_typeof(body->'first_name') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'last_name') IS DISTINCT FROM 'string'
        OR body - ARRAY['first_name', 'last_name'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.api_post_users_one(t, who, who, '', '', body);
END $$;

CREATE FUNCTION shop.api_staffroles_roles(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    physical_id text := shop.staffroles_user(t, rid, false);
    seats jsonb := shop.staffroles_roster(physical_id);
BEGIN
    RETURN shop.identity_availability(physical_id) || jsonb_build_object(
        'roles', seats, 'count', jsonb_array_length(seats), 'offset', 0, 'limit', 16);
END $$;

CREATE FUNCTION shop.api_staffroles_roles_grant(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    seats text[] := shop.staffroles_batch(body);
    physical_id text := shop.staffroles_user(t, rid, true);
    seat text;
    store_id text;
BEGIN
    IF NOT shop.identity_roles_known(seats) THEN PERFORM shop.reject(400); END IF;
    FOREACH seat IN ARRAY seats LOOP
        IF strpos(seat, ':') = 0 THEN CONTINUE; END IF;
        IF split_part(seat, ':', 1) <> 'store' THEN PERFORM shop.reject(400); END IF;
        store_id := split_part(seat, ':', 2);
        PERFORM FROM public.store s
        WHERE s.deleted_at IS NULL AND (
            (s.id = shop.pid(t, store_id) AND s.metadata->>'tenant' = t)
            OR (s.id = store_id AND s.id = 'store_' || t))
        FOR SHARE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END LOOP;

    IF (SELECT count(*) FROM (
        SELECT rbac_role_id::text FROM public.user_rbac_role g
        WHERE g.user_id = physical_id AND g.deleted_at IS NULL
        UNION SELECT unnest(seats)
    ) AS settled) > 16 THEN
        PERFORM shop.reject(400);
    END IF;

    INSERT INTO public.user_rbac_role AS held (user_id, rbac_role_id, id)
    SELECT physical_id, requested.seat, shop.uid('urr_') || ':' || who
    FROM unnest(seats) AS requested(seat)
    ON CONFLICT (user_id, rbac_role_id) DO UPDATE
    SET id = EXCLUDED.id, created_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP, deleted_at = NULL
    WHERE held.deleted_at IS NOT NULL;

    RETURN jsonb_build_object('roles', shop.staffroles_roster(physical_id));
END $$;

CREATE FUNCTION shop.staffroles_remove(physical_id text, seats text[]) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    removed integer;
BEGIN
    IF shop.identity_strands_super(physical_id, seats) THEN PERFORM shop.reject(400); END IF;
    UPDATE public.user_rbac_role g SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE g.user_id = physical_id AND g.rbac_role_id = ANY(seats) AND g.deleted_at IS NULL;
    GET DIAGNOSTICS removed = ROW_COUNT;
    IF removed <> cardinality(seats) THEN PERFORM shop.reject(404); END IF;
    RETURN (SELECT jsonb_agg(coalesce(nullif(split_part(seat, ':', 3), ''), seat) ORDER BY position)
        FROM unnest(seats) WITH ORDINALITY AS requested(seat, position));
END $$;

CREATE FUNCTION shop.api_staffroles_roles_drop(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    seats text[] := shop.staffroles_batch(body);
    physical_id text := shop.staffroles_user(t, rid, true);
BEGIN
    RETURN jsonb_build_object('ids', shop.staffroles_remove(physical_id, seats),
        'object', 'user_role', 'deleted', true);
END $$;

CREATE FUNCTION shop.api_staffroles_role_drop(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    seat text;
    physical_id text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR (body <> '{}'::jsonb AND NOT (body ?& ARRAY['scope', 'scope_id']))
        OR (body = '{}'::jsonb AND current_setting('shop.has_body', true) = 'true')
        OR body - ARRAY['scope', 'scope_id'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    seat := shop.staffroles_assignment(body || jsonb_build_object('role_id', sub_id));
    physical_id := shop.staffroles_user(t, rid, true);
    PERFORM shop.staffroles_remove(physical_id, ARRAY[seat]);
    RETURN jsonb_build_object('id', sub_id, 'object', 'user_role', 'deleted', true);
END $$;

CREATE FUNCTION shop.staffroles_providers(t text, physical_id text)
RETURNS TABLE (provider text, linked_at timestamptz)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT p.provider, min(p.created_at) FROM public.provider_identity p
    JOIN public.auth_identity a ON a.id = p.auth_identity_id AND a.deleted_at IS NULL
    WHERE a.app_metadata->>'tenant' = t AND a.app_metadata->>'user_id' = physical_id AND p.deleted_at IS NULL
    GROUP BY p.provider
$$;

CREATE FUNCTION shop.staffroles_provider_view(t text, physical_id text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('providers', coalesce(jsonb_agg(to_jsonb(p) ORDER BY p.provider COLLATE "C"), '[]'::jsonb))
    FROM shop.staffroles_providers(t, physical_id) p
$$;

CREATE FUNCTION shop.api_staffroles_providers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    RETURN shop.staffroles_provider_view(t, shop.staffroles_user(t, rid, false));
END $$;

CREATE FUNCTION shop.api_staffroles_providers_link(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    additions text[];
    removals text[];
    physical_id text;
    identity_id text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR jsonb_typeof(body->'add') IS DISTINCT FROM 'array'
        OR jsonb_typeof(body->'remove') IS DISTINCT FROM 'array'
        OR body - ARRAY['add', 'remove'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(body->'add') > 32 OR jsonb_array_length(body->'remove') > 32
        OR jsonb_array_length(body->'add') + jsonb_array_length(body->'remove') = 0 THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (
        SELECT FROM jsonb_array_elements((body->'add') || (body->'remove')) AS listed(item)
        WHERE jsonb_typeof(item) IS DISTINCT FROM 'string'
            OR (item #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,31}\Z'
    ) THEN
        PERFORM shop.reject(400);
    END IF;
    additions := ARRAY(SELECT jsonb_array_elements_text(body->'add'));
    removals := ARRAY(SELECT jsonb_array_elements_text(body->'remove'));
    IF (SELECT count(DISTINCT entry) FROM unnest(additions || removals) AS named(entry))
        <> cardinality(additions) + cardinality(removals) THEN
        PERFORM shop.reject(400);
    END IF;
    physical_id := shop.staffroles_user(t, rid, true);

    IF (SELECT count(*) FROM (
        SELECT p.provider FROM shop.staffroles_providers(t, physical_id) p
        WHERE p.provider <> ALL(removals)
        UNION SELECT unnest(additions)
    ) AS settled) > 4 THEN
        PERFORM shop.reject(400);
    END IF;

    WITH unlinked AS (
        UPDATE public.provider_identity p SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
        FROM public.auth_identity a
        WHERE p.auth_identity_id = a.id AND a.deleted_at IS NULL
          AND a.app_metadata->>'tenant' = t AND a.app_metadata->>'user_id' = physical_id
          AND p.deleted_at IS NULL AND p.provider = ANY(removals)
        RETURNING p.id
    )
    UPDATE public.auth_password_reset_token r SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE r.provider_identity_id IN (SELECT id FROM unlinked) AND r.deleted_at IS NULL;

    additions := ARRAY(SELECT unnest(additions) EXCEPT SELECT provider FROM shop.staffroles_providers(t, physical_id));
    IF cardinality(additions) > 0 THEN
        SELECT a.id INTO identity_id FROM public.auth_identity a
        WHERE a.app_metadata->>'tenant' = t AND a.app_metadata->>'user_id' = physical_id
          AND a.app_metadata->'staff_provider_links' = 'true'::jsonb AND a.deleted_at IS NULL
        ORDER BY a.created_at, a.id LIMIT 1;

        IF NOT FOUND THEN
            INSERT INTO public.auth_identity (id, app_metadata)
            VALUES (shop.uid('auth_'), jsonb_build_object(
                'tenant', t, 'user_id', physical_id, 'staff_provider_links', true))
            RETURNING id INTO identity_id;
        END IF;

        -- An administrative link has no verified external subject or credential.
        INSERT INTO public.provider_identity (id, entity_id, provider, auth_identity_id)
        SELECT shop.uid('pro_'), shop.uid('staff-link_'), entry, identity_id
        FROM unnest(additions) AS incoming(entry);
    END IF;

    RETURN shop.staffroles_provider_view(t, physical_id);
END $$;

REVOKE EXECUTE ON FUNCTION
    shop.api_staffroles_me(text, text, text, text, text, jsonb),
    shop.api_staffroles_me_revise(text, text, text, text, text, jsonb),
    shop.api_staffroles_roles(text, text, text, text, text, jsonb),
    shop.api_staffroles_roles_grant(text, text, text, text, text, jsonb),
    shop.api_staffroles_roles_drop(text, text, text, text, text, jsonb),
    shop.api_staffroles_role_drop(text, text, text, text, text, jsonb),
    shop.api_staffroles_providers(text, text, text, text, text, jsonb),
    shop.api_staffroles_providers_link(text, text, text, text, text, jsonb)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    shop.api_staffroles_me(text, text, text, text, text, jsonb),
    shop.api_staffroles_me_revise(text, text, text, text, text, jsonb),
    shop.api_staffroles_roles(text, text, text, text, text, jsonb),
    shop.api_staffroles_roles_grant(text, text, text, text, text, jsonb),
    shop.api_staffroles_roles_drop(text, text, text, text, text, jsonb),
    shop.api_staffroles_role_drop(text, text, text, text, text, jsonb),
    shop.api_staffroles_providers(text, text, text, text, text, jsonb),
    shop.api_staffroles_providers_link(text, text, text, text, text, jsonb)
TO shop;
