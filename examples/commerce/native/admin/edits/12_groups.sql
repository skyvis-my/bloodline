GRANT SELECT, INSERT (id, name, metadata, created_by),
    UPDATE (name, metadata, updated_at, deleted_at) ON public.customer_group TO shop;
GRANT SELECT, INSERT (id, customer_id, customer_group_id),
    UPDATE (updated_at, deleted_at) ON public.customer_group_customer TO shop;

-- The Medusa index makes live names globally unique. Reserve a namespace for
-- other tenants while keeping the public label in the row's metadata.
CREATE FUNCTION shop.edits_group_storage_name(t text, label text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN t = 'demo' AND left(label, 1) <> chr(31) THEN label
        ELSE chr(31) || length(t)::text || ':' || t || label END
$$;

INSERT INTO public.customer_group (id, name, metadata)
VALUES ('club', 'Club', '{"tenant":"demo","label":"Club","profile":{}}');

CREATE FUNCTION shop.edits_group_lock(t text) RETURNS void
LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.customer_groups', t)::text, 0))
$$;

CREATE FUNCTION shop.edits_group_document(t text, gid text, expand boolean) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', g.id, 'name', COALESCE(g.metadata->>'label', g.name),
        'metadata', COALESCE(g.metadata->'profile', '{}'::jsonb),
        'members', linked.members)
        || CASE WHEN expand THEN jsonb_build_object('customers', linked.customers)
            ELSE '{}'::jsonb END
    FROM public.customer_group g
    CROSS JOIN LATERAL (
        SELECT COALESCE(jsonb_agg(member ORDER BY member), '[]'::jsonb) AS members,
            COALESCE(
                jsonb_agg(jsonb_build_object('id', member, 'email', email) ORDER BY member)
                    FILTER (WHERE expand),
                '[]'::jsonb) AS customers
        FROM (
            SELECT DISTINCT COALESCE(c.metadata->>'subject', c.id) AS member, c.email
            FROM public.customer_group_customer l
            JOIN public.customer c ON c.id = l.customer_id
            WHERE l.customer_group_id = g.id AND l.deleted_at IS NULL
              AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
        ) scoped
    ) linked
    WHERE g.id = gid AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL
$$;

CREATE FUNCTION shop.edits_group_one(t text, gid text, expand boolean) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    doc jsonb := shop.edits_group_document(t, gid, expand);
BEGIN
    IF doc IS NULL THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('customer_group', doc, 'group', doc);
END $$;

CREATE FUNCTION shop.edits_group_fields(body jsonb, searching boolean) RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - (CASE WHEN searching THEN ARRAY['q', 'fields', 'limit', 'offset']
            ELSE ARRAY['fields'] END) <> '{}'::jsonb
       OR (body ? 'fields' AND body->'fields' IS DISTINCT FROM '"*customers"'::jsonb)
       OR (body ? 'q' AND (jsonb_typeof(body->'q') <> 'string' OR body->>'q' = ''))
       OR (searching AND EXISTS (SELECT FROM jsonb_each(body - ARRAY['q', 'fields'])
           WHERE jsonb_typeof(value) <> 'string')) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN body ? 'fields';
END $$;

CREATE FUNCTION shop.api_groups_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    expand boolean := shop.edits_group_fields(body, true);
    query text := COALESCE(body->>'q', '');
    take integer;
    skip integer;
    items jsonb;
    total bigint;
BEGIN
    take := shop.ops_page(body->>'limit', 50, 100);
    skip := shop.ops_page(body->>'offset', 0, 1000000);
    WITH matched AS (
        SELECT g.id FROM public.customer_group g
        WHERE g.metadata->>'tenant' = t AND g.deleted_at IS NULL
          AND (query = '' OR strpos(lower(COALESCE(g.metadata->>'label', g.name)), lower(query)) > 0)
    ), picked AS (
        SELECT id FROM matched ORDER BY id LIMIT take OFFSET skip
    )
    SELECT COALESCE(jsonb_agg(shop.edits_group_document(t, p.id, expand) ORDER BY p.id), '[]'::jsonb),
        (SELECT count(*) FROM matched)
    INTO items, total FROM picked p;
    RETURN jsonb_build_object('customer_groups', items, 'groups', items, 'count', total,
        'limit', take, 'offset', skip);
END $$;

CREATE FUNCTION shop.api_groups_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.edits_group_one(t, rid, shop.edits_group_fields(body, false))
$$;

CREATE FUNCTION shop.edits_group_handles(data jsonb, cap integer) RETURNS text[]
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    handles text[];
BEGIN
    IF jsonb_typeof(data) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(data) > cap OR EXISTS (
        SELECT FROM jsonb_array_elements(data) AS h(value)
        WHERE jsonb_typeof(h.value) <> 'string'
           OR (h.value#>>'{}') COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
    ) THEN PERFORM shop.reject(400); END IF;

    SELECT COALESCE(array_agg(DISTINCT h.value ORDER BY h.value), ARRAY[]::text[])
        INTO handles FROM jsonb_array_elements_text(data) AS h(value);
    IF cardinality(handles) <> jsonb_array_length(data) THEN PERFORM shop.reject(400); END IF;
    RETURN handles;
END $$;

CREATE FUNCTION shop.edits_group_insert_links(t text, gid text, ids text[]) RETURNS void
LANGUAGE sql SET search_path = pg_catalog AS $$
    INSERT INTO public.customer_group_customer (id, customer_id, customer_group_id)
    SELECT shop.uid('cusgc_'), c.id, g.id
    FROM public.customer_group g CROSS JOIN public.customer c
    WHERE g.id = gid AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL
      AND c.id = ANY(ids) AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
      AND NOT EXISTS (
          SELECT FROM public.customer_group_customer l
          WHERE l.customer_group_id = gid AND l.customer_id = c.id AND l.deleted_at IS NULL
      )
$$;

CREATE FUNCTION shop.edits_group_change_members(t text, gid text, body jsonb) RETURNS boolean
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    replace_members boolean := body ? 'members';
    additions text[];
    removals text[];
    add_ids text[];
    remove_ids text[];
    resolved bigint;
    unique_handles bigint;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF replace_members THEN
        IF body - 'members' <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
        additions := shop.edits_group_handles(body->'members', 1000);
        removals := ARRAY[]::text[];
    ELSE
        IF body - ARRAY['add', 'remove'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
        additions := shop.edits_group_handles(COALESCE(body->'add', '[]'::jsonb), 2000);
        removals := shop.edits_group_handles(COALESCE(body->'remove', '[]'::jsonb), 2000);
        IF cardinality(additions) + cardinality(removals) > 2000 OR additions && removals THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    PERFORM shop.edits_group_lock(t);
    PERFORM FROM public.customer_group g
    WHERE g.id = gid AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    SELECT COALESCE(array_agg(id) FILTER (WHERE handle = ANY(additions)), ARRAY[]::text[]),
        COALESCE(array_agg(id) FILTER (WHERE handle = ANY(removals)), ARRAY[]::text[]),
        count(*), count(DISTINCT handle)
    INTO add_ids, remove_ids, resolved, unique_handles
    FROM (
        SELECT c.id, COALESCE(c.metadata->>'subject', c.id) AS handle
        FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
          AND COALESCE(c.metadata->>'subject', c.id) = ANY(additions || removals)
        ORDER BY c.id FOR NO KEY UPDATE
    ) locked;
    IF resolved <> cardinality(additions) + cardinality(removals) OR resolved <> unique_handles THEN
        PERFORM shop.reject(400);
    END IF;

    UPDATE public.customer_group_customer l SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE l.customer_group_id = gid AND l.deleted_at IS NULL
      AND (CASE WHEN replace_members THEN NOT (l.customer_id = ANY(add_ids))
            ELSE l.customer_id = ANY(remove_ids) END);
    PERFORM shop.edits_group_insert_links(t, gid, add_ids);
    IF (SELECT count(*) FROM public.customer_group_customer l
        WHERE l.customer_group_id = gid AND l.deleted_at IS NULL) > 1000 THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN replace_members;
END $$;

CREATE FUNCTION shop.edits_group_write(t text, who text, gid text, body jsonb, creating boolean, expand boolean)
RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    label text := body->>'name';
    profile jsonb := COALESCE(body->'metadata', '{}'::jsonb);
    requested_members boolean := body ? 'members';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb
       OR body - ARRAY['name', 'metadata', 'members'] <> '{}'::jsonb
       OR jsonb_typeof(profile) <> 'object'
       OR ((creating OR requested_members OR body ? 'name') AND (
           jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
           OR label !~ '[^[:space:]]' OR octet_length(label) > 200
       ))
       OR (requested_members AND ((NOT creating AND body ? 'metadata') OR body->'members' = '[]'::jsonb)) THEN
        PERFORM shop.reject(400);
    END IF;

    PERFORM shop.edits_group_lock(t);
    IF creating THEN
        INSERT INTO public.customer_group (id, name, metadata, created_by)
        VALUES (gid, shop.edits_group_storage_name(t, label),
            jsonb_build_object('tenant', t, 'label', label, 'profile', profile), who);
    ELSE
        UPDATE public.customer_group g SET
            name = COALESCE(shop.edits_group_storage_name(t, label), g.name),
            metadata = g.metadata || jsonb_build_object(
                'label', COALESCE(label, g.metadata->>'label', g.name),
                'profile', COALESCE(g.metadata->'profile', '{}'::jsonb) || profile
            ),
            updated_at = CURRENT_TIMESTAMP
        WHERE g.id = gid AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;
    IF requested_members THEN
        PERFORM shop.edits_group_change_members(t, gid, jsonb_build_object('members', body->'members'));
    END IF;
    RETURN shop.edits_group_one(t, gid, expand);
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(409);
END $$;

CREATE FUNCTION shop.api_groups_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.edits_group_write(t, who, shop.uid('group_'), body, true, false)
$$;

CREATE FUNCTION shop.api_post_customer_groups_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.edits_group_write(t, who, rid, body, false, shop.edits_group_fields(
        COALESCE(NULLIF(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb), false))
$$;

CREATE FUNCTION shop.api_delete_customer_groups_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.edits_group_lock(t);
    UPDATE public.customer_group g SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE g.id = rid AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    UPDATE public.customer_group_customer l SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE l.customer_group_id = rid AND l.deleted_at IS NULL;
    RETURN jsonb_build_object('id', rid, 'object', 'customer_group', 'deleted', true);
END $$;

CREATE FUNCTION shop.api_get_customer_groups_one_customers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    doc jsonb := shop.edits_group_document(t, rid, false);
BEGIN
    IF doc IS NULL THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('group_id', rid, 'members', doc->'members');
END $$;

CREATE FUNCTION shop.api_post_customer_groups_one_customers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF shop.edits_group_change_members(t, rid, body) THEN
        RETURN shop.api_get_customer_groups_one_customers(t, who, rid, sub_id, third_id, '{}'::jsonb);
    END IF;
    RETURN shop.edits_group_one(t, rid, true);
END $$;

CREATE FUNCTION shop.api_post_customers_id_customer_groups(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    additions text[];
    removals text[];
    named text[];
    customer public.customer;
    groups jsonb;
    total bigint;
    gid text;
    query jsonb := COALESCE(NULLIF(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    expand boolean := query <> '{}'::jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['add', 'remove'] <> '{}'::jsonb
       OR rid IS NULL OR rid COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
       OR (expand AND query <> '{"fields":"groups.id"}'::jsonb) THEN
        PERFORM shop.reject(400);
    END IF;
    additions := shop.edits_group_handles(COALESCE(body->'add', '[]'::jsonb), 256);
    removals := shop.edits_group_handles(COALESCE(body->'remove', '[]'::jsonb), 256);
    named := additions || removals;
    IF cardinality(named) = 0 OR additions && removals THEN PERFORM shop.reject(400); END IF;

    PERFORM shop.edits_group_lock(t);
    IF (SELECT count(*) FROM public.customer_group g
        WHERE g.id = ANY(named) AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL) <> cardinality(named) THEN
        PERFORM shop.reject(404);
    END IF;
    customer := shop.admin_customer_lock(t, rid);

    UPDATE public.customer_group_customer l SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE l.customer_id = customer.id AND l.customer_group_id = ANY(removals) AND l.deleted_at IS NULL;
    FOREACH gid IN ARRAY additions LOOP
        PERFORM shop.edits_group_insert_links(t, gid, ARRAY[customer.id]);
        IF (SELECT count(*) FROM public.customer_group_customer l
            WHERE l.customer_group_id = gid AND l.deleted_at IS NULL) > 1000 THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', g.id, 'name', COALESCE(g.metadata->>'label', g.name))
        ORDER BY g.id), '[]'::jsonb), count(*) INTO groups, total
    FROM public.customer_group g
    WHERE g.metadata->>'tenant' = t AND g.deleted_at IS NULL
      AND EXISTS (
          SELECT FROM public.customer_group_customer l
          WHERE l.customer_group_id = g.id AND l.customer_id = customer.id AND l.deleted_at IS NULL
      );
    IF total > 64 THEN PERFORM shop.reject(400); END IF;
    IF expand THEN
        RETURN jsonb_build_object('customer', shop.admin_customer_document(customer)
            || jsonb_build_object('groups', groups));
    END IF;
    RETURN jsonb_build_object('customer', COALESCE(customer.metadata->>'subject', customer.id), 'groups', groups);
END $$;
