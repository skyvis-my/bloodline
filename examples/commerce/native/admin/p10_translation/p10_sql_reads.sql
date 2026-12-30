-- p10 Translation parity: extended field registries and statistics computation.
-- These functions supplement the existing pricing_locales_registry with Medusa-accurate
-- translatable field lists for products and related entities.

-- p10_pricing_locales_registry_full extends shop.pricing_locales_registry with
-- Medusa 2.25.6 accurate field lists. Returns NULL for unknown entity types.
CREATE FUNCTION shop.p10_pricing_locales_registry_full(kind text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE kind
        WHEN 'product' THEN ARRAY['title','subtitle','description','material']
        WHEN 'product_variant' THEN ARRAY['title','material']
        WHEN 'product_collection' THEN ARRAY['title']
        WHEN 'product_category' THEN ARRAY['name','description']
        WHEN 'collection' THEN ARRAY['name']
        WHEN 'category' THEN ARRAY['name','description']
        WHEN 'campaign' THEN ARRAY['title']
        WHEN 'region' THEN ARRAY['name']
    END;
$$;

-- p10_pricing_locales_entity_rows_full returns product entities with all four
-- Medusa translatable fields: title, subtitle, description, material.
CREATE FUNCTION shop.p10_pricing_locales_entity_rows_full(t text, kind text)
RETURNS TABLE (id text, reference_id text, document jsonb)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(p.metadata->>'external_id',p.id), p.id,
        jsonb_build_object('title',p.title,'subtitle',p.subtitle,
            'description',p.description,'material',p.material)
    FROM public.product p
    WHERE kind = 'product' AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    UNION ALL
    SELECT coalesce(v.metadata->>'external_id',
            CASE WHEN t = 'demo' THEN v.id ELSE substr(v.id,length(t) + 2) END),
        v.id, jsonb_build_object('title',v.title,'material',v.material)
    FROM public.product_variant v JOIN public.product p ON p.id = v.product_id
    WHERE kind = 'product_variant' AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND v.deleted_at IS NULL
    UNION ALL
    SELECT CASE WHEN t = 'demo' THEN c.id ELSE substr(c.id,length(t) + 2) END,
        c.id, jsonb_build_object('title',c.title,'name',c.title)
    FROM public.product_collection c
    WHERE kind IN ('collection','product_collection') AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    UNION ALL
    SELECT CASE WHEN t = 'demo' THEN c.id ELSE substr(c.id,length(t) + 2) END,
        c.id, jsonb_build_object('name',c.name,'description',c.description)
    FROM public.product_category c
    WHERE kind IN ('category','product_category') AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL
    UNION ALL
    SELECT shop.pricing_campaigns_data(t,c.id)::text, c.id, jsonb_build_object('title',c.name)
    FROM public.promotion_campaign c
    WHERE kind = 'campaign' AND c.deleted_at IS NULL
      AND c.id = shop.pid(t, shop.pricing_campaigns_data(t,c.id)::text)
      AND shop.pricing_campaigns_handle(shop.pricing_campaigns_data(t,c.id)) IS NOT NULL
    UNION ALL
    SELECT coalesce(r.metadata->>'external_id',r.id), r.id, jsonb_build_object('name',r.name)
    FROM public.region r
    WHERE kind = 'region' AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
$$;

-- p10_pricing_locales_active_fields_full uses the extended registry to determine
-- which fields are active for translation. Falls back to shop.pricing_locales_active_fields
-- if no p10 setting exists.
CREATE FUNCTION shop.p10_pricing_locales_active_fields_full(t text, kind text) RETURNS text[]
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT COALESCE(
        (SELECT ARRAY(SELECT value FROM jsonb_array_elements_text(coalesce(s.fields->'active',s.fields)))
         FROM public.translation_settings s
         WHERE s.entity_type = t || ':' || kind AND s.deleted_at IS NULL AND s.is_active),
        shop.p10_pricing_locales_registry_full(kind)
    );
$$;

-- p10_api_localecfg_entities_full returns entities with all Medusa-accurate translatable
-- fields for products. Uses the full registry and entity rows.
CREATE FUNCTION shop.p10_api_localecfg_entities_full(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    kind text := body->>'type';
    ids text[];
    active_fields text[];
    page_limit integer;
    page_offset integer;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - ARRAY['type','id','limit','offset'] <> '{}'
        OR jsonb_typeof(body->'type') IS DISTINCT FROM 'string'
        OR kind COLLATE "C" !~ '^[a-z][a-z0-9_]{0,31}$'
        OR (body ? 'limit' AND jsonb_typeof(body->'limit') <> 'string')
        OR (body ? 'offset' AND jsonb_typeof(body->'offset') <> 'string')
    THEN PERFORM shop.reject(400); END IF;

    ids := shop.pricing_locales_values(body->'id', 4);
    IF EXISTS (SELECT FROM unnest(ids) AS i(id) WHERE id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$')
    THEN PERFORM shop.reject(400); END IF;
    page_limit := shop.pricing_locales_page(body->>'limit', 20, 1, 20);
    page_offset := shop.pricing_locales_page(body->>'offset', 0, 0, 10000);
    IF shop.p10_pricing_locales_registry_full(kind) IS NULL THEN RETURN '{"data":[],"count":0}'::jsonb; END IF;

    active_fields := shop.p10_pricing_locales_active_fields_full(t, kind);
    RETURN (
        WITH matched AS (
            SELECT r.* FROM shop.p10_pricing_locales_entity_rows_full(t, kind) r
            WHERE active_fields IS NOT NULL AND (cardinality(ids) = 0 OR r.id = ANY(ids))
        ), page AS (
            SELECT * FROM matched ORDER BY id LIMIT page_limit OFFSET page_offset
        ), documents AS (
            SELECT p.id, jsonb_build_object('id', p.id) || shop.pricing_locales_project(p.document, active_fields)
                || jsonb_build_object('translations', coalesce((
                    SELECT jsonb_agg(tr.document ORDER BY tr.code)
                    FROM (
                        SELECT loc.locale_code AS code,
                            shop.pricing_locales_project(loc.translations, active_fields) AS document
                        FROM public.translation loc
                        WHERE loc.reference = kind AND loc.reference_id = p.reference_id AND loc.deleted_at IS NULL
                            AND shop.pricing_locales_registered(t, loc.locale_code)
                            AND loc.translations ?| active_fields
                    ) AS tr
                ), '[]'::jsonb)) AS document
            FROM page p
        )
        SELECT jsonb_build_object('data', coalesce(jsonb_agg(document ORDER BY id), '[]'::jsonb),
            'count', (SELECT count(*) FROM matched), 'offset', page_offset, 'limit', page_limit)
        FROM documents
    );
END;
$$;

-- p10_api_localecfg_statistics_full computes statistics using the full Medusa-accurate
-- field registry. Expected counts will match Medusa 2.25.6 integration tests.
CREATE FUNCTION shop.p10_api_localecfg_statistics_full(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    kinds text[];
    locales text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['entity_types','locales'] <> '{}'
        OR NOT (body ?& ARRAY['entity_types','locales'])
    THEN PERFORM shop.reject(400); END IF;

    kinds := shop.pricing_locales_values(body->'entity_types', 8);
    locales := shop.pricing_locales_values(body->'locales', 8);
    IF EXISTS (SELECT FROM unnest(kinds) AS k(kind) WHERE kind COLLATE "C" !~ '^[a-z][a-z0-9_]{0,31}$')
        OR EXISTS (SELECT FROM unnest(locales) AS l(code)
            WHERE code COLLATE "C" !~ '^[A-Za-z]{2,3}(-([A-Za-z]{2}|[0-9]{3}))?$')
    THEN PERFORM shop.reject(400); END IF;

    SELECT array_agg(lower(split_part(code,'-',1) COLLATE "C") ||
        CASE WHEN strpos(code,'-') > 0 THEN '-' || upper(split_part(code,'-',2) COLLATE "C") ELSE '' END)
    INTO locales FROM unnest(locales) AS l(code);
    IF cardinality(locales) <> (SELECT count(DISTINCT code) FROM unnest(locales) AS l(code))
    THEN PERFORM shop.reject(400); END IF;

    RETURN (
        WITH wanted AS (
            SELECT kind, shop.p10_pricing_locales_active_fields_full(t,kind) AS fields FROM unnest(kinds) AS k(kind)
        ), entries AS (
            SELECT w.kind, f.name, r.reference_id
            FROM wanted w
            CROSS JOIN LATERAL unnest(w.fields) AS f(name)
            CROSS JOIN LATERAL shop.p10_pricing_locales_entity_rows_full(t,w.kind) r
        ), cells AS (
            SELECT k.kind, l.code, count(e.name) AS total,
                count(*) FILTER (WHERE tr.translations ? e.name) AS done
            FROM unnest(kinds) AS k(kind) CROSS JOIN unnest(locales) AS l(code)
            LEFT JOIN entries e ON e.kind = k.kind
            LEFT JOIN public.translation tr ON tr.reference = e.kind AND tr.reference_id = e.reference_id
                AND tr.locale_code = l.code AND tr.deleted_at IS NULL
            GROUP BY k.kind, l.code
        ), by_locale AS (
            SELECT code, jsonb_object_agg(kind, jsonb_build_object('expected', total, 'translated', done,
                'missing', total - done, 'coverage',
                CASE WHEN total = 0 THEN 0 ELSE round(done::numeric * 100 / total, 2) END)) AS doc
            FROM cells GROUP BY code
        ), by_kind AS (
            SELECT kind, jsonb_build_object('expected',sum(total),'translated',sum(done),'missing',sum(total-done),
                'by_locale',jsonb_object_agg(code,jsonb_build_object('expected',total,
                    'translated',done,'missing',total-done))) AS doc
            FROM cells GROUP BY kind
        ), summaries AS (
            SELECT coalesce(jsonb_object_agg(kind,doc), '{}'::jsonb) AS doc FROM by_kind
        )
        SELECT jsonb_build_object('statistics',
            coalesce((SELECT jsonb_object_agg(code,doc) FROM by_locale), '{}'::jsonb) || summaries.doc)
        FROM summaries
    );
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p10_pricing_locales_registry_full(text),
    shop.p10_pricing_locales_entity_rows_full(text,text),
    shop.p10_pricing_locales_active_fields_full(text,text),
    shop.p10_api_localecfg_entities_full(text,text,text,text,text,jsonb),
    shop.p10_api_localecfg_statistics_full(text,text,text,text,text,jsonb) FROM PUBLIC;
