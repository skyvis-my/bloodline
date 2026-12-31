GRANT SELECT ON public.tax_provider, public.tax_region, public.tax_rate, public.tax_rate_rule TO shop;
GRANT INSERT (id, country_code, province_code, parent_id, provider_id, metadata, created_by),
    UPDATE (country_code, province_code, provider_id, metadata, updated_at), DELETE ON public.tax_region TO shop;
GRANT INSERT (id, tax_rate_id, reference, reference_id, metadata, created_by), DELETE ON public.tax_rate_rule TO shop;

-- Priced destinations use a reserved province key. Tenant tax regions scope the
-- country key while retaining the API country in metadata.
INSERT INTO public.tax_provider (id) VALUES ('tp_system') ON CONFLICT (id) DO NOTHING;
INSERT INTO public.tax_region (id, country_code, province_code, metadata)
VALUES ('home', 'us', 'bloodline:priced:demo:usd', '{"tenant":"demo","external_id":"home","kind":"priced","name":"Home","currency":"usd","rate":500}')
ON CONFLICT (id) DO NOTHING;

CREATE FUNCTION shop.pricing_zones_leaf(region public.tax_region, parent_external text, children jsonb) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', region.metadata->>'external_id', 'name', region.metadata->'name',
        'country', coalesce(region.metadata->>'country', region.country_code), 'currency', region.metadata->'currency',
        'rate', coalesce(region.metadata->'rate', '0'::jsonb),
        'created_at', region.created_at, 'updated_at', region.updated_at,
        'country_code', coalesce(region.metadata->>'country', region.country_code),
        'province_code', CASE WHEN region.metadata->>'kind' = 'priced' THEN NULL ELSE region.province_code END,
        'provider_id', region.provider_id, 'metadata', region.metadata->'document',
        'parent_id', parent_external, 'children', children);
$$;

CREATE FUNCTION shop.pricing_zones_doc(region public.tax_region) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.pricing_zones_leaf(region, parent.metadata->>'external_id',
        coalesce((
            SELECT jsonb_agg(
                shop.pricing_zones_leaf(child, region.metadata->>'external_id', '[]'::jsonb)
                ORDER BY child.province_code, child.metadata->>'external_id')
            FROM public.tax_region child
            WHERE child.parent_id = region.id AND child.deleted_at IS NULL
                AND child.metadata->>'tenant' = region.metadata->>'tenant'
        ), '[]'::jsonb))
    FROM (SELECT 1) dummy
    LEFT JOIN public.tax_region parent ON parent.id = region.parent_id AND parent.deleted_at IS NULL
        AND parent.metadata->>'tenant' = region.metadata->>'tenant';
$$;

-- Medusa filters and pages the editable tax-region registry. The priced-destination
-- rows stay hidden here, and a page reports the whole match count.
CREATE FUNCTION shop.api_zones_list(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    needle text := lower(coalesce(body->>'q', ''));
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF (jsonb_typeof(body) = 'object'
        AND body - ARRAY['q', 'id', 'country_code', 'province_code', 'parent_id', 'created_by',
            'limit', 'offset'] = '{}'
        AND (NOT body ? 'q' OR (jsonb_typeof(body->'q') = 'string' AND octet_length(body->>'q') BETWEEN 1 AND 64))
        AND (NOT body ? 'id' OR (jsonb_typeof(body->'id') = 'string'
            AND (body->>'id') COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'))
        AND (NOT body ? 'country_code' OR (jsonb_typeof(body->'country_code') = 'string'
            AND (body->>'country_code') COLLATE "C" ~ '^[A-Za-z]{2}$'))
        AND (NOT body ? 'province_code' OR (jsonb_typeof(body->'province_code') = 'string'
            AND (body->>'province_code') COLLATE "C" ~ '^[A-Za-z][A-Za-z0-9_-]{0,13}$'))
        AND (NOT body ? 'parent_id' OR (jsonb_typeof(body->'parent_id') = 'string'
            AND (body->>'parent_id') COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'))
        AND (NOT body ? 'created_by' OR (jsonb_typeof(body->'created_by') = 'string'
            AND octet_length(body->>'created_by') BETWEEN 1 AND 64))
        AND (NOT body ? 'limit' OR (jsonb_typeof(body->'limit') = 'string' AND (body->>'limit') COLLATE "C" ~ '^[0-9]{1,7}$'))
        AND (NOT body ? 'offset' OR (jsonb_typeof(body->'offset') = 'string' AND (body->>'offset') COLLATE "C" ~ '^[0-9]{1,7}$'))) IS NOT TRUE
    THEN PERFORM shop.reject(400); END IF;

    page_limit := coalesce((body->>'limit')::integer, 300);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 300 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;

    WITH matching AS MATERIALIZED (
        SELECT coalesce(r.metadata->>'country', r.country_code) AS country_key,
            CASE WHEN r.metadata->>'kind' <> 'priced' THEN r.province_code END AS province_key,
            r.metadata->>'external_id' AS external_key, shop.pricing_zones_doc(r) AS doc
        FROM public.tax_region r
        LEFT JOIN public.tax_region ancestor ON ancestor.id = r.parent_id AND ancestor.deleted_at IS NULL
            AND ancestor.metadata->>'tenant' = r.metadata->>'tenant'
        WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL AND r.metadata->>'kind' <> 'rate_country'
          AND (NOT body ? 'id' OR r.metadata->>'external_id' = body->>'id')
          AND (NOT body ? 'country_code' OR lower(coalesce(r.metadata->>'country', r.country_code))
              = lower((body->>'country_code') COLLATE "C"))
          AND (NOT body ? 'province_code' OR lower(coalesce(r.province_code, ''))
              = lower((body->>'province_code') COLLATE "C"))
          AND (NOT body ? 'parent_id' OR coalesce(ancestor.metadata->>'external_id', r.parent_id) = body->>'parent_id')
          AND (NOT body ? 'created_by' OR r.created_by = body->>'created_by')
          AND (needle = '' OR strpos(lower(coalesce(r.metadata->>'name', '')), needle) > 0
              OR strpos(lower(coalesce(r.metadata->>'country', r.country_code)), needle) > 0
              OR strpos(lower(coalesce(r.province_code, '')), needle) > 0)
    ), ranked AS (
        SELECT doc, row_number() OVER (ORDER BY country_key, province_key, external_key) AS position
        FROM matching
    ), page AS (
        SELECT doc, position FROM ranked WHERE position > page_offset AND position <= page_offset + page_limit
    )
    SELECT jsonb_build_object('zones', coalesce(jsonb_agg(doc ORDER BY position), '[]'::jsonb),
        'tax_regions', coalesce(jsonb_agg(doc ORDER BY position), '[]'::jsonb),
        'count', (SELECT count(*) FROM matching), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM page;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_zones_get(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE doc jsonb;
BEGIN
    SELECT shop.pricing_zones_doc(r) INTO doc
    FROM public.tax_region r
    WHERE r.id = shop.pid(t, rid) AND r.metadata->>'tenant' = t
        AND r.deleted_at IS NULL AND r.metadata->>'kind' <> 'rate_country';
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('zone', doc, 'tax_region', doc);
END;
$$;

CREATE FUNCTION shop.pricing_zones_priced(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    external_id text := body->>'id';
    country text := CASE WHEN rid = '' THEN body->>'country' ELSE lower(body->>'country' COLLATE "C") END;
    currency text := body->>'currency';
    label text := body->>'name';
    backing jsonb;
    priced_key text := 'bloodline:priced:' || t || ':' || currency;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['id','name','country','currency','rate'] <> '{}'::jsonb
        OR jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'country') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'currency') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'rate') IS DISTINCT FROM 'number'
        OR external_id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
        OR country COLLATE "C" !~ '^[a-z]{2}$'
        OR currency COLLATE "C" !~ '^[a-z]{3}$'
        OR label !~ '[^[:space:]]' OR octet_length(label) > 512
        OR body->>'rate' !~ '^(0|[1-9][0-9]{0,3}|10000)$'
        OR (rid <> '' AND rid <> external_id) THEN
        PERFORM shop.reject(400);
    END IF;

    backing := jsonb_build_object('tenant', t, 'external_id', external_id, 'kind', 'priced',
        'name', label, 'currency', currency, 'rate', body->'rate');
    IF rid = '' THEN
        INSERT INTO public.tax_region (id, country_code, province_code, metadata, created_by)
        VALUES (shop.pid(t, external_id), country, priced_key, backing, who);
    ELSE
        UPDATE public.tax_region r SET country_code = country, province_code = priced_key,
            metadata = backing, updated_at = now()
        WHERE r.id = shop.pid(t, rid) AND r.metadata->>'tenant' = t
            AND r.metadata->>'kind' = 'priced' AND r.deleted_at IS NULL;
        IF NOT FOUND THEN
            PERFORM shop.api_zones_get(t, who, rid, '', '', '{}');
            PERFORM shop.reject(400);
        END IF;
    END IF;
    RETURN shop.api_zones_get(t, who, external_id, '', '', '{}');
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(409);
    RETURN NULL;
END;
$$;

CREATE FUNCTION shop.api_zones_create(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    external_id text := shop.uid('txreg_');
    country text := lower(btrim(body->>'country_code') COLLATE "C");
    province text := lower(btrim(nullif(body->>'province_code', '')) COLLATE "C");
    provider text := btrim(nullif(body->>'provider_id', ''));
    parent_external text := btrim(nullif(body->>'parent_id', ''));
    parent_physical text;
    document jsonb := nullif(body->'metadata', 'null'::jsonb);
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:tax:' || t, 0));
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body ?| ARRAY['id','name','country','currency','rate'] THEN
        RETURN shop.pricing_zones_priced(t, who, '', body);
    END IF;
    IF body - ARRAY['country_code','province_code','provider_id','parent_id','metadata'] <> '{}'::jsonb
        OR jsonb_typeof(body->'country_code') IS DISTINCT FROM 'string'
        OR country COLLATE "C" !~ '^[a-z]{2}$'
        OR (province IS NOT NULL AND
            (jsonb_typeof(body->'province_code') <> 'string' OR province COLLATE "C" !~ '^[a-z][a-z0-9_-]{0,13}$'))
        OR (provider IS NOT NULL AND
            (jsonb_typeof(body->'provider_id') <> 'string' OR provider COLLATE "C" !~ '^[a-z][a-z0-9_-]{0,63}$'))
        OR (parent_external IS NOT NULL AND
            (jsonb_typeof(body->'parent_id') <> 'string' OR char_length(parent_external) NOT BETWEEN 1 AND 64))
        OR (document IS NOT NULL AND
            (jsonb_typeof(document) <> 'object' OR octet_length(document::text) > 1024))
        OR (province IS NULL AND provider IS NULL)
        OR (parent_external IS NOT NULL AND (provider IS NOT NULL OR province IS NULL)) THEN
        PERFORM shop.reject(400);
    END IF;
    IF provider IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.tax_provider p WHERE p.id = provider AND p.deleted_at IS NULL
    ) THEN PERFORM shop.reject(400); END IF;

    IF parent_external IS NOT NULL THEN
        SELECT p.id INTO parent_physical FROM public.tax_region p
        WHERE p.id = shop.pid(t, parent_external) AND p.metadata->>'tenant' = t
            AND p.deleted_at IS NULL AND p.metadata->>'kind' = 'tax_region';
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF NOT EXISTS (SELECT 1 FROM public.tax_region p WHERE p.id = parent_physical AND p.country_code = shop.pid(t, country)) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;

    INSERT INTO public.tax_region (id, country_code, province_code, parent_id, provider_id, metadata, created_by)
    VALUES (shop.pid(t, external_id), shop.pid(t, country), province, parent_physical, provider,
        jsonb_build_object('tenant', t, 'external_id', external_id, 'kind', 'tax_region',
            'country', country, 'document', document), who);
    RETURN shop.api_zones_get(t, who, external_id, '', '', '{}');
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(409);
    RETURN NULL;
END;
$$;

CREATE FUNCTION shop.api_post_tax_regions_id(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.tax_region;
    province text := lower(btrim(nullif(body->>'province_code', '')) COLLATE "C");
    provider text := btrim(nullif(body->>'provider_id', ''));
    document jsonb := body->'metadata';
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:tax:' || t, 0));
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body ?| ARRAY['id','name','country','currency','rate'] THEN
        RETURN shop.pricing_zones_priced(t, who, rid, body);
    END IF;

    SELECT * INTO held FROM public.tax_region r
    WHERE r.id = shop.pid(t, rid) AND r.metadata->>'tenant' = t
        AND r.deleted_at IS NULL AND r.metadata->>'kind' <> 'rate_country'
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF held.metadata->>'kind' <> 'tax_region' OR body = '{}'::jsonb
        OR body - ARRAY['province_code','provider_id','metadata'] <> '{}'::jsonb
        OR (body ? 'province_code' AND (
            (province IS NULL AND held.parent_id IS NOT NULL)
            OR (province IS NOT NULL AND
                (jsonb_typeof(body->'province_code') <> 'string' OR province COLLATE "C" !~ '^[a-z][a-z0-9_-]{0,13}$'))
        ))
        OR (body ? 'provider_id' AND (
            held.parent_id IS NOT NULL OR jsonb_typeof(body->'provider_id') <> 'string'
            OR provider IS NULL OR provider COLLATE "C" !~ '^[a-z][a-z0-9_-]{0,63}$'
            OR NOT EXISTS (SELECT 1 FROM public.tax_provider p WHERE p.id = provider AND p.deleted_at IS NULL)
        ))
        OR (document IS NOT NULL AND
            (jsonb_typeof(document) NOT IN ('object','null') OR octet_length(document::text) > 1024)) THEN
        PERFORM shop.reject(400);
    END IF;

    UPDATE public.tax_region r
    SET province_code = CASE WHEN body ? 'province_code' THEN province ELSE held.province_code END,
        provider_id = CASE WHEN body ? 'provider_id' THEN provider ELSE held.provider_id END,
        metadata = CASE WHEN body ? 'metadata' THEN jsonb_set(held.metadata, '{document}', document) ELSE held.metadata END,
        updated_at = now()
    WHERE r.id = held.id AND r.metadata->>'tenant' = t;
    RETURN shop.api_zones_get(t, who, rid, '', '', '{}');
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(400);
    RETURN NULL;
END;
$$;

CREATE FUNCTION shop.api_taxrules_delete_tax_regions_id(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:tax:' || t, 0));
    DELETE FROM public.tax_region r
    WHERE r.id = shop.pid(t, rid) AND r.metadata->>'tenant' = t
        AND r.deleted_at IS NULL AND r.metadata->>'kind' <> 'rate_country';
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('id', rid, 'object', 'tax_region', 'deleted', true);
END;
$$;

CREATE FUNCTION shop.pricing_zones_rate_doc(held public.tax_rate) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.pricing_rates_doc(held, zone) || jsonb_build_object('rules',
        coalesce((SELECT jsonb_agg(jsonb_build_object(
            'id', rule.id, 'reference', rule.reference, 'reference_id', rule.metadata->>'reference_id',
            'tax_rate_id', held.metadata->>'external_id') ORDER BY rule.created_at, rule.id)
        FROM public.tax_rate_rule rule WHERE rule.tax_rate_id = held.id AND rule.deleted_at IS NULL
            AND rule.metadata->>'tenant' = held.metadata->>'tenant'), '[]'::jsonb))
    FROM public.tax_region zone
    WHERE zone.id = held.tax_region_id AND zone.deleted_at IS NULL
        AND zone.metadata->>'tenant' = held.metadata->>'tenant';
$$;

CREATE FUNCTION shop.api_taxrules_post_tax_rates_id_rules(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.tax_rate;
    reference text := body->>'reference';
    target text := body->>'reference_id';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['reference','reference_id'] <> '{}'::jsonb
        OR jsonb_typeof(body->'reference') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'reference_id') IS DISTINCT FROM 'string'
        OR reference COLLATE "C" !~ '^[a-z][a-z0-9_-]{0,63}$'
        OR octet_length(target) NOT BETWEEN 1 AND 128
        OR target <> btrim(target) OR target COLLATE "C" ~ '[[:cntrl:]]' THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:tax:' || t, 0));
    SELECT r.* INTO held
    FROM public.tax_rate r JOIN public.tax_region zone ON zone.id = r.tax_region_id
    WHERE r.id = shop.pid(t, rid) AND r.deleted_at IS NULL AND r.metadata->>'tenant' = t
        AND zone.deleted_at IS NULL AND zone.metadata->>'tenant' = t
    FOR UPDATE OF r;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- The example identifies a rule by both its reference and target.
    INSERT INTO public.tax_rate_rule (id, tax_rate_id, reference, reference_id, metadata, created_by)
    VALUES (shop.uid('tax_rate_rule_'), held.id, reference, reference || ':' || target,
        jsonb_build_object('tenant', t, 'reference_id', target), who);
    IF (SELECT count(*) FROM public.tax_rate_rule rule WHERE rule.tax_rate_id = held.id
        AND rule.deleted_at IS NULL AND rule.metadata->>'tenant' = t) > 32 THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN jsonb_build_object('tax_rate', shop.pricing_zones_rate_doc(held));
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(409);
    RETURN NULL;
END;
$$;

CREATE FUNCTION shop.api_taxrules_delete_tax_rates_id_rules_child(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    held public.tax_rate;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:tax:' || t, 0));
    SELECT r.* INTO held
    FROM public.tax_rate r JOIN public.tax_region zone ON zone.id = r.tax_region_id
    WHERE r.id = shop.pid(t, rid) AND r.deleted_at IS NULL AND r.metadata->>'tenant' = t
        AND zone.deleted_at IS NULL AND zone.metadata->>'tenant' = t
    FOR UPDATE OF r;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    DELETE FROM public.tax_rate_rule rule
    WHERE rule.id = sub_id AND rule.tax_rate_id = held.id
        AND rule.deleted_at IS NULL AND rule.metadata->>'tenant' = t;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('id', sub_id, 'object', 'tax_rate_rule', 'deleted', true,
        'parent', shop.pricing_zones_rate_doc(held));
END;
$$;

CREATE FUNCTION shop.api_featureinfo_tax_providers(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    ids jsonb := CASE WHEN jsonb_typeof(body->'id') = 'string'
        THEN jsonb_build_array(body->'id') ELSE coalesce(body->'id', '[]'::jsonb) END;
    enabled text := body->>'is_enabled';
    page_limit integer := 20;
    page_offset integer := 0;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['id','is_enabled','limit','offset'] <> '{}'::jsonb
        OR (body ? 'limit' AND coalesce(body->>'limit', '') !~ '^[0-9]{1,7}$')
        OR (body ? 'offset' AND coalesce(body->>'offset', '') !~ '^[0-9]{1,7}$')
        OR (body ? 'is_enabled' AND (enabled IS NULL OR enabled NOT IN ('true','false')))
        OR jsonb_typeof(ids) <> 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(ids) > 6 OR (body ? 'id' AND jsonb_array_length(ids) = 0)
        OR EXISTS (SELECT 1 FROM jsonb_array_elements(ids) AS f(id)
            WHERE jsonb_typeof(f.id) <> 'string' OR (f.id #>> '{}') COLLATE "C" !~ '^[a-z][a-z0-9_-]{0,63}$')
        OR (SELECT count(DISTINCT f.id) FROM jsonb_array_elements(ids) AS f(id)) <> jsonb_array_length(ids) THEN
        PERFORM shop.reject(400);
    END IF;

    page_limit := coalesce((body->>'limit')::integer, page_limit);
    page_offset := coalesce((body->>'offset')::integer, page_offset);
    IF page_limit NOT BETWEEN 1 AND 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;
    WITH filtered AS (
        SELECT p.id, jsonb_build_object('id', p.id,
            'name', CASE WHEN p.id = 'tp_system' THEN 'System Tax Provider' ELSE p.id END,
            'is_enabled', p.is_enabled, 'created_at', p.created_at, 'updated_at', p.updated_at) AS doc
        FROM public.tax_provider p
        WHERE p.deleted_at IS NULL AND (enabled IS NULL OR p.is_enabled = (enabled = 'true'))
            AND (ids = '[]'::jsonb OR ids ? p.id)
    ), windowed AS (
        SELECT id, doc FROM filtered ORDER BY id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('tax_providers', coalesce(jsonb_agg(doc ORDER BY id), '[]'::jsonb),
        'count', (SELECT count(*) FROM filtered), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM windowed;
    RETURN result;
END;
$$;
