CREATE FUNCTION shop.shipping_external_id(t text, internal_id text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT CASE WHEN t = 'demo' THEN internal_id
        WHEN starts_with(internal_id, t || ':') THEN substr(internal_id, length(t) + 2)
    END;
$$;

CREATE FUNCTION shop.shipping_set_id(t text, external_id text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF external_id IS NULL OR external_id COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.pid(t, external_id);
END;
$$;

CREATE FUNCTION shop.shipping_set_check_object(body jsonb, allowed text[]) RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - allowed <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

CREATE FUNCTION shop.shipping_set_label(body jsonb) RETURNS text
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    label text := body->>'name';
BEGIN
    IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR label !~ '[^[:space:]]' OR octet_length(label) > 512 THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN label;
END;
$$;

CREATE FUNCTION shop.shipping_set_country(body jsonb, key text) RETURNS text
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    country text := body->>key;
BEGIN
    IF jsonb_typeof(body->key) IS DISTINCT FROM 'string' OR country COLLATE "C" !~ '^[a-z]{2}$' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN country;
END;
$$;

CREATE FUNCTION shop.shipping_zone_document(t text, z public.service_zone) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', shop.shipping_external_id(t, z.id),
        'name', coalesce(z.metadata->>'label', z.name),
        'fulfillment_set_id', coalesce(shop.shipping_external_id(t, z.fulfillment_set_id), z.fulfillment_set_id),
        'fulfillment_set', jsonb_build_object('id',
            coalesce(shop.shipping_external_id(t, z.fulfillment_set_id), z.fulfillment_set_id)),
        'created_at', z.created_at, 'updated_at', z.updated_at,
        'deleted_at', z.deleted_at,
        'metadata', nullif(z.metadata - ARRAY['label','country'], '{}'::jsonb),
        'geo_zones', coalesce((
            SELECT jsonb_agg(jsonb_build_object(
                'id', shop.shipping_external_id(t, g.id),
                'service_zone_id', shop.shipping_external_id(t, g.service_zone_id),
                'fulfillment_set_id', coalesce(shop.shipping_external_id(t, z.fulfillment_set_id), z.fulfillment_set_id),
                'type', g.type, 'country_code', g.country_code,
                'province_code', nullif(g.province_code, ''), 'city', nullif(g.city, ''),
                'postal_expression', g.postal_expression, 'metadata', g.metadata
            ) ORDER BY g.created_at, g.id)
            FROM public.geo_zone g WHERE g.service_zone_id = z.id AND g.deleted_at IS NULL
        ), '[]'::jsonb)
    );
$$;

CREATE FUNCTION shop.shipping_set_document(t text, s public.fulfillment_set) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', coalesce(s.metadata->>'external_id', shop.shipping_external_id(t, s.id)), 'name', coalesce(s.metadata->>'label', s.metadata->>'name', s.name),
        'type', s.type, 'created_at', s.created_at, 'updated_at', s.updated_at,
        'metadata', nullif(s.metadata - ARRAY['tenant','label','name','country','external_id','location_id'], '{}'::jsonb),
        'service_zones', coalesce((
            SELECT jsonb_agg(shop.shipping_zone_document(t, z) ORDER BY z.created_at, z.id)
            FROM public.service_zone z WHERE z.fulfillment_set_id = s.id AND z.deleted_at IS NULL
        ), '[]'::jsonb)
    );
$$;

CREATE FUNCTION shop.shipping_warehouse_document(t text, s public.fulfillment_set) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', coalesce(s.metadata->>'external_id', shop.shipping_external_id(t, s.id)), 'name', coalesce(s.metadata->>'label', s.metadata->>'name', s.name),
        'country', s.metadata->>'country', 'created_at', s.created_at, 'updated_at', s.updated_at
    );
$$;

CREATE FUNCTION shop.shipping_set_fields(query jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    token text;
    requested text[] := ARRAY[]::text[];
BEGIN
    IF NOT coalesce(query ? 'fields', false) THEN RETURN NULL; END IF;
    IF jsonb_typeof(query->'fields') IS DISTINCT FROM 'string'
        OR octet_length(query->>'fields') > 512 THEN
        PERFORM shop.reject(400);
    END IF;
    FOREACH token IN ARRAY string_to_array(query->>'fields', ',')
    LOOP
        IF token <> '*' THEN token := ltrim(token, '*'); END IF;
        IF token NOT IN ('*','id','name','type','country','fulfillment_set_id','fulfillment_set',
            'deleted_at','created_at','updated_at',
            'metadata','service_zones','geo_zones') OR token = ANY(requested) THEN
            PERFORM shop.reject(400);
        END IF;
        requested := array_append(requested, token);
    END LOOP;
    IF cardinality(requested) = 0 THEN PERFORM shop.reject(400); END IF;
    IF '*' = ANY(requested) THEN RETURN NULL; END IF;
    RETURN requested;
END;
$$;

CREATE FUNCTION shop.shipping_set_project(doc jsonb, fields text[]) RETURNS jsonb
LANGUAGE sql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT CASE WHEN fields IS NULL THEN doc ELSE
        coalesce((SELECT jsonb_object_agg(key, value) FROM jsonb_each(doc) WHERE key = ANY(fields)), '{}'::jsonb)
    END;
$$;

CREATE FUNCTION shop.shipping_set_current_fields() RETURNS text[]
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_set_fields(nullif(current_setting('shop.query', true), '')::jsonb);
$$;

CREATE FUNCTION shop.shipping_set_response(t text, s public.fulfillment_set, fields text[]) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    -- A country alone does not make a warehouse: the stock-location association route files the
    -- location country onto a plain fulfillment set, and only that route writes location_id.
    SELECT CASE WHEN s.metadata ? 'country' AND NOT s.metadata ? 'location_id'
        THEN jsonb_build_object('warehouse', shop.shipping_set_project(shop.shipping_warehouse_document(t, s), fields))
        ELSE jsonb_build_object('fulfillment_set', shop.shipping_set_project(shop.shipping_set_document(t, s), fields))
    END;
$$;

CREATE FUNCTION shop.api_get_fulfillment_sets(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := shop.shipping_set_fields(body);
    result jsonb;
BEGIN
    SELECT jsonb_build_object(
        'warehouses', coalesce(jsonb_agg(
            shop.shipping_set_project(shop.shipping_warehouse_document(t, s), fields) ORDER BY s.id)
            FILTER (WHERE s.metadata ? 'country'), '[]'::jsonb),
        'fulfillment_sets', coalesce(jsonb_agg(
            shop.shipping_set_project(shop.shipping_set_document(t, s), fields) ORDER BY s.id), '[]'::jsonb)
    ) INTO result
    FROM public.fulfillment_set s
    WHERE s.metadata->>'tenant' = t AND s.deleted_at IS NULL
      AND coalesce(s.metadata->>'external_id', shop.shipping_external_id(t, s.id)) COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$';
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_get_fulfillment_sets_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    found_set public.fulfillment_set;
BEGIN
    SELECT s.* INTO found_set FROM public.fulfillment_set s
    WHERE s.id = shop.shipping_set_id(t, rid)
        AND s.metadata->>'tenant' = t AND s.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN shop.shipping_set_response(t, found_set, shop.shipping_set_fields(body));
END;
$$;

CREATE FUNCTION shop.shipping_set_write(t text, rid text, body jsonb, creating boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    current_set public.fulfillment_set;
    found_id text;
    label text;
    country text;
    kind text;
BEGIN
    PERFORM shop.shipping_set_check_object(body, ARRAY['id','name','type','country']);
    IF body ? 'id' AND jsonb_typeof(body->'id') IS DISTINCT FROM 'string' THEN PERFORM shop.reject(400); END IF;

    IF creating THEN
        found_id := shop.shipping_set_id(t, coalesce(body->>'id', shop.uid('fset_')));
    ELSE
        found_id := shop.shipping_set_id(t, rid);
        SELECT s.* INTO current_set FROM public.fulfillment_set s
        WHERE s.id = found_id
            AND s.metadata->>'tenant' = t AND s.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF body ? 'id' AND body->>'id' <> rid THEN PERFORM shop.reject(400); END IF;
    END IF;

    IF body ? 'country' OR current_set.metadata ? 'country' THEN
        IF NOT (body ?& ARRAY['id','name','country']) OR body ? 'type' THEN PERFORM shop.reject(400); END IF;
        country := shop.shipping_set_country(body, 'country');
    END IF;
    IF creating OR body ? 'name' THEN label := shop.shipping_set_label(body); END IF;
    IF body ? 'type' THEN
        kind := body->>'type';
        IF kind IS NULL OR kind NOT IN ('shipping','pickup','return') THEN PERFORM shop.reject(400); END IF;
    ELSIF creating AND country IS NULL THEN
        PERFORM shop.reject(400);
    END IF;

    -- Medusa's live name indexes are global. Prefix names by their internal ID
    -- so unrelated tenants and sets may keep the same externally visible label.
    IF creating THEN
        INSERT INTO public.fulfillment_set (id, name, type, metadata)
        VALUES (found_id, found_id || ':' || label, coalesce(kind, 'shipping'),
            jsonb_strip_nulls(jsonb_build_object('tenant', t, 'label', label, 'country', country)))
        ON CONFLICT (id) DO UPDATE
        SET name = EXCLUDED.name, type = EXCLUDED.type, metadata = EXCLUDED.metadata,
            created_at = now(), updated_at = now(), deleted_at = NULL
        WHERE fulfillment_set.deleted_at IS NOT NULL AND fulfillment_set.metadata->>'tenant' = t
        RETURNING * INTO current_set;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    ELSE
        UPDATE public.fulfillment_set s
        SET name = coalesce(found_id || ':' || label, s.name), type = coalesce(kind, s.type),
            metadata = s.metadata || jsonb_strip_nulls(jsonb_build_object('label', label, 'country', country)),
            updated_at = now()
        WHERE s.id = found_id RETURNING * INTO current_set;
    END IF;
    RETURN shop.shipping_set_response(t, current_set, shop.shipping_set_current_fields());
END;
$$;

CREATE FUNCTION shop.api_post_fulfillment_sets(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_set_write(t, rid, body, true);
$$;

CREATE FUNCTION shop.api_post_fulfillment_sets_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_set_write(t, rid, body, false);
$$;

CREATE FUNCTION shop.shipping_zone_parent(t text, rid text) RETURNS public.fulfillment_set
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    found_set public.fulfillment_set;
BEGIN
    SELECT s.* INTO found_set FROM public.fulfillment_set s
    WHERE s.id = shop.shipping_set_id(t, rid)
        AND s.metadata->>'tenant' = t AND s.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN found_set;
END;
$$;

CREATE FUNCTION shop.shipping_zone_response(t text, z public.service_zone, fields text[]) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('service_zone', shop.shipping_set_project(
        CASE WHEN z.metadata ? 'country' THEN jsonb_build_object(
            'fulfillment_set_id', coalesce(shop.shipping_external_id(t, z.fulfillment_set_id), z.fulfillment_set_id),
            'id', shop.shipping_external_id(t, z.id), 'name', coalesce(z.metadata->>'label', z.name),
            'country', z.metadata->>'country')
        ELSE shop.shipping_zone_document(t, z)
        END, fields));
$$;

CREATE FUNCTION shop.api_get_fulfillment_sets_id_service_zones_zone(
    t text, who text, rid text, sub_id text, third_id text, body jsonb
) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    set_id text := shop.shipping_set_id(t, rid);
    zone_id text := shop.shipping_set_id(t, sub_id);
    found_zone public.service_zone;
BEGIN
    SELECT z.* INTO found_zone FROM public.service_zone z
    JOIN public.fulfillment_set s ON s.id = z.fulfillment_set_id
    WHERE s.id = set_id
        AND s.metadata->>'tenant' = t AND s.deleted_at IS NULL
        AND z.id = zone_id AND z.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN shop.shipping_zone_response(t, found_zone, shop.shipping_set_fields(body));
END;
$$;

CREATE FUNCTION shop.shipping_zone_cover(t text, zone_id text, coverage jsonb, creating boolean)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    item jsonb;
    geo_id text;
    kept text[] := ARRAY[]::text[];
    kind text;
    country text;
    province text;
    city_name text;
    postal jsonb;
    meta jsonb;
BEGIN
    IF jsonb_typeof(coverage) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(coverage) > 64 THEN PERFORM shop.reject(400); END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(coverage)
    LOOP
        IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
        kind := item->>'type';
        IF kind IS NULL OR kind NOT IN ('country','province','city','zip') THEN PERFORM shop.reject(400); END IF;
        country := shop.shipping_set_country(item, 'country_code');
        province := NULL;
        city_name := NULL;
        postal := NULL;
        meta := NULLIF(item->'metadata', 'null'::jsonb);
        IF meta IS NOT NULL AND (jsonb_typeof(meta) <> 'object' OR octet_length(meta::text) > 4096) THEN
            PERFORM shop.reject(400);
        END IF;
        IF kind <> 'country' THEN
            province := item->>'province_code';
            IF jsonb_typeof(item->'province_code') IS DISTINCT FROM 'string' OR octet_length(province) > 64 THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
        IF kind IN ('city', 'zip') THEN
            city_name := item->>'city';
            IF jsonb_typeof(item->'city') IS DISTINCT FROM 'string' OR octet_length(city_name) > 256 THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
        IF kind = 'zip' THEN
            postal := item->'postal_expression';
            IF jsonb_typeof(postal) IS DISTINCT FROM 'object' OR octet_length(postal::text) > 2048 THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;

        IF item ? 'id' AND NOT creating THEN
            IF jsonb_typeof(item->'id') IS DISTINCT FROM 'string' THEN PERFORM shop.reject(400); END IF;
            geo_id := shop.shipping_set_id(t, item->>'id');
            IF geo_id = ANY(kept) THEN PERFORM shop.reject(400); END IF;
            UPDATE public.geo_zone g SET type = kind, country_code = country,
                province_code = province, city = city_name, postal_expression = postal,
                metadata = meta, updated_at = now()
            WHERE g.id = geo_id AND g.service_zone_id = zone_id AND g.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        ELSE
            geo_id := shop.pid(t, shop.uid('geo_'));
            INSERT INTO public.geo_zone (id, service_zone_id, type, country_code, province_code, city, postal_expression, metadata)
            VALUES (geo_id, zone_id, kind, country, province, city_name, postal, meta);
        END IF;
        kept := array_append(kept, geo_id);
    END LOOP;
    UPDATE public.geo_zone g SET deleted_at = now(), updated_at = now()
    WHERE g.service_zone_id = zone_id AND g.deleted_at IS NULL AND NOT (g.id = ANY(kept));
END;
$$;

CREATE FUNCTION shop.shipping_zone_write(t text, rid text, sub_id text, body jsonb, creating boolean) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent_set public.fulfillment_set;
    current_zone public.service_zone;
    zone_id text;
    label text;
    country text;
    coverage jsonb;
BEGIN
    PERFORM shop.shipping_set_check_object(body, ARRAY['id','name','country','geo_zones']);
    IF body ? 'id' AND jsonb_typeof(body->'id') IS DISTINCT FROM 'string' THEN PERFORM shop.reject(400); END IF;
    parent_set := shop.shipping_zone_parent(t, rid);
    IF creating THEN
        zone_id := shop.shipping_set_id(t, coalesce(body->>'id', shop.uid('fzone_')));
        IF (SELECT count(*) FROM public.service_zone z
            WHERE z.fulfillment_set_id = parent_set.id AND z.deleted_at IS NULL) >= 32 THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        zone_id := shop.shipping_set_id(t, sub_id);
        IF body ? 'id' AND body->>'id' <> sub_id THEN PERFORM shop.reject(400); END IF;
        SELECT z.* INTO current_zone FROM public.service_zone z
        WHERE z.id = zone_id AND z.fulfillment_set_id = parent_set.id AND z.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;

    IF body ? 'country' OR current_zone.metadata ? 'country' THEN
        IF NOT (body ?& ARRAY['id','name','country']) OR body ? 'geo_zones' THEN PERFORM shop.reject(400); END IF;
        country := shop.shipping_set_country(body, 'country');
        coverage := jsonb_build_array(jsonb_build_object('type', 'country', 'country_code', country));
    ELSE
        coverage := coalesce(body->'geo_zones', '[]'::jsonb);
    END IF;
    IF creating OR body ? 'name' THEN label := shop.shipping_set_label(body); END IF;

    IF creating THEN
        INSERT INTO public.service_zone (id, name, fulfillment_set_id, metadata)
        VALUES (zone_id, zone_id || ':' || label, parent_set.id,
            jsonb_strip_nulls(jsonb_build_object('label', label, 'country', country)))
        ON CONFLICT (id) DO UPDATE
        SET name = EXCLUDED.name, fulfillment_set_id = EXCLUDED.fulfillment_set_id, metadata = EXCLUDED.metadata,
            created_at = now(), updated_at = now(), deleted_at = NULL
        WHERE service_zone.deleted_at IS NOT NULL AND EXISTS (
            SELECT 1 FROM public.fulfillment_set s
            WHERE s.id = service_zone.fulfillment_set_id AND s.metadata->>'tenant' = t
        )
        RETURNING * INTO current_zone;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    ELSE
        UPDATE public.service_zone z SET name = coalesce(zone_id || ':' || label, z.name),
            metadata = coalesce(z.metadata, '{}'::jsonb) ||
                jsonb_strip_nulls(jsonb_build_object('label', label, 'country', country)),
            updated_at = now()
        WHERE z.id = zone_id RETURNING * INTO current_zone;
    END IF;
    PERFORM shop.shipping_zone_cover(t, zone_id, coverage, creating);
    IF current_zone.metadata ? 'country' THEN
        RETURN shop.shipping_zone_response(t, current_zone, shop.shipping_set_current_fields());
    END IF;
    RETURN jsonb_build_object('fulfillment_set',
        shop.shipping_set_project(shop.shipping_set_document(t, parent_set), shop.shipping_set_current_fields()));
END;
$$;

CREATE FUNCTION shop.api_zone_add(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_zone_write(t, rid, sub_id, body, true);
$$;

CREATE FUNCTION shop.api_zone_edit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.shipping_zone_write(t, rid, sub_id, body, false);
$$;

CREATE FUNCTION shop.shipping_zone_remove(t text, who text, zone_id text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    option_id text;
BEGIN
    FOR option_id IN
        SELECT shop.shipping_external_id(t, o.id) FROM public.shipping_option o
        WHERE o.service_zone_id = zone_id AND o.deleted_at IS NULL AND o.metadata->>'tenant' = t
        ORDER BY o.id FOR UPDATE
    LOOP
        PERFORM shop.api_delete_shipping_options_one(t, who, option_id, '', '', '{}'::jsonb);
    END LOOP;
    UPDATE public.geo_zone g SET deleted_at = now(), updated_at = now()
    WHERE g.service_zone_id = zone_id AND g.deleted_at IS NULL;
    UPDATE public.service_zone z SET deleted_at = now(), updated_at = now() WHERE z.id = zone_id;
END;
$$;

CREATE FUNCTION shop.api_zone_drop(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent_set public.fulfillment_set := shop.shipping_zone_parent(t, rid);
    found_zone public.service_zone;
    zone_id text := shop.shipping_set_id(t, sub_id);
    parent_doc jsonb;
BEGIN
    SELECT z.* INTO found_zone FROM public.service_zone z
    WHERE z.id = zone_id AND z.fulfillment_set_id = parent_set.id AND z.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF NOT coalesce(found_zone.metadata ? 'country', false) THEN
        parent_doc := shop.shipping_set_document(t, parent_set);
    END IF;
    PERFORM shop.shipping_zone_remove(t, who, zone_id);
    IF parent_doc IS NULL THEN RETURN jsonb_build_object('id', sub_id, 'deleted', true); END IF;
    RETURN jsonb_build_object('id', sub_id, 'object', 'service_zone', 'deleted', true, 'parent', parent_doc);
END;
$$;

CREATE FUNCTION shop.api_delete_fulfillment_sets_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent_set public.fulfillment_set := shop.shipping_zone_parent(t, rid);
    zone_id text;
BEGIN
    FOR zone_id IN
        SELECT z.id FROM public.service_zone z
        WHERE z.fulfillment_set_id = parent_set.id AND z.deleted_at IS NULL ORDER BY z.id FOR UPDATE
    LOOP
        PERFORM shop.shipping_zone_remove(t, who, zone_id);
    END LOOP;
    UPDATE public.location_fulfillment_set l SET deleted_at = now(), updated_at = now()
    WHERE l.fulfillment_set_id = parent_set.id AND l.deleted_at IS NULL;
    UPDATE public.fulfillment_set s SET deleted_at = now(), updated_at = now() WHERE s.id = parent_set.id;
    IF parent_set.metadata ? 'country' AND NOT parent_set.metadata ? 'location_id' THEN
        RETURN jsonb_build_object('warehouse', jsonb_build_object('id', rid, 'deleted', true));
    END IF;
    RETURN jsonb_build_object('id', rid, 'object', 'fulfillment_set', 'deleted', true);
END;
$$;

GRANT SELECT ON public.fulfillment_set, public.service_zone, public.geo_zone TO shop;
GRANT INSERT (id, name, type, metadata),
    UPDATE (name, type, metadata, created_at, updated_at, deleted_at) ON public.fulfillment_set TO shop;
GRANT INSERT (id, name, fulfillment_set_id, metadata),
    UPDATE (name, fulfillment_set_id, metadata, created_at, updated_at, deleted_at) ON public.service_zone TO shop;
GRANT INSERT (id, service_zone_id, type, country_code, province_code, city, postal_expression, metadata),
    UPDATE (type, country_code, province_code, city, postal_expression, metadata, updated_at, deleted_at)
    ON public.geo_zone TO shop;
GRANT SELECT (fulfillment_set_id, deleted_at),
    UPDATE (updated_at, deleted_at) ON public.location_fulfillment_set TO shop;
GRANT SELECT (id, service_zone_id, metadata, deleted_at) ON public.shipping_option TO shop;
