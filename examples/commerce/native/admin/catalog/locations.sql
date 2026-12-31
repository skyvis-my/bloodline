CREATE FUNCTION shop.catalog_location_key(t text, rid text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN rid = 'loc_' || t AND t IN ('demo', 'second') THEN rid ELSE shop.pid(t, rid) END
$$;

CREATE FUNCTION shop.catalog_location_lock(t text, rid text) RETURNS public.stock_location
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    site public.stock_location;
BEGIN
    IF rid IS NULL OR rid !~ '^[a-z0-9_-]{1,64}$' OR rid IN ('-', '_') THEN
        PERFORM shop.reject(400);
    END IF;
    SELECT l.* INTO site FROM public.stock_location l
    WHERE l.id = shop.catalog_location_key(t, rid) AND shop.catalog_location_owned(l, t)
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN site;
END
$$;

CREATE FUNCTION shop.catalog_location_channels(t text, site_id text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object(
        'id', COALESCE(c.metadata->>'external_id', c.id),
        'name', c.name, 'kind', COALESCE(c.metadata->>'kind', 'online'),
        'currency', COALESCE(c.metadata->>'currency', 'usd'),
        'description', c.description, 'is_disabled', c.is_disabled,
        'created_at', c.created_at, 'updated_at', c.updated_at
    ) ORDER BY c.id), '[]'::jsonb)
    FROM public.sales_channel_stock_location s
    JOIN public.sales_channel c ON c.id = s.sales_channel_id
        AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
    WHERE s.stock_location_id = site_id AND s.deleted_at IS NULL
$$;

CREATE FUNCTION shop.catalog_location_document(l public.stock_location) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', COALESCE(l.metadata->>'external_id', l.id),
        'name', l.name, 'country', COALESCE(l.metadata->>'location_country',
            CASE WHEN a.country_code ~ '^[A-Za-z]{2}$' THEN lower(a.country_code) END),
        'address', CASE WHEN a.id IS NOT NULL THEN
            jsonb_strip_nulls(to_jsonb(a) - ARRAY['created_at','updated_at','deleted_at']) END,
        'created_at', l.created_at, 'metadata', l.metadata->'location_metadata')
    FROM (SELECT 1) x
    LEFT JOIN public.stock_location_address a ON a.id = l.address_id AND a.deleted_at IS NULL
$$;

CREATE FUNCTION shop.catalog_location_providers(site_id text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT COALESCE(jsonb_agg(jsonb_build_object('id', p.id,
        'name', CASE WHEN p.id = 'manual_manual' THEN 'Manual Fulfillment' ELSE p.id END,
        'is_enabled', p.is_enabled) ORDER BY p.id), '[]'::jsonb)
    FROM public.location_fulfillment_provider s
    JOIN public.fulfillment_provider p ON p.id = s.fulfillment_provider_id AND p.deleted_at IS NULL
    WHERE s.stock_location_id = site_id AND s.deleted_at IS NULL
$$;

CREATE FUNCTION shop.catalog_location_graph(t text, l public.stock_location) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.catalog_location_document(l) || jsonb_build_object(
        'fulfillment_providers', shop.catalog_location_providers(l.id),
        'fulfillment_sets', COALESCE((SELECT jsonb_agg(jsonb_build_object(
            'id', COALESCE(f.metadata->>'external_id', f.id), 'name', COALESCE(f.metadata->>'name', f.name),
            'type', f.type, 'created_at', f.created_at) ORDER BY f.id)
            FROM public.location_fulfillment_set s
            JOIN public.fulfillment_set f ON f.id = s.fulfillment_set_id
                AND f.deleted_at IS NULL AND f.metadata->>'tenant' = t
            WHERE s.stock_location_id = l.id AND s.deleted_at IS NULL), '[]'::jsonb),
        'sales_channels', shop.catalog_location_channels(t, l.id))
$$;

CREATE FUNCTION shop.api_locations_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    site public.stock_location;
    doc jsonb;
BEGIN
    IF body <> '{}' AND body <> '{"fields":"*sales_channels"}' THEN PERFORM shop.reject(400); END IF;
    SELECT l.* INTO site FROM public.stock_location l
    WHERE l.id = shop.catalog_location_key(t, rid) AND shop.catalog_location_owned(l, t);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF body ? 'fields' THEN
        RETURN jsonb_build_object('stock_location', jsonb_build_object(
            'id', rid, 'sales_channels', shop.catalog_location_channels(t, site.id)));
    END IF;
    doc := shop.catalog_location_document(site)
        || jsonb_build_object('fulfillment_providers', shop.catalog_location_providers(site.id));
    RETURN jsonb_build_object('location', doc, 'stock_location', doc);
END
$$;

CREATE FUNCTION shop.api_locations_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer;
    page_offset integer;
    docs jsonb;
    total bigint;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['name','q','sales_channel_id','limit','offset'] <> '{}'
        OR pg_column_size(body) > 1024
        OR EXISTS (SELECT FROM jsonb_each(body) k WHERE jsonb_typeof(k.value) <> 'string' OR k.value = '""')
        OR COALESCE(body->>'limit', '20') !~ '^[0-9]{1,7}$'
        OR COALESCE(body->>'offset', '0') !~ '^[0-9]{1,7}$'
    THEN PERFORM shop.reject(400); END IF;
    page_limit := COALESCE((body->>'limit')::integer, 20);
    page_offset := COALESCE((body->>'offset')::integer, 0);
    IF page_limit > 1000 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;

    WITH matching AS MATERIALIZED (
        SELECT l AS site, l.created_at, l.id FROM public.stock_location l
        WHERE shop.catalog_location_owned(l, t)
            AND (NOT body ? 'name' OR l.name = body->>'name')
            AND strpos(lower(l.name), lower(COALESCE(body->>'q', ''))) > 0
            AND (NOT body ? 'sales_channel_id' OR EXISTS (
                SELECT FROM public.sales_channel_stock_location s
                JOIN public.sales_channel c ON c.id = s.sales_channel_id
                    AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
                WHERE s.stock_location_id = l.id AND s.deleted_at IS NULL
                    AND c.id = shop.pid(t, body->>'sales_channel_id')))
    )
    SELECT COALESCE((SELECT jsonb_agg(shop.catalog_location_document(p.site) ORDER BY p.created_at, p.id)
        FROM (SELECT m.* FROM matching m ORDER BY created_at, id LIMIT page_limit OFFSET page_offset) p),
        '[]'::jsonb), (SELECT count(*) FROM matching)
    INTO docs, total;
    RETURN jsonb_build_object('stock_locations', docs, 'locations', docs,
        'count', total, 'offset', page_offset, 'limit', page_limit);
END
$$;

CREATE FUNCTION shop.catalog_location_address(a jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN jsonb_typeof(a) IS DISTINCT FROM 'object' THEN false ELSE
        a ?& ARRAY['address_1','country_code']
        AND a - ARRAY['address_1','address_2','company','city','country_code',
            'phone','province','postal_code','metadata'] = '{}'
        AND NOT EXISTS (SELECT FROM jsonb_each(a) f WHERE
            CASE WHEN key = 'metadata' THEN jsonb_typeof(value) <> 'object'
            ELSE jsonb_typeof(value) <> 'string' OR a->>key !~ '[^[:space:]]'
                OR octet_length(a->>key) > 512 END)
    END
$$;

CREATE FUNCTION shop.catalog_location_save(t text, rid text, body jsonb) RETURNS public.stock_location
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    site public.stock_location;
    external_id text;
    address_doc jsonb;
    location_data jsonb;
    location_address_id text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN PERFORM shop.reject(400); END IF;
    IF body ? 'id' THEN
        IF body - ARRAY['id','name','country'] <> '{}'
            OR jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
            OR body->>'id' !~ '^[a-z0-9_-]{1,64}$' OR body->>'id' IN ('-', '_')
            OR jsonb_typeof(body->'country') IS DISTINCT FROM 'string'
            OR body->>'country' !~ '^[a-z]{2}$'
            OR (rid <> '' AND rid <> body->>'id')
        THEN PERFORM shop.reject(400); END IF;
    ELSIF body - ARRAY['name','address','metadata'] <> '{}'
        OR (body ? 'metadata' AND jsonb_typeof(body->'metadata') <> 'object')
    THEN PERFORM shop.reject(400); END IF;
    IF (rid = '' OR body ? 'name' OR body ? 'id') AND (
        jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR body->>'name' !~ '[^[:space:]]' OR octet_length(body->>'name') > 512)
    THEN PERFORM shop.reject(400); END IF;

    IF rid <> '' THEN site := shop.catalog_location_lock(t, rid); END IF;
    external_id := COALESCE(NULLIF(rid, ''), body->>'id', shop.uid('sloc_'));
    location_data := COALESCE(site.metadata, '{}');
    IF site.id IS DISTINCT FROM 'loc_' || t THEN
        location_data := location_data || jsonb_build_object('tenant', t, 'external_id', external_id);
    END IF;
    location_address_id := site.address_id;
    IF body ? 'metadata' THEN
        location_data := location_data || jsonb_build_object('location_metadata',
            COALESCE(location_data->'location_metadata', '{}') || (body->'metadata'));
    END IF;
    IF body ? 'country' THEN
        location_data := location_data || jsonb_build_object('location_country', body->>'country');
        IF location_address_id IS NOT NULL THEN
            UPDATE public.stock_location_address a SET country_code = body->>'country', updated_at = now()
            WHERE a.id = location_address_id AND a.deleted_at IS NULL;
        END IF;
    END IF;
    IF body ? 'address' THEN
        IF jsonb_typeof(body->'address') <> 'object' THEN PERFORM shop.reject(400); END IF;
        SELECT jsonb_strip_nulls(to_jsonb(a) - ARRAY['id','created_at','updated_at','deleted_at']) INTO address_doc
        FROM public.stock_location_address a WHERE a.id = location_address_id AND a.deleted_at IS NULL;
        address_doc := COALESCE(address_doc, '{}') || (body->'address');
        IF NOT shop.catalog_location_address(address_doc) THEN PERFORM shop.reject(400); END IF;
        location_address_id := COALESCE(location_address_id, shop.uid('laddr_'));
        INSERT INTO public.stock_location_address AS a
            (id, address_1, address_2, company, city, country_code, phone, province, postal_code, metadata)
        VALUES (location_address_id, address_doc->>'address_1', address_doc->>'address_2',
            address_doc->>'company', address_doc->>'city', address_doc->>'country_code',
            address_doc->>'phone', address_doc->>'province', address_doc->>'postal_code', address_doc->'metadata')
        ON CONFLICT (id) DO UPDATE SET address_1 = EXCLUDED.address_1, address_2 = EXCLUDED.address_2,
            company = EXCLUDED.company, city = EXCLUDED.city, country_code = EXCLUDED.country_code,
            phone = EXCLUDED.phone, province = EXCLUDED.province, postal_code = EXCLUDED.postal_code,
            metadata = EXCLUDED.metadata, updated_at = now(), deleted_at = NULL;
        IF (body->'address') ? 'country_code' THEN
            location_data := location_data - 'location_country';
        END IF;
    END IF;

    IF rid = '' THEN
        INSERT INTO public.stock_location AS l (id, name, address_id, metadata)
        VALUES (shop.catalog_location_key(t, external_id), body->>'name', location_address_id, location_data)
        ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, address_id = EXCLUDED.address_id,
            metadata = EXCLUDED.metadata, created_at = now(), updated_at = now(), deleted_at = NULL
        WHERE l.deleted_at IS NOT NULL AND l.metadata->>'tenant' = t
        RETURNING l.* INTO site;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    ELSE
        UPDATE public.stock_location l SET name = COALESCE(body->>'name', l.name),
            address_id = location_address_id, metadata = location_data, updated_at = now()
        WHERE l.id = site.id RETURNING l.* INTO site;
    END IF;
    RETURN site;
END
$$;

CREATE FUNCTION shop.api_locations_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    item jsonb;
    docs jsonb := '[]';
    site public.stock_location;
    doc jsonb;
BEGIN
    IF jsonb_typeof(body) = 'array' THEN
        IF jsonb_array_length(body) NOT BETWEEN 1 AND 100 THEN PERFORM shop.reject(400); END IF;
        FOR item IN SELECT value FROM jsonb_array_elements(body) LOOP
            IF jsonb_typeof(item) IS DISTINCT FROM 'object' OR item ? 'id' THEN PERFORM shop.reject(400); END IF;
            site := shop.catalog_location_save(t, '', item);
            docs := docs || jsonb_build_array(shop.catalog_location_document(site));
        END LOOP;
        RETURN jsonb_build_object('stock_locations', docs);
    END IF;
    site := shop.catalog_location_save(t, '', body);
    IF body ? 'id' THEN RETURN shop.api_locations_get(t, who, body->>'id', '', '', '{}'); END IF;
    doc := shop.catalog_location_document(site);
    RETURN jsonb_build_object('stock_location', doc);
END
$$;

CREATE FUNCTION shop.api_post_stock_locations_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    site public.stock_location;
BEGIN
    site := shop.catalog_location_save(t, rid, body);
    IF body ? 'id' THEN
        RETURN jsonb_build_object('location', shop.catalog_location_document(site) - ARRAY['address','metadata']);
    END IF;
    RETURN shop.api_locations_get(t, who, rid, '', '', '{}');
END
$$;

CREATE FUNCTION shop.api_delete_stock_locations_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    site public.stock_location;
    set_external_id text;
BEGIN
    site := shop.catalog_location_lock(t, rid);
    IF site.id = 'loc_' || t OR EXISTS (SELECT FROM public.inventory_level i
        WHERE i.location_id = site.id AND i.deleted_at IS NULL)
        OR EXISTS (SELECT FROM public.fulfillment f WHERE f.location_id = site.id AND f.deleted_at IS NULL)
        OR EXISTS (SELECT FROM public.store s WHERE s.default_location_id = site.id AND s.deleted_at IS NULL)
    THEN PERFORM shop.reject(409); END IF;

    UPDATE public.stock_location l SET deleted_at = now(), updated_at = now() WHERE l.id = site.id;
    UPDATE public.stock_location_address a SET deleted_at = now(), updated_at = now()
    WHERE a.id = site.address_id AND a.deleted_at IS NULL;
    FOR set_external_id IN
        SELECT f.metadata->>'external_id'
        FROM public.location_fulfillment_set s
        JOIN public.fulfillment_set f ON f.id = s.fulfillment_set_id
        WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL
            AND f.metadata->>'tenant' = t AND f.metadata->>'location_id' = site.id AND f.deleted_at IS NULL
        ORDER BY f.id FOR UPDATE OF f
    LOOP
        PERFORM shop.api_delete_fulfillment_sets_one(t, who, set_external_id, '', '', '{}');
    END LOOP;
    UPDATE public.location_fulfillment_set s SET deleted_at = now(), updated_at = now()
    WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL;
    UPDATE public.location_fulfillment_provider s SET deleted_at = now(), updated_at = now()
    WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL;
    UPDATE public.sales_channel_stock_location s SET deleted_at = now(), updated_at = now()
    WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL;
    RETURN jsonb_build_object('id', rid, 'object', 'stock_location', 'deleted', true);
END
$$;

CREATE FUNCTION shop.catalog_location_delta(body jsonb) RETURNS text[]
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    additions jsonb := COALESCE(body->'add', '[]');
    removals jsonb := COALESCE(body->'remove', '[]');
    value jsonb;
    member text;
    all_members text[] := ARRAY[]::text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR jsonb_typeof(additions) <> 'array' OR jsonb_typeof(removals) <> 'array'
    THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['add','remove'] <> '{}' OR jsonb_array_length(additions) > 64
        OR jsonb_array_length(removals) > 64 OR additions || removals = '[]'
    THEN PERFORM shop.reject(400); END IF;
    FOR value IN SELECT a.value FROM jsonb_array_elements(additions || removals) a LOOP
        member := value #>> '{}';
        IF jsonb_typeof(value) <> 'string' OR member !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
            OR member = ANY(all_members) THEN PERFORM shop.reject(400); END IF;
        all_members := array_append(all_members, member);
    END LOOP;
    RETURN all_members;
END
$$;

CREATE FUNCTION shop.api_fulfillmentcfg_location_providers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    site public.stock_location;
    members text[];
    query jsonb := COALESCE(NULLIF(current_setting('shop.query', true), '')::jsonb, '{}');
BEGIN
    IF query <> '{}' AND query <> '{"fields":"id,*fulfillment_providers"}' THEN PERFORM shop.reject(404); END IF;
    members := shop.catalog_location_delta(body);
    site := shop.catalog_location_lock(t, rid);
    -- The fulfillment provider registry is shared, and link rows are scoped to the owned location.
    IF EXISTS (SELECT FROM unnest(members) a(id)
        WHERE NOT EXISTS (SELECT FROM public.fulfillment_provider p WHERE p.id = a.id AND p.deleted_at IS NULL))
    THEN PERFORM shop.reject(404); END IF;
    UPDATE public.location_fulfillment_provider s SET deleted_at = now(), updated_at = now()
    WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL
        AND s.fulfillment_provider_id IN (SELECT jsonb_array_elements_text(body->'remove'));
    INSERT INTO public.location_fulfillment_provider AS s (stock_location_id, fulfillment_provider_id, id)
    SELECT site.id, a.id, shop.uid('locfp_') FROM jsonb_array_elements_text(body->'add') a(id)
    ON CONFLICT (stock_location_id, fulfillment_provider_id) DO UPDATE
        SET deleted_at = NULL, updated_at = now() WHERE s.deleted_at IS NOT NULL;
    IF (SELECT count(*) FROM public.location_fulfillment_provider s
        WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL) > 64
    THEN PERFORM shop.reject(400); END IF;
    IF query ? 'fields' THEN
        RETURN jsonb_build_object('stock_location', jsonb_build_object(
            'id', rid, 'fulfillment_providers', shop.catalog_location_providers(site.id)));
    END IF;
    RETURN jsonb_build_object('stock_location', shop.catalog_location_graph(t, site));
END
$$;

CREATE FUNCTION shop.api_fulfillmentcfg_location_channels(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    site public.stock_location;
    members text[];
    live_members integer;
    query jsonb := COALESCE(NULLIF(current_setting('shop.query', true), '')::jsonb, '{}');
BEGIN
    IF query <> '{}' AND query <> '{"fields":"*sales_channels"}' THEN PERFORM shop.reject(400); END IF;
    members := shop.catalog_location_delta(body);
    site := shop.catalog_location_lock(t, rid);
    PERFORM c.id FROM public.sales_channel c
    WHERE c.id IN (SELECT shop.pid(t, a.id) FROM unnest(members) a(id))
        AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL ORDER BY c.id FOR UPDATE;
    GET DIAGNOSTICS live_members = ROW_COUNT;
    IF live_members <> cardinality(members) THEN PERFORM shop.reject(404); END IF;

    UPDATE public.sales_channel_stock_location s SET deleted_at = now(), updated_at = now()
    WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL
        AND s.sales_channel_id IN (SELECT shop.pid(t, a.id) FROM jsonb_array_elements_text(body->'remove') a(id));
    INSERT INTO public.sales_channel_stock_location AS s (stock_location_id, sales_channel_id, id)
    SELECT site.id, shop.pid(t, a.id), shop.uid('scloc_') FROM jsonb_array_elements_text(body->'add') a(id)
    ON CONFLICT (sales_channel_id, stock_location_id) DO UPDATE
        SET deleted_at = NULL, updated_at = now() WHERE s.deleted_at IS NOT NULL;
    IF (SELECT count(*) FROM public.sales_channel_stock_location s
        JOIN public.sales_channel c ON c.id = s.sales_channel_id
            AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
        WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL) > 64
    THEN PERFORM shop.reject(400); END IF;
    RETURN jsonb_build_object('stock_location', shop.catalog_location_graph(t, site));
END
$$;

CREATE FUNCTION shop.api_fulfillmentcfg_location_sets(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    site public.stock_location;
    site_country text;
    set_id text := shop.uid('fset_');
    query jsonb := COALESCE(NULLIF(current_setting('shop.query', true), '')::jsonb, '{}');
BEGIN
    IF query <> '{}' AND query NOT IN ('{"fields":"*fulfillment_sets"}', '{"fields":"id,*fulfillment_sets"}') THEN PERFORM shop.reject(400); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['name','type'] <> '{}'
        OR jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR body->>'name' !~ '[^[:space:]]' OR octet_length(body->>'name') > 512
        OR NOT COALESCE(body->>'type' IN ('shipping','pickup','return'), false)
    THEN PERFORM shop.reject(400); END IF;
    site := shop.catalog_location_lock(t, rid);
    site_country := shop.catalog_location_document(site)->>'country';
    IF site_country IS NULL THEN PERFORM shop.reject(400); END IF;
    IF (SELECT count(*) FROM public.location_fulfillment_set s
        JOIN public.fulfillment_set f ON f.id = s.fulfillment_set_id
            AND f.deleted_at IS NULL AND f.metadata->>'tenant' = t
        WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL) >= 32
    THEN PERFORM shop.reject(400); END IF;
    IF EXISTS (SELECT FROM public.location_fulfillment_set s
        JOIN public.fulfillment_set f ON f.id = s.fulfillment_set_id
            AND f.deleted_at IS NULL AND f.metadata->>'tenant' = t
        WHERE s.stock_location_id = site.id AND s.deleted_at IS NULL
            AND COALESCE(f.metadata->>'name', f.name) = body->>'name')
    THEN PERFORM shop.reject(409); END IF;

    -- Medusa requires a globally unique physical name. The API label is unique per location.
    INSERT INTO public.fulfillment_set (id, name, type, metadata)
    VALUES (shop.pid(t, set_id), shop.pid(t, set_id) || ':' || (body->>'name'), body->>'type',
        jsonb_build_object('tenant', t, 'external_id', set_id, 'name', body->>'name',
            'country', site_country, 'location_id', site.id));
    INSERT INTO public.location_fulfillment_set (stock_location_id, fulfillment_set_id, id)
    VALUES (site.id, shop.pid(t, set_id), shop.uid('locfs_'));
    RETURN jsonb_build_object('stock_location', shop.catalog_location_graph(t, site));
END
$$;

GRANT SELECT, INSERT ON public.stock_location, public.stock_location_address,
    public.location_fulfillment_set, public.location_fulfillment_provider,
    public.sales_channel_stock_location, public.fulfillment_set TO shop;
GRANT SELECT ON public.fulfillment_provider, public.sales_channel, public.store TO shop;
GRANT UPDATE (name, address_id, metadata, created_at, updated_at, deleted_at) ON public.stock_location TO shop;
GRANT UPDATE (address_1, address_2, company, city, country_code, phone, province,
    postal_code, metadata, updated_at, deleted_at) ON public.stock_location_address TO shop;
GRANT UPDATE (updated_at, deleted_at) ON public.location_fulfillment_set, public.fulfillment_set,
    public.location_fulfillment_provider, public.sales_channel_stock_location TO shop;
