GRANT SELECT, DELETE ON public.tax_rate TO shop;
GRANT INSERT (id, rate, code, name, tax_region_id, metadata, created_by, is_default),
      UPDATE (rate, code, name, tax_region_id, updated_at, is_default) ON public.tax_rate TO shop;
GRANT SELECT ON public.tax_region TO shop;
GRANT INSERT (id, country_code, province_code, metadata, created_by) ON public.tax_region TO shop;

CREATE FUNCTION shop.pricing_rates_doc(item public.tax_rate, zone public.tax_region) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', item.metadata->>'external_id', 'name', item.name,
        'code', item.code, 'country', coalesce(zone.metadata->>'country', zone.country_code), 'rate', item.rate, 'is_default', item.is_default,
        'created_at', item.created_at, 'updated_at', item.updated_at)
        || CASE WHEN zone.metadata->>'kind' = 'tax_region' THEN jsonb_build_object(
            'tax_region_id', zone.metadata->>'external_id', 'province_code', zone.province_code)
        ELSE '{}'::jsonb END;
$$;

CREATE FUNCTION shop.pricing_rates_region(t text, who text, country text) RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE region_id text; external_id text;
BEGIN
    SELECT z.id INTO region_id FROM public.tax_region z
    WHERE z.metadata->>'tenant' = t AND z.country_code = country AND z.deleted_at IS NULL
      AND z.province_code = 'bloodline:rate_country:' || t AND z.metadata->>'kind' = 'rate_country';
    IF FOUND THEN RETURN region_id; END IF;

    external_id := shop.uid('txreg_');
    region_id := shop.pid(t, external_id);
    -- Legacy rates are keyed by country independently of the editable tax-region registry.
    -- Reserve a private province key so the Medusa country/province index still applies.
    INSERT INTO public.tax_region(id, country_code, province_code, metadata, created_by)
    VALUES (region_id, country, 'bloodline:rate_country:' || t, jsonb_build_object(
        'tenant', t, 'external_id', external_id, 'kind', 'rate_country'), who);
    RETURN region_id;
END $$;

-- Medusa filters and pages the tax-rate collection. Rates keyed by a private
-- country row still answer the country query, and the page keeps its total.
CREATE FUNCTION shop.api_get_tax_rates(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    needle text := lower(coalesce(body->>'q', ''));
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF (jsonb_typeof(body) = 'object'
        AND body - ARRAY['q', 'id', 'code', 'country', 'tax_region_id', 'limit', 'offset'] = '{}'
        AND (NOT body ? 'q' OR (jsonb_typeof(body->'q') = 'string' AND octet_length(body->>'q') BETWEEN 1 AND 64))
        AND (NOT body ? 'id' OR (jsonb_typeof(body->'id') = 'string'
            AND (body->>'id') COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'))
        AND (NOT body ? 'code' OR (jsonb_typeof(body->'code') = 'string'
            AND (body->>'code') COLLATE "C" ~ '^[a-zA-Z0-9_-]{1,64}$'))
        AND (NOT body ? 'country' OR (jsonb_typeof(body->'country') = 'string'
            AND (body->>'country') COLLATE "C" ~ '^[A-Za-z]{2}$'))
        AND (NOT body ? 'tax_region_id' OR (jsonb_typeof(body->'tax_region_id') = 'string'
            AND (body->>'tax_region_id') COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'))
        AND (NOT body ? 'limit' OR (jsonb_typeof(body->'limit') = 'string' AND (body->>'limit') COLLATE "C" ~ '^[0-9]{1,7}$'))
        AND (NOT body ? 'offset' OR (jsonb_typeof(body->'offset') = 'string' AND (body->>'offset') COLLATE "C" ~ '^[0-9]{1,7}$'))) IS NOT TRUE
    THEN PERFORM shop.reject(400); END IF;

    page_limit := coalesce((body->>'limit')::integer, 300);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 300 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;

    WITH matching AS MATERIALIZED (
        SELECT coalesce(z.metadata->>'country', z.country_code) AS country_key, r.code AS code_key,
            r.metadata->>'external_id' AS external_key, shop.pricing_rates_doc(r, z) AS doc
        FROM public.tax_rate r JOIN public.tax_region z ON z.id = r.tax_region_id
        WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL
          AND z.metadata->>'tenant' = t AND z.deleted_at IS NULL
          AND (NOT body ? 'id' OR r.metadata->>'external_id' = body->>'id')
          AND (NOT body ? 'code' OR r.code = (body->>'code') COLLATE "C")
          AND (NOT body ? 'country' OR lower(coalesce(z.metadata->>'country', z.country_code))
              = lower((body->>'country') COLLATE "C"))
          AND (NOT body ? 'tax_region_id' OR z.metadata->>'external_id' = body->>'tax_region_id')
          AND (needle = '' OR strpos(lower(coalesce(r.name, '')), needle) > 0
              OR strpos(lower(coalesce(r.code, '')), needle) > 0)
    ), ranked AS (
        SELECT doc, row_number() OVER (ORDER BY country_key, code_key, external_key) AS position
        FROM matching
    ), page AS (
        SELECT doc, position FROM ranked WHERE position > page_offset AND position <= page_offset + page_limit
    )
    SELECT jsonb_build_object('taxrates', coalesce(jsonb_agg(doc ORDER BY position), '[]'::jsonb),
        'tax_rates', coalesce(jsonb_agg(doc ORDER BY position), '[]'::jsonb),
        'count', (SELECT count(*) FROM matching), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM page;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_get_tax_rates_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE item jsonb;
BEGIN
    SELECT shop.pricing_rates_doc(r, z) INTO item
    FROM public.tax_rate r JOIN public.tax_region z ON z.id = r.tax_region_id
    WHERE r.id = shop.pid(t, rid) AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
      AND z.metadata->>'tenant' = t AND z.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('taxrate', item);
END $$;

CREATE FUNCTION shop.pricing_rates_save(t text, who text, rid text, body jsonb, creating boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    external_id text := body->>'id';
    country text := lower((body->>'country') COLLATE "C");
    item public.tax_rate;
    zone public.tax_region;
    region_external text := body->>'tax_region_id';
    physical_region text;
BEGIN
    IF (jsonb_typeof(body) = 'object' AND body - ARRAY['id','name','code','country','rate','tax_region_id','is_default'] = '{}'
        AND (NOT body ? 'is_default' OR jsonb_typeof(body->'is_default')='boolean')
        AND jsonb_typeof(body->'id') = 'string' AND external_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'
        AND (creating OR external_id = rid)
        AND jsonb_typeof(body->'name') = 'string' AND octet_length(body->>'name') <= 512
        AND body->>'name' ~ '[^[:space:]]'
        AND jsonb_typeof(body->'code') = 'string' AND (body->>'code') COLLATE "C" ~ '^[a-zA-Z0-9_-]{1,64}$'
        AND body->>'code' NOT IN ('-', '_')
        AND (NOT body ? 'country' OR (jsonb_typeof(body->'country') = 'string' AND country COLLATE "C" ~ '^[a-z]{2}$'))
        AND (NOT body ? 'tax_region_id' OR (jsonb_typeof(body->'tax_region_id') = 'string'
            AND region_external COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'))
        AND (NOT creating OR body ?| ARRAY['country', 'tax_region_id'])
        AND jsonb_typeof(body->'rate') = 'number' AND body->>'rate' ~ '^(0|[1-9][0-9]{0,3}|10000)$') IS NOT TRUE
    THEN PERFORM shop.reject(400); END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:tax:' || t, 0));
    SELECT * INTO item FROM public.tax_rate r
    WHERE r.id = shop.pid(t, external_id) AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
    FOR UPDATE;
    IF creating AND FOUND THEN PERFORM shop.reject(409); END IF;
    IF NOT creating AND NOT FOUND THEN PERFORM shop.reject(404); END IF;

    IF region_external IS NOT NULL THEN
        SELECT z.* INTO zone FROM public.tax_region z
        WHERE z.id = shop.pid(t, region_external) AND z.metadata->>'tenant' = t
          AND z.metadata->>'kind' = 'tax_region' AND z.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF country IS NOT NULL AND country <> zone.metadata->>'country' THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        IF NOT creating THEN
            SELECT * INTO zone FROM public.tax_region z
            WHERE z.id = item.tax_region_id AND z.deleted_at IS NULL AND z.metadata->>'tenant' = t;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        END IF;
        IF country IS NOT NULL AND (creating OR zone.metadata->>'kind' = 'rate_country') THEN
            physical_region := shop.pricing_rates_region(t, who, country);
            SELECT * INTO zone FROM public.tax_region z WHERE z.id = physical_region;
        ELSIF country IS NOT NULL AND country <> zone.metadata->>'country' THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF creating THEN
        INSERT INTO public.tax_rate(id, name, code, tax_region_id, rate, metadata, created_by, is_default)
        VALUES (shop.pid(t, external_id), body->>'name', body->>'code', zone.id,
            (body->>'rate')::real, jsonb_build_object('tenant', t, 'external_id', external_id), who, coalesce((body->>'is_default')::boolean,false))
        ON CONFLICT (id) DO NOTHING RETURNING * INTO item;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    ELSE
        UPDATE public.tax_rate r SET name = body->>'name', code = body->>'code',
            tax_region_id = zone.id, rate = (body->>'rate')::real, updated_at = now(),
            is_default = coalesce((body->>'is_default')::boolean,r.is_default)
        WHERE r.id = item.id RETURNING * INTO item;
    END IF;
    RETURN jsonb_build_object('taxrate', shop.pricing_rates_doc(item, zone));
END $$;

CREATE FUNCTION shop.api_post_tax_rates(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_rates_save(t, who, rid, body, true);
$$;

CREATE FUNCTION shop.api_post_tax_rates_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_rates_save(t, who, rid, body, false);
$$;

CREATE FUNCTION shop.api_delete_tax_rates_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:tax:' || t, 0));
    DELETE FROM public.tax_rate r
    WHERE r.id = shop.pid(t, rid) AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('taxrate', jsonb_build_object('id', rid, 'deleted', true));
END $$;

GRANT SELECT, DELETE ON public.price_preference TO shop;
GRANT INSERT (id, attribute, value, is_tax_inclusive),
      UPDATE (attribute, value, is_tax_inclusive, updated_at) ON public.price_preference TO shop;

-- Medusa makes attribute and value unique across the table. Scope the physical
-- attribute to the tenant while preserving native attribute names for the demo.
-- The legacy price-list payload uses a separate attribute and opaque value.
CREATE FUNCTION shop.pricing_rates_preference_doc(t text, item public.price_preference) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN item.attribute = shop.pid(t, 'bloodline_legacy') THEN item.value::jsonb
        ELSE jsonb_build_object(
            'id', CASE WHEN t = 'demo' THEN item.id ELSE substr(item.id, length(t) + 2) END,
            'attribute', CASE WHEN t = 'demo' THEN item.attribute ELSE substr(item.attribute, length(t) + 2) END,
            'value', item.value, 'is_tax_inclusive', item.is_tax_inclusive) END
        || jsonb_build_object('created_at', item.created_at, 'updated_at', item.updated_at);
$$;

CREATE FUNCTION shop.api_get_price_preferences(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
    page_limit integer := 300;
    page_offset integer := 0;
BEGIN
    IF (jsonb_typeof(body) = 'object' AND body - ARRAY['id','attribute','value','limit','offset'] = '{}'
        AND (NOT body ? 'id' OR (jsonb_typeof(body->'id') = 'string'
            AND (body->>'id') COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'))
        AND (NOT body ? 'attribute' OR (jsonb_typeof(body->'attribute') = 'string'
            AND body->>'attribute' IN ('currency_code','region_id')))
        AND (NOT body ? 'value' OR (jsonb_typeof(body->'value') = 'string' AND length(body->>'value') > 0))
        AND (NOT body ? 'limit' OR (jsonb_typeof(body->'limit') = 'string' AND body->>'limit' ~ '^[0-9]{1,7}$'))
        AND (NOT body ? 'offset' OR (jsonb_typeof(body->'offset') = 'string' AND body->>'offset' ~ '^[0-9]{1,7}$'))) IS NOT TRUE
    THEN PERFORM shop.reject(400); END IF;
    IF (SELECT sum(octet_length(q.key) + octet_length(q.value) + 2) - 1 FROM jsonb_each_text(body) q) > 512
    THEN PERFORM shop.reject(400); END IF;

    page_limit := coalesce((body->>'limit')::integer, 300);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 300 OR page_offset > 1000000 THEN PERFORM shop.reject(400); END IF;

    WITH matching AS MATERIALIZED (
        SELECT p.id, shop.pricing_rates_preference_doc(t, p) AS doc
        FROM public.price_preference p
        WHERE p.deleted_at IS NULL
          AND p.attribute IN (shop.pid(t, 'currency_code'), shop.pid(t, 'region_id'), shop.pid(t, 'bloodline_legacy'))
          AND (NOT body ? 'id' OR p.id = shop.pid(t, body->>'id'))
          AND (NOT body ? 'attribute' OR p.attribute = shop.pid(t, body->>'attribute'))
          AND (NOT body ? 'value' OR (p.attribute <> shop.pid(t, 'bloodline_legacy') AND p.value = body->>'value'))
    ), page AS (
        SELECT * FROM matching ORDER BY id LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('price_preferences', coalesce(jsonb_agg(doc ORDER BY id), '[]'::jsonb),
        'count', (SELECT count(*) FROM matching), 'limit', page_limit, 'offset', page_offset)
    INTO result FROM page;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_get_price_preferences_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE item public.price_preference;
BEGIN
    SELECT * INTO item FROM public.price_preference p
    WHERE p.id = shop.pid(t, rid) AND p.deleted_at IS NULL
      AND p.attribute IN (shop.pid(t, 'currency_code'), shop.pid(t, 'region_id'), shop.pid(t, 'bloodline_legacy'));
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('price_preference', shop.pricing_rates_preference_doc(t, item));
END $$;

CREATE FUNCTION shop.pricing_rates_preference_value(attribute text, value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE attribute WHEN 'currency_code' THEN value COLLATE "C" ~ '^[A-Za-z]{3}$'
        WHEN 'region_id' THEN value COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'
        ELSE false END;
$$;

CREATE FUNCTION shop.pricing_rates_preference_save(t text, rid text, body jsonb, creating boolean) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    item public.price_preference;
    legacy boolean;
    external_id text := rid;
    next_attribute text;
    next_value text;
    inclusive boolean;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN PERFORM shop.reject(400); END IF;
    legacy := body - ARRAY['attribute','value','is_tax_inclusive'] <> '{}';
    IF legacy THEN
        IF (body - ARRAY['id','name','currency','pricelist_id','tax_included'] = '{}'
            AND jsonb_typeof(body->'id') = 'string' AND (body->>'id') COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'
            AND (creating OR body->>'id' = rid)
            AND jsonb_typeof(body->'name') = 'string' AND octet_length(body->>'name') <= 256
            AND body->>'name' ~ '[^[:space:]]'
            AND jsonb_typeof(body->'currency') = 'string' AND (body->>'currency') COLLATE "C" ~ '^[a-z]{3}$'
            AND jsonb_typeof(body->'pricelist_id') = 'string'
            AND (body->>'pricelist_id') COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$'
            AND jsonb_typeof(body->'tax_included') = 'boolean') IS NOT TRUE
        THEN PERFORM shop.reject(400); END IF;
        external_id := body->>'id';
        next_attribute := 'bloodline_legacy';
        next_value := body::text;
        inclusive := (body->>'tax_included')::boolean;
    ELSE
        IF ((NOT body ? 'attribute' OR (jsonb_typeof(body->'attribute') = 'string'
                AND body->>'attribute' IN ('currency_code', 'region_id')))
            AND (NOT body ? 'value' OR (jsonb_typeof(body->'value') = 'string' AND length(body->>'value') > 0))
            AND (NOT body ? 'is_tax_inclusive' OR jsonb_typeof(body->'is_tax_inclusive') = 'boolean')
            AND (NOT creating OR (body ? 'attribute' AND body ? 'value'))) IS NOT TRUE
        THEN PERFORM shop.reject(400); END IF;
        next_attribute := body->>'attribute';
        next_value := body->>'value';
        inclusive := (body->>'is_tax_inclusive')::boolean;
        IF body ?& ARRAY['attribute','value']
           AND shop.pricing_rates_preference_value(next_attribute, next_value) IS NOT TRUE
        THEN PERFORM shop.reject(400); END IF;
        IF creating THEN external_id := shop.uid('pref_'); END IF;
    END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:preference:' || t, 0));
    IF NOT creating THEN
        SELECT * INTO item FROM public.price_preference p
        WHERE p.id = shop.pid(t, external_id) AND p.deleted_at IS NULL
          AND ((legacy AND p.attribute = shop.pid(t, 'bloodline_legacy'))
              OR (NOT legacy AND p.attribute IN (shop.pid(t, 'currency_code'), shop.pid(t, 'region_id'))))
        FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF NOT legacy THEN
            next_attribute := coalesce(next_attribute,
                CASE WHEN t = 'demo' THEN item.attribute ELSE substr(item.attribute, length(t) + 2) END);
            next_value := coalesce(next_value, item.value);
            inclusive := coalesce(inclusive, item.is_tax_inclusive);
            IF shop.pricing_rates_preference_value(next_attribute, next_value) IS NOT TRUE
            THEN PERFORM shop.reject(400); END IF;
        END IF;
    END IF;

    IF creating THEN
        INSERT INTO public.price_preference(id, attribute, value, is_tax_inclusive)
        VALUES (shop.pid(t, external_id), shop.pid(t, next_attribute), next_value, coalesce(inclusive, false))
        ON CONFLICT DO NOTHING RETURNING * INTO item;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    ELSE
        BEGIN
            UPDATE public.price_preference p SET attribute = shop.pid(t, next_attribute),
                value = next_value, is_tax_inclusive = inclusive, updated_at = now()
            WHERE p.id = item.id RETURNING * INTO item;
        EXCEPTION WHEN unique_violation THEN
            PERFORM shop.reject(409);
        END;
    END IF;
    RETURN jsonb_build_object('price_preference', shop.pricing_rates_preference_doc(t, item));
END $$;

CREATE FUNCTION shop.api_post_price_preferences(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_rates_preference_save(t, rid, body, true);
$$;

CREATE FUNCTION shop.api_post_price_preferences_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_rates_preference_save(t, rid, body, false);
$$;

CREATE FUNCTION shop.api_delete_price_preferences_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended('pricing:preference:' || t, 0));
    DELETE FROM public.price_preference p
    WHERE p.id = shop.pid(t, rid) AND p.deleted_at IS NULL
      AND p.attribute IN (shop.pid(t, 'currency_code'), shop.pid(t, 'region_id'), shop.pid(t, 'bloodline_legacy'));
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('id', rid, 'object', 'price_preference', 'deleted', true);
END $$;
