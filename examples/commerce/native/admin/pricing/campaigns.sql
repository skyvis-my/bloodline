-- Campaigns have no Medusa metadata column. The physical ID follows shop.pid,
-- and identifiers carry a tenant prefix because Medusa indexes them globally.
CREATE FUNCTION shop.pricing_campaigns_external(t text, physical_id text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN t = 'demo' THEN physical_id ELSE substr(physical_id, length(t) + 2) END
$$;

CREATE FUNCTION shop.pricing_campaigns_handle(rid text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(rid COLLATE "C" ~ '^[A-Za-z0-9_-]{1,32}$', false)
$$;

CREATE FUNCTION shop.pricing_campaigns_identifier(t text, physical_identifier text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN starts_with(physical_identifier, t || ':')
                THEN substr(physical_identifier, length(t) + 2)
                ELSE physical_identifier END
$$;

CREATE FUNCTION shop.pricing_campaigns_fields(raw text) RETURNS text[]
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    defaults text[] := ARRAY['name','description','campaign_identifier','starts_at','ends_at',
                             'created_at','updated_at','currency','budget','promotions'];
    allowed text[] := defaults || ARRAY['id','budget.id','budget.type','budget.limit','budget.currency_code',
                                        'budget.used','budget.attribute','budget.usages.*','*promotions','promotions.id','promotions.code',
                                        'promotions.status','promotions.type'];
    selected text[] := ARRAY[]::text[];
    path text;
    use_defaults boolean := false;
BEGIN
    IF raw IS NULL THEN RETURN defaults; END IF;
    IF raw = '' OR octet_length(raw) > 1024 THEN PERFORM shop.reject(400); END IF;
    FOREACH path IN ARRAY string_to_array(raw, ',') LOOP
        IF left(path, 1) IN ('+', ' ') THEN
            use_defaults := true;
            path := substr(path, 2);
        END IF;
        IF path = 'budget.*' THEN path := 'budget'; END IF;
        IF NOT path = ANY(allowed) OR path = ANY(selected) THEN PERFORM shop.reject(400); END IF;
        selected := array_append(selected, path);
    END LOOP;
    IF use_defaults OR selected = ARRAY['*promotions'] THEN RETURN defaults || selected; END IF;
    RETURN selected;
END $$;

CREATE FUNCTION shop.pricing_campaigns_document(
    t text, campaign public.promotion_campaign, budget public.promotion_campaign_budget, fields text[]
) RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    doc jsonb;
    wallet jsonb;
    offers jsonb;
BEGIN
    SELECT jsonb_object_agg(k, v) INTO doc FROM jsonb_each(jsonb_build_object(
        'id', shop.pricing_campaigns_external(t, campaign.id),
        'name', campaign.name,
        'description', campaign.description,
        'campaign_identifier', shop.pricing_campaigns_identifier(t, campaign.campaign_identifier),
        'starts_at', to_char(campaign.starts_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'ends_at', to_char(campaign.ends_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'created_at', to_char(campaign.created_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'updated_at', to_char(campaign.updated_at AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'),
        'currency', budget.currency_code)) AS members(k, v)
    WHERE k = 'id' OR k = ANY(fields);

    IF 'budget' = ANY(fields) OR EXISTS (SELECT FROM unnest(fields) AS f WHERE starts_with(f, 'budget.')) THEN
        IF budget.id IS NOT NULL THEN
            SELECT jsonb_object_agg(k, v) FILTER (WHERE k <> 'attribute' OR v <> 'null'::jsonb) INTO wallet FROM jsonb_each(jsonb_build_object(
                'id', shop.pricing_campaigns_external(t, budget.id), 'type', budget.type,
                'limit', budget."limit", 'currency_code', budget.currency_code, 'used', budget.used,
                'attribute', budget.attribute)) AS members(k, v)
            WHERE 'budget' = ANY(fields) OR ('budget.' || k) = ANY(fields);
            IF 'budget.usages.*' = ANY(fields) THEN
                wallet := coalesce(wallet,'{}') || jsonb_build_object('usages', (
                    SELECT coalesce(jsonb_agg(jsonb_build_object('id',u.id,'budget_id',shop.pricing_campaigns_external(t,budget.id),
                        'attribute_value',u.attribute_value,'used',u.used) ORDER BY u.id), '[]'::jsonb)
                    FROM public.promotion_campaign_budget_usage u
                    WHERE u.budget_id = budget.id AND u.deleted_at IS NULL
                ));
            END IF;
        END IF;
        doc := doc || jsonb_build_object('budget', wallet);
    END IF;

    IF fields && ARRAY['promotions','*promotions','promotions.id','promotions.code','promotions.status','promotions.type'] THEN
        SELECT coalesce(jsonb_agg(offer.doc ORDER BY p.id), '[]'::jsonb) INTO offers
        FROM public.promotion p
        CROSS JOIN LATERAL (
            SELECT jsonb_object_agg(k, v) AS doc FROM jsonb_each(jsonb_build_object(
                'id', shop.pricing_campaigns_external(t, p.id),
                'code', p.metadata->'_bloodline'->>'code', 'status', p.status, 'type', p.type)) AS members(k, v)
            WHERE fields && ARRAY['promotions','*promotions'] OR ('promotions.' || k) = ANY(fields)
        ) AS offer
        WHERE p.campaign_id = campaign.id AND p.deleted_at IS NULL
          AND p.metadata->'_bloodline'->>'tenant' = t;
        doc := doc || jsonb_build_object('promotions', offers);
    END IF;
    RETURN doc;
END $$;

CREATE FUNCTION shop.pricing_campaigns_entry(t text, rid text, raw_fields text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := shop.pricing_campaigns_fields(raw_fields);
    result jsonb;
BEGIN
    IF NOT shop.pricing_campaigns_handle(rid) THEN PERFORM shop.reject(400); END IF;
    SELECT jsonb_build_object('campaign', shop.pricing_campaigns_document(t, c, b, fields))
      INTO result
    FROM public.promotion_campaign c
    LEFT JOIN public.promotion_campaign_budget b ON b.campaign_id = c.id AND b.deleted_at IS NULL
    WHERE c.id = shop.pid(t, rid) AND c.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END $$;

CREATE FUNCTION shop.pricing_campaigns_query(body jsonb, listing boolean) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR octet_length(body::text) > 2200 THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (SELECT FROM jsonb_each(body) AS q(k,v)
        WHERE jsonb_typeof(v) <> 'string' OR v #>> '{}' = ''
           OR (k NOT IN ('fields','limit','offset')
               AND (NOT listing OR k NOT IN ('q','order','campaign_identifier','budget.currency_code')))) THEN
        PERFORM shop.reject(400);
    END IF;
    IF coalesce(body->>'limit', '50') COLLATE "C" !~ '^[0-9]{1,7}$'
       OR coalesce(body->>'offset', '0') COLLATE "C" !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF coalesce((body->>'limit')::int, 50) NOT BETWEEN 1 AND 100
       OR coalesce((body->>'offset')::int, 0) > 1000000 THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

CREATE FUNCTION shop.api_campaigns_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    fields text[];
    needle text[];
    identifier text := body->>'campaign_identifier';
    currency text := body->>'budget.currency_code';
    sorter text := coalesce(body->>'order', 'created_at');
    page_limit integer;
    page_offset integer;
BEGIN
    PERFORM shop.pricing_campaigns_query(body, true);
    IF sorter NOT IN ('id','-id','name','-name','campaign_identifier','-campaign_identifier',
                      'starts_at','-starts_at','ends_at','-ends_at','created_at','-created_at') THEN
        PERFORM shop.reject(400);
    END IF;
    fields := shop.pricing_campaigns_fields(body->>'fields');
    page_limit := coalesce((body->>'limit')::int, 50);
    page_offset := coalesce((body->>'offset')::int, 0);
    IF body ? 'q' THEN
        needle := regexp_split_to_array(btrim(body->>'q', ' '), ' +');
        IF cardinality(needle) > 8 OR EXISTS (
            SELECT FROM unnest(needle) n WHERE n = '' OR octet_length(n) > 255
        ) THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF (identifier IS NOT NULL AND (identifier !~ '[^[:space:]]' OR octet_length(identifier) > 255))
       OR (currency IS NOT NULL AND currency COLLATE "C" !~ '^[a-z]{2,8}$') THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN (
        WITH matching AS MATERIALIZED (
            SELECT c, b, c.created_at, c.id, c.name, c.starts_at, c.ends_at,
                shop.pricing_campaigns_identifier(t, c.campaign_identifier) AS identifier_text,
                shop.pricing_campaigns_external(t, c.id) AS external_id
            FROM public.promotion_campaign c
            LEFT JOIN public.promotion_campaign_budget b ON b.campaign_id = c.id AND b.deleted_at IS NULL
            WHERE c.deleted_at IS NULL
              AND c.id = shop.pid(t, shop.pricing_campaigns_external(t, c.id))
              AND shop.pricing_campaigns_handle(shop.pricing_campaigns_external(t, c.id))
              AND (identifier IS NULL OR shop.pricing_campaigns_identifier(t, c.campaign_identifier) = identifier)
              AND (currency IS NULL OR b.currency_code = currency)
              AND NOT EXISTS (
                  SELECT FROM unnest(needle) n
                  WHERE strpos(lower(coalesce(c.name, '')), lower(n)) = 0
                    AND strpos(lower(coalesce(c.description, '')), lower(n)) = 0
              )
        ), page AS (
            SELECT c, b, row_number() OVER (ORDER BY
                CASE WHEN sorter = 'id' THEN external_id END ASC,
                CASE WHEN sorter = '-id' THEN external_id END DESC,
                CASE WHEN sorter = 'name' THEN name END ASC,
                CASE WHEN sorter = '-name' THEN name END DESC,
                CASE WHEN sorter = 'campaign_identifier' THEN identifier_text END ASC,
                CASE WHEN sorter = '-campaign_identifier' THEN identifier_text END DESC,
                CASE WHEN sorter = 'starts_at' THEN starts_at END ASC NULLS LAST,
                CASE WHEN sorter = '-starts_at' THEN starts_at END DESC NULLS LAST,
                CASE WHEN sorter = 'ends_at' THEN ends_at END ASC NULLS LAST,
                CASE WHEN sorter = '-ends_at' THEN ends_at END DESC NULLS LAST,
                CASE WHEN sorter = 'created_at' THEN created_at END ASC,
                CASE WHEN sorter = '-created_at' THEN created_at END DESC,
                created_at, id) AS seq
            FROM matching
        )
        SELECT jsonb_build_object('campaigns', coalesce(
            (SELECT jsonb_agg(shop.pricing_campaigns_document(t, c, b, fields) ORDER BY seq)
                FROM page WHERE seq > page_offset AND seq <= page_offset + page_limit),
            '[]'::jsonb), 'count', (SELECT count(*) FROM matching), 'limit', page_limit, 'offset', page_offset)
    );
END $$;

CREATE FUNCTION shop.api_campaigns_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.pricing_campaigns_query(body, false);
    RETURN shop.pricing_campaigns_entry(t, rid, body->>'fields');
END $$;

CREATE FUNCTION shop.pricing_campaigns_stamp(value jsonb) RETURNS timestamptz
LANGUAGE plpgsql STABLE SET search_path = pg_catalog SET TimeZone = 'UTC' AS $$
DECLARE stamp text := value #>> '{}';
BEGIN
    IF stamp IS NULL THEN RETURN NULL; END IF;
    IF jsonb_typeof(value) <> 'string' OR stamp COLLATE "C" !~
       '^[1-9][0-9]{3}-[0-9]{2}-[0-9]{2}(T([01][0-9]|2[0-3]):[0-5][0-9](:([0-5][0-9]|60)([.][0-9]{1,9})?)?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])?)?$' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN stamp::timestamptz;
EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow OR invalid_time_zone_displacement_value THEN
    PERFORM shop.reject(400);
    RETURN NULL;
END $$;

CREATE FUNCTION shop.pricing_campaigns_draft(body jsonb, making boolean) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    budget jsonb := body->'budget';
    ceiling jsonb := budget->'limit';
    kind text := budget->>'type';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['id','name','campaign_identifier','description','starts_at','ends_at','budget','additional_data'] <> '{}'::jsonb
       OR (making AND NOT body ?& ARRAY['name','campaign_identifier'])
       OR (body ? 'id' AND (jsonb_typeof(body->'id') <> 'string' OR NOT shop.pricing_campaigns_handle(body->>'id')))
       OR EXISTS (SELECT FROM jsonb_each(body) AS item(k,v)
           WHERE k IN ('name','campaign_identifier')
             AND (jsonb_typeof(v) <> 'string' OR v #>> '{}' !~ '[^[:space:]]' OR octet_length(v #>> '{}') > 255))
       OR (body ? 'description' AND
           (jsonb_typeof(body->'description') NOT IN ('string','null') OR octet_length(body->>'description') > 1024)) THEN
        PERFORM shop.reject(400);
    END IF;
    IF budget IS NULL OR (making AND budget = 'null'::jsonb) THEN RETURN; END IF;
    IF jsonb_typeof(budget) <> 'object'
       OR budget - (CASE WHEN making THEN ARRAY['limit','type','currency_code','attribute'] ELSE ARRAY['limit'] END) <> '{}'::jsonb
       OR (ceiling IS NOT NULL AND ceiling <> 'null'::jsonb AND
           (jsonb_typeof(ceiling) <> 'number' OR ceiling::text COLLATE "C" !~ '^(0|[1-9][0-9]{0,7}|100000000)$'))
       OR (making AND (kind IS NULL OR kind NOT IN ('usage','spend','use_by_attribute','spend_by_attribute')))
       OR (kind IN ('usage','use_by_attribute') AND budget ? 'currency_code')
       OR (kind IN ('use_by_attribute','spend_by_attribute') AND
           (jsonb_typeof(budget->'attribute') IS DISTINCT FROM 'string' OR
            shop.pricing_budget_attribute(budget->>'attribute') IS NULL))
       OR (kind IN ('usage','spend') AND budget ? 'attribute')
       OR (kind IN ('spend','spend_by_attribute') AND (jsonb_typeof(budget->'currency_code') IS DISTINCT FROM 'string'
           OR (budget->>'currency_code') COLLATE "C" !~ '^[a-z]{2,8}$')) THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

CREATE FUNCTION shop.pricing_campaigns_write_fields() RETURNS text
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE selection jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
BEGIN
    IF jsonb_typeof(selection) <> 'object' OR selection - 'fields' <> '{}'::jsonb
       OR (selection ? 'fields' AND jsonb_typeof(selection->'fields') <> 'string') THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN selection->>'fields';
END $$;

CREATE FUNCTION shop.pricing_campaigns_create(t text, body jsonb, raw_fields text)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    external_id text := coalesce(body->>'id', left(shop.uid('procamp_'), 32));
    budget jsonb := body->'budget';
    ceiling numeric;
BEGIN
    PERFORM shop.pricing_lock_promotions(t);
    PERFORM shop.pricing_campaigns_draft(body, true);
    INSERT INTO public.promotion_campaign (id, name, description, campaign_identifier, starts_at, ends_at)
    VALUES (shop.pid(t, external_id), body->>'name', body->>'description', t || ':' || (body->>'campaign_identifier'),
            shop.pricing_campaigns_stamp(body->'starts_at'), shop.pricing_campaigns_stamp(body->'ends_at'));
    IF jsonb_typeof(budget) = 'object' THEN
        ceiling := (budget->>'limit')::numeric;
        INSERT INTO public.promotion_campaign_budget (id, campaign_id, type, "limit", raw_limit, currency_code, attribute)
        VALUES (shop.pid(t, left(shop.uid('probudg_'), 32)), shop.pid(t, external_id),
                budget->>'type', ceiling, shop.raw(ceiling), budget->>'currency_code', budget->>'attribute');
    END IF;
    RETURN shop.pricing_campaigns_entry(t, external_id, raw_fields);
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(409);
    RETURN NULL;
END $$;

CREATE FUNCTION shop.api_campaigns_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_campaigns_create(t, body, shop.pricing_campaigns_write_fields())
$$;

CREATE FUNCTION shop.api_post_campaigns_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    physical_id text := shop.pid(t, rid);
    budget jsonb := body->'budget';
    ceiling numeric;
    raw_fields text := shop.pricing_campaigns_write_fields();
BEGIN
    PERFORM shop.pricing_lock_promotions(t);
    IF NOT shop.pricing_campaigns_handle(rid) OR (body ? 'id' AND body->>'id' <> rid) THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM shop.pricing_campaigns_draft(body, false);
    UPDATE public.promotion_campaign SET
        name = coalesce(body->>'name', name),
        description = CASE WHEN body ? 'description' THEN body->>'description' ELSE description END,
        campaign_identifier = coalesce(t || ':' || (body->>'campaign_identifier'), campaign_identifier),
        starts_at = CASE WHEN body ? 'starts_at' THEN shop.pricing_campaigns_stamp(body->'starts_at') ELSE starts_at END,
        ends_at = CASE WHEN body ? 'ends_at' THEN shop.pricing_campaigns_stamp(body->'ends_at') ELSE ends_at END,
        updated_at = now()
    WHERE id = physical_id AND deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF budget ? 'limit' THEN
        ceiling := (budget->>'limit')::numeric;
        UPDATE public.promotion_campaign_budget
        SET "limit" = ceiling, raw_limit = shop.raw(ceiling), updated_at = now()
        WHERE campaign_id = physical_id AND deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
    END IF;
    RETURN shop.pricing_campaigns_entry(t, rid, raw_fields);
EXCEPTION WHEN unique_violation THEN
    PERFORM shop.reject(409);
    RETURN NULL;
END $$;

CREATE FUNCTION shop.api_delete_campaigns_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE physical_id text := shop.pid(t, rid);
BEGIN
    PERFORM shop.pricing_lock_promotions(t);
    IF NOT shop.pricing_campaigns_handle(rid) THEN PERFORM shop.reject(400); END IF;
    UPDATE public.promotion_campaign SET deleted_at = now(), updated_at = now()
    WHERE id = physical_id AND deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    UPDATE public.promotion_campaign_budget_usage SET deleted_at = now(), updated_at = now()
    WHERE deleted_at IS NULL AND budget_id IN (
        SELECT id FROM public.promotion_campaign_budget WHERE campaign_id = physical_id AND deleted_at IS NULL
    );
    UPDATE public.promotion_campaign_budget SET deleted_at = now(), updated_at = now()
    WHERE campaign_id = physical_id AND deleted_at IS NULL;
    UPDATE public.promotion SET campaign_id = NULL, updated_at = now()
    WHERE campaign_id = physical_id AND deleted_at IS NULL AND metadata->'_bloodline'->>'tenant' = t;
    RETURN jsonb_build_object('id', rid, 'object', 'campaign', 'deleted', true);
END $$;

CREATE FUNCTION shop.api_post_campaigns_id_promotions(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    physical_id text := shop.pid(t, rid);
    adding jsonb := coalesce(body->'add', body->'link', '[]'::jsonb);
    removing jsonb := coalesce(body->'remove', body->'unlink', '[]'::jsonb);
    add_keys text[];
    remove_keys text[];
    all_keys text[];
    promo public.promotion;
    locked integer := 0;
    raw_fields text := shop.pricing_campaigns_write_fields();
BEGIN
    PERFORM shop.pricing_lock_promotions(t);
    IF NOT shop.pricing_campaigns_handle(rid)
       OR jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['add','remove','link','unlink'] <> '{}'::jsonb
       OR (body ?| ARRAY['link','unlink'] AND
           (NOT body ?& ARRAY['link','unlink'] OR body ?| ARRAY['add','remove']))
       OR jsonb_typeof(adding) <> 'array' OR jsonb_typeof(removing) <> 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(adding) > 24 OR jsonb_array_length(removing) > 24
       OR jsonb_array_length(adding || removing) = 0
       OR EXISTS (SELECT FROM jsonb_array_elements(adding || removing) v
           WHERE jsonb_typeof(v) <> 'string' OR NOT shop.pricing_campaigns_handle(v #>> '{}'))
       OR (SELECT count(DISTINCT v) FROM jsonb_array_elements(adding || removing) v) <> jsonb_array_length(adding || removing) THEN
        PERFORM shop.reject(400);
    END IF;

    PERFORM FROM public.promotion_campaign WHERE id = physical_id AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    add_keys := ARRAY(SELECT shop.pricing_promos_key(t, v) FROM jsonb_array_elements_text(adding) v);
    remove_keys := ARRAY(SELECT shop.pricing_promos_key(t, v) FROM jsonb_array_elements_text(removing) v);
    all_keys := add_keys || remove_keys;
    IF array_position(all_keys, NULL) IS NOT NULL THEN PERFORM shop.reject(404); END IF;
    IF (SELECT count(DISTINCT k) FROM unnest(all_keys) k) <> cardinality(all_keys) THEN
        PERFORM shop.reject(400);
    END IF;

    FOR promo IN SELECT * FROM public.promotion p WHERE p.id = ANY(all_keys)
        AND p.deleted_at IS NULL AND p.metadata->'_bloodline'->>'tenant' = t ORDER BY p.id FOR UPDATE
    LOOP
        locked := locked + 1;
        IF promo.id = ANY(add_keys) AND promo.campaign_id IS NOT NULL AND promo.campaign_id <> physical_id THEN
            PERFORM shop.reject(404);
        END IF;
    END LOOP;
    IF locked <> cardinality(all_keys) THEN PERFORM shop.reject(404); END IF;

    UPDATE public.promotion SET campaign_id = NULL, updated_at = now()
    WHERE id = ANY(remove_keys) AND campaign_id = physical_id;
    UPDATE public.promotion SET campaign_id = physical_id, updated_at = now()
    WHERE id = ANY(add_keys) AND campaign_id IS NULL;

    IF (SELECT count(*) FROM public.promotion WHERE campaign_id = physical_id AND deleted_at IS NULL) > 128 THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.pricing_campaigns_entry(t, rid, raw_fields);
END $$;

GRANT SELECT, INSERT ON public.promotion_campaign, public.promotion_campaign_budget TO shop;
GRANT UPDATE (name, description, campaign_identifier, starts_at, ends_at, updated_at, deleted_at)
    ON public.promotion_campaign TO shop;
GRANT UPDATE ("limit", raw_limit, updated_at, deleted_at) ON public.promotion_campaign_budget TO shop;
GRANT SELECT (budget_id, deleted_at), UPDATE (deleted_at, updated_at)
    ON public.promotion_campaign_budget_usage TO shop;
GRANT SELECT ON public.promotion TO shop;
GRANT UPDATE (campaign_id, updated_at) ON public.promotion TO shop;
