-- Medusa's unique layout indexes are keyed by zone. Qualify the stored zone
-- even for the demo tenant so Medusa's unqualified rows remain independent.
CREATE FUNCTION shop.shipping_layout_prefix(t text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT 'shop:' || length(t)::text || ':' || t || ':'
$$;

CREATE FUNCTION shop.shipping_layout_record(row_data public.layout_configuration, zone text)
RETURNS jsonb LANGUAGE sql STABLE STRICT SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', row_data.id, 'zone', zone, 'user_id', row_data.user_id,
        'is_system_default', row_data.is_system_default,
        'configuration', row_data.configuration - '_shop_scope',
        'created_at', row_data.created_at, 'updated_at', row_data.updated_at)
$$;

CREATE FUNCTION shop.shipping_layout_validate_id(zone text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF zone IS NULL OR zone COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}\Z' THEN
        PERFORM shop.reject(400);
    END IF;
END
$$;

CREATE FUNCTION shop.shipping_listing_number(value jsonb, fallback integer, maximum integer)
RETURNS integer LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE raw text;
BEGIN
    IF value IS NULL THEN RETURN fallback; END IF;
    raw := value #>> '{}';
    IF jsonb_typeof(value) <> 'string' OR raw IS NULL OR raw COLLATE "C" !~ '^[0-9]{1,7}\Z' THEN
        PERFORM shop.reject(400);
    END IF;
    IF raw::integer > maximum THEN PERFORM shop.reject(400); END IF;
    RETURN raw::integer;
END
$$;

CREATE FUNCTION shop.api_layoutconfig_configurations(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    prefix text := shop.shipping_layout_prefix(t);
    page_size integer;
    page_start integer;
    key text;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['id', 'zone', 'user_id', 'is_system_default', 'limit', 'offset'] <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    FOREACH key IN ARRAY ARRAY['id', 'zone', 'user_id'] LOOP
        IF body ? key THEN
            IF jsonb_typeof(body->key) <> 'string' THEN PERFORM shop.reject(400); END IF;
            PERFORM shop.shipping_layout_validate_id(body->>key);
        END IF;
    END LOOP;
    IF body ? 'is_system_default' AND (jsonb_typeof(body->'is_system_default') <> 'string'
        OR body->>'is_system_default' NOT IN ('true', 'false')) THEN
        PERFORM shop.reject(400);
    END IF;
    page_size := shop.shipping_listing_number(body->'limit', 20, 100);
    page_start := shop.shipping_listing_number(body->'offset', 0, 10000);

    WITH visible AS (
        SELECT c.zone, c.id, shop.shipping_layout_record(c, substr(c.zone, length(prefix) + 1)) AS doc
        FROM public.layout_configuration c
        WHERE starts_with(c.zone, prefix) AND c.deleted_at IS NULL
          AND ((c.is_system_default AND c.user_id IS NULL) OR (NOT c.is_system_default AND c.user_id = who))
          AND (NOT body ? 'id' OR c.id = body->>'id')
          AND (NOT body ? 'zone' OR c.zone = prefix || (body->>'zone'))
          AND (NOT body ? 'user_id' OR c.user_id = body->>'user_id')
          AND (NOT body ? 'is_system_default' OR c.is_system_default::text = body->>'is_system_default')
    ), listed AS (
        SELECT * FROM visible ORDER BY zone, id LIMIT page_size OFFSET page_start
    )
    SELECT jsonb_build_object('layout_configurations',
        coalesce((SELECT jsonb_agg(doc ORDER BY zone, id) FROM listed), '[]'),
        'count', (SELECT count(*) FROM visible), 'limit', page_size, 'offset', page_start) INTO result;
    RETURN result;
END
$$;

CREATE FUNCTION shop.api_layoutconfig_id_configuration(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    stored_zone text := shop.shipping_layout_prefix(t) || rid;
    result jsonb;
BEGIN
    PERFORM shop.shipping_layout_validate_id(rid);
    SELECT jsonb_build_object('personal_configuration',
        CASE WHEN personal.id IS NOT NULL THEN shop.shipping_layout_record(personal, rid) END,
        'default_configuration',
        CASE WHEN shared.id IS NOT NULL THEN shop.shipping_layout_record(shared, rid) END,
        'active_scope', CASE WHEN personal.id IS NOT NULL AND
            personal.configuration->>'_shop_scope' IS DISTINCT FROM 'default'
            THEN 'personal' ELSE 'default' END) INTO result
    FROM (SELECT stored_zone AS zone) requested
    LEFT JOIN public.layout_configuration personal
        ON personal.zone = requested.zone AND personal.user_id = who
        AND NOT personal.is_system_default AND personal.deleted_at IS NULL
    LEFT JOIN public.layout_configuration shared
        ON shared.zone = requested.zone AND shared.user_id IS NULL
        AND shared.is_system_default AND shared.deleted_at IS NULL;
    RETURN result;
END
$$;

CREATE FUNCTION shop.api_layoutconfig_id_configuration_set(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    stored_zone text := shop.shipping_layout_prefix(t) || rid;
    config jsonb := body->'configuration';
    widget text;
    item jsonb;
BEGIN
    PERFORM shop.shipping_layout_validate_id(rid);
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['is_default', 'configuration'] <> '{}'
       OR octet_length(body::text) > 16384
       OR (body ? 'is_default' AND jsonb_typeof(body->'is_default') <> 'boolean')
       OR jsonb_typeof(config) IS DISTINCT FROM 'object' OR config - 'widgets' <> '{}'
       OR jsonb_typeof(config->'widgets') IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    IF (SELECT count(*) FROM jsonb_object_keys(config->'widgets')) > 64 THEN
        PERFORM shop.reject(400);
    END IF;
    FOR widget, item IN SELECT key, value FROM jsonb_each(config->'widgets') LOOP
        IF widget COLLATE "C" !~ '^[a-z0-9][a-z0-9_.-]{0,63}\Z'
           OR jsonb_typeof(item) <> 'object' OR item - ARRAY['hidden', 'section', 'order'] <> '{}'
           OR (item ? 'hidden' AND jsonb_typeof(item->'hidden') <> 'boolean')
           OR (item ? 'section' AND (jsonb_typeof(item->'section') <> 'string'
               OR octet_length(item->>'section') NOT BETWEEN 1 AND 64))
           OR (item ? 'order' AND (jsonb_typeof(item->'order') <> 'number'
               OR item->>'order' COLLATE "C" !~ '^-?[0-9]{1,6}\Z')) THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;

    -- Serialize shared publication and personal changes for the tenant's zone.
    PERFORM pg_advisory_xact_lock(hashtextextended(stored_zone, 0));
    IF body->'is_default' = 'true'::jsonb THEN
        INSERT INTO public.layout_configuration (id, zone, is_system_default, configuration)
        VALUES (shop.uid('lcfg_'), stored_zone, true, config)
        ON CONFLICT (zone) WHERE is_system_default AND deleted_at IS NULL
        DO UPDATE SET configuration = excluded.configuration, updated_at = now();

        -- A publisher with a personal override now selects the default.
        UPDATE public.layout_configuration
        SET configuration = configuration || '{"_shop_scope":"default"}'::jsonb
        WHERE zone = stored_zone AND user_id = who AND NOT is_system_default AND deleted_at IS NULL;
    ELSE
        IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
        INSERT INTO public.layout_configuration (id, zone, user_id, configuration)
        VALUES (shop.uid('lcfg_'), stored_zone, who, config)
        ON CONFLICT (zone, user_id) WHERE deleted_at IS NULL
        DO UPDATE SET configuration = excluded.configuration, updated_at = now();
    END IF;
    RETURN shop.api_layoutconfig_id_configuration(t, who, rid, sub_id, third_id, '{}');
END
$$;

CREATE FUNCTION shop.api_layoutconfig_id_configuration_clear(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE stored_zone text := shop.shipping_layout_prefix(t) || rid;
BEGIN
    PERFORM shop.shipping_layout_validate_id(rid);
    PERFORM pg_advisory_xact_lock(hashtextextended(stored_zone, 0));
    UPDATE public.layout_configuration SET deleted_at = now(), updated_at = now()
    WHERE zone = stored_zone AND user_id = who AND NOT is_system_default AND deleted_at IS NULL;
    RETURN '{"success":true}';
END
$$;

GRANT SELECT, INSERT ON public.layout_configuration TO shop;
GRANT UPDATE (configuration, deleted_at, updated_at) ON public.layout_configuration TO shop;

CREATE FUNCTION shop.shipping_provider_name(provider_id text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE provider_id WHEN 'manual_manual' THEN 'Manual Fulfillment' ELSE provider_id END
$$;

CREATE FUNCTION shop.shipping_provider_filters(value jsonb, stock_location boolean) RETURNS text[]
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    ids text[] := ARRAY[]::text[];
    item jsonb;
    id text;
BEGIN
    IF value IS NULL THEN RETURN ids; END IF;
    IF jsonb_typeof(value) = 'string' THEN value := jsonb_build_array(value); END IF;
    IF jsonb_typeof(value) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(value) NOT BETWEEN 1 AND 16 THEN PERFORM shop.reject(400); END IF;
    FOR item IN SELECT jsonb_array_elements(value) LOOP
        IF jsonb_typeof(item) <> 'string' THEN PERFORM shop.reject(400); END IF;
        id := item #>> '{}';
        IF stock_location THEN
            IF id IN ('-', '_') OR id COLLATE "C" !~ '^[a-z0-9_-]{1,64}\Z' THEN
                PERFORM shop.reject(400);
            END IF;
        ELSE
            PERFORM shop.shipping_layout_validate_id(id);
        END IF;
        IF id = ANY(ids) THEN PERFORM shop.reject(400); END IF;
        ids := array_append(ids, id);
    END LOOP;
    RETURN ids;
END
$$;

CREATE FUNCTION shop.api_fulfillmentcfg_providers(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := string_to_array(coalesce(body->>'fields', 'id,is_enabled'), ',');
    ids text[];
    locations text[];
    search text := body->>'q';
    page_size integer;
    page_start integer;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR (body ? 'fields' AND jsonb_typeof(body->'fields') <> 'string')
       OR cardinality(fields) NOT BETWEEN 1 AND 4
       OR NOT fields <@ ARRAY['id','name','created_at','is_enabled']
       OR cardinality(fields) <> (SELECT count(DISTINCT f) FROM unnest(fields) f)
       OR body - ARRAY['fields', 'id', 'stock_location_id', 'is_enabled', 'q', 'limit', 'offset'] <> '{}'
       OR (body ? 'q' AND (jsonb_typeof(body->'q') <> 'string' OR search <> btrim(search)
           OR octet_length(search) NOT BETWEEN 1 AND 64 OR search COLLATE "C" ~ '[[:cntrl:]]'))
       OR (body ? 'is_enabled' AND (jsonb_typeof(body->'is_enabled') <> 'string'
           OR body->>'is_enabled' NOT IN ('true', 'false'))) THEN
        PERFORM shop.reject(400);
    END IF;
    ids := shop.shipping_provider_filters(body->'id', false);
    locations := shop.shipping_provider_filters(body->'stock_location_id', true);
    page_size := shop.shipping_listing_number(body->'limit', 50, 100);
    page_start := shop.shipping_listing_number(body->'offset', 0, 1000);

    WITH visible AS (
        SELECT p.id, jsonb_build_object('id', p.id, 'name', shop.shipping_provider_name(p.id),
            'created_at', p.created_at, 'is_enabled', p.is_enabled) AS doc
        FROM public.fulfillment_provider p
        WHERE p.deleted_at IS NULL
          AND (cardinality(ids) = 0 OR p.id = ANY(ids))
          AND (NOT body ? 'is_enabled' OR p.is_enabled::text = body->>'is_enabled')
          AND (search IS NULL OR strpos(lower(p.id || ' ' || shop.shipping_provider_name(p.id)), lower(search)) > 0)
          AND (cardinality(locations) = 0 OR EXISTS (
              SELECT FROM public.location_fulfillment_provider link
              JOIN public.stock_location location ON location.id = link.stock_location_id
              JOIN unnest(locations) asked(id) ON location.id = shop.pid(t, asked.id)
                  OR (location.id = 'loc_' || t AND location.id = asked.id AND t IN ('demo', 'second'))
              WHERE link.fulfillment_provider_id = p.id AND link.deleted_at IS NULL AND location.deleted_at IS NULL
                AND (location.metadata->>'tenant' = t OR
                    (location.metadata->>'tenant' IS NULL AND location.id = 'loc_' || t AND t IN ('demo', 'second')))
          ))
    ), listed AS (
        SELECT * FROM visible ORDER BY id LIMIT page_size OFFSET page_start
    )
    SELECT jsonb_build_object('fulfillment_providers', coalesce((SELECT jsonb_agg(shop.shipping_set_project(doc, fields) ORDER BY id) FROM listed), '[]'),
        'count', (SELECT count(*) FROM visible), 'limit', page_size, 'offset', page_start) INTO result;
    RETURN result;
END
$$;

CREATE FUNCTION shop.api_fulfillmentcfg_provider_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE options jsonb := '[]';
BEGIN
    PERFORM shop.shipping_layout_validate_id(rid);
    IF body IS DISTINCT FROM '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    IF NOT EXISTS (SELECT FROM public.fulfillment_provider WHERE id = rid AND deleted_at IS NULL) THEN
        PERFORM shop.reject(404);
    END IF;

    -- Provider options are a service declaration in Medusa, with no backing
    -- options table. The native dispatch service registers the manual provider.
    IF rid = 'manual_manual' THEN
        options := jsonb_build_array(jsonb_build_object('id', 'standard_manual_fulfillment',
            'label', 'Standard Shipping', 'description', 'Fulfilment recorded by hand, with no carrier integration.',
            'price_type', 'flat'));
    END IF;
    RETURN jsonb_build_object('fulfillment_options', options, 'count', jsonb_array_length(options),
        'limit', 64, 'offset', 0);
END
$$;

GRANT SELECT (id, is_enabled, created_at, deleted_at) ON public.fulfillment_provider TO shop;
GRANT SELECT (stock_location_id, fulfillment_provider_id, deleted_at) ON public.location_fulfillment_provider TO shop;
GRANT SELECT (id, metadata, deleted_at) ON public.stock_location TO shop;
