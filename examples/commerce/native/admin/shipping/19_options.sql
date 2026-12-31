-- Native shipping options own their price sets through Medusa's link table.
-- The five-member legacy body uses hidden scaffolding to satisfy Medusa's
-- required zone and type references while preserving its public shape.
CREATE FUNCTION shop.shipping_option_external(t text, internal_id text) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE WHEN t = 'demo' THEN internal_id
                WHEN starts_with(internal_id, t || ':') THEN substr(internal_id, length(t) + 2)
           END
$$;

CREATE FUNCTION shop.shipping_option_keys(doc jsonb, allowed text[]) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN jsonb_typeof(doc) = 'object' THEN
        NOT EXISTS (SELECT FROM jsonb_object_keys(doc) k WHERE k <> ALL(allowed))
        ELSE false END
$$;

CREATE FUNCTION shop.shipping_option_item_id(doc jsonb, member text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_typeof(doc->member) = 'string'
        AND (doc->>member) COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}$', false)
$$;

CREATE FUNCTION shop.shipping_option_lock(t text, rid text) RETURNS public.shipping_option
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE held public.shipping_option;
BEGIN
    IF coalesce(rid, '') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN PERFORM shop.reject(400); END IF;
    SELECT o.* INTO held FROM public.shipping_option o
    WHERE o.id = shop.pid(t, rid) AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN held;
END;
$$;

CREATE FUNCTION shop.shipping_option_rule_document(t text, r public.shipping_option_rule) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT to_jsonb(r) || jsonb_build_object('id', shop.shipping_option_external(t, r.id),
        'shipping_option_id', shop.shipping_option_external(t, r.shipping_option_id),
        'operator', CASE WHEN shop.shipping_option_external(t, r.id) LIKE 'rule\_%' THEN upper(r.operator) ELSE r.operator END)
$$;

CREATE FUNCTION shop.shipping_option_document(t text, o public.shipping_option, fields text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    doc jsonb;
    widened jsonb;
    zone public.service_zone;
    profile public.shipping_profile;
    option_type public.shipping_option_type;
    provider jsonb;
    prices jsonb;
    price_set text;
    legacy boolean := o.service_zone_id = shop.pid(t, ':shipping-legacy');
BEGIN
    SELECT link.price_set_id INTO price_set
    FROM public.shipping_option_price_set link
    WHERE link.shipping_option_id = o.id AND link.deleted_at IS NULL;

    SELECT coalesce(jsonb_agg(
        to_jsonb(p) - 'raw_min_quantity' - 'raw_max_quantity' ||
        jsonb_build_object('id', shop.shipping_option_external(t, p.id),
            'price_set_id', shop.shipping_option_external(t, p.price_set_id),
            'region_id', priced.region_id, 'price_rules', priced.rules, 'price_list', NULL)
        ORDER BY p.created_at, p.id), '[]') INTO prices
    FROM public.price p
    CROSS JOIN LATERAL (
        SELECT max(r.value) FILTER (WHERE r.attribute = 'region_id') AS region_id,
            coalesce(jsonb_agg(to_jsonb(r) - 'priority' ||
                jsonb_build_object('id', shop.shipping_option_external(t, r.id),
                    'price_id', shop.shipping_option_external(t, r.price_id),
                    'price_set_id', shop.shipping_option_external(t, p.price_set_id),
                    'attribute', CASE WHEN r.attribute = 'item_total_ne' THEN 'item_total' ELSE r.attribute END,
                    'operator', CASE WHEN r.attribute = 'item_total_ne' THEN 'ne' ELSE r.operator END,
                    'value', to_jsonb(r.value))
                ORDER BY r.attribute, r.operator, r.id), '[]') AS rules
        FROM public.price_rule r WHERE r.price_id = p.id AND r.deleted_at IS NULL
    ) priced
    WHERE p.price_set_id = price_set AND p.deleted_at IS NULL;

    doc := jsonb_build_object('id', shop.shipping_option_external(t, o.id), 'name', o.name,
        'created_at', o.created_at, 'updated_at', o.updated_at);
    widened := jsonb_build_object('deleted_at', o.deleted_at, 'is_return', coalesce((o.metadata->>'is_return')::boolean,false),
        'country', o.metadata->>'legacy_country', 'currency', prices->0->>'currency_code',
        'amount', prices->0->'amount', 'price_set_id', shop.shipping_option_external(t, price_set),
        'type_id', CASE WHEN NOT legacy THEN shop.shipping_option_external(t, o.shipping_option_type_id) END);
    IF legacy THEN
        doc := doc || jsonb_build_object('country', widened->'country', 'currency', widened->'currency',
            'amount', widened->'amount');
    ELSE
        SELECT z.* INTO zone FROM public.service_zone z
        JOIN public.fulfillment_set s ON s.id = z.fulfillment_set_id AND s.metadata->>'tenant' = t
        WHERE z.id = o.service_zone_id;
        SELECT p.* INTO profile FROM public.shipping_profile p
        WHERE p.id = o.shipping_profile_id AND p.deleted_at IS NULL
          AND shop.shipping_registry_tenant(p.id) = t;
        SELECT k.* INTO option_type FROM public.shipping_option_type k
        WHERE k.id = o.shipping_option_type_id AND k.deleted_at IS NULL;
        SELECT to_jsonb(fp) || jsonb_build_object('name', CASE WHEN fp.id = 'manual_manual' THEN 'Manual Fulfillment'
            ELSE fp.id END, 'metadata', NULL) INTO provider
        FROM public.fulfillment_provider fp WHERE fp.id = o.provider_id;
        doc := doc || jsonb_build_object('price_type', o.price_type, 'prices', prices,
            'provider_id', o.provider_id, 'provider', provider,
            'service_zone_id', shop.shipping_option_external(t, o.service_zone_id),
            'service_zone', CASE WHEN zone.id IS NOT NULL THEN shop.shipping_zone_document(t, zone) - 'geo_zones' END,
            'shipping_profile_id', shop.shipping_option_external(t, o.shipping_profile_id),
            'shipping_profile', CASE WHEN profile.id IS NOT NULL THEN shop.shipping_profile_document(t, profile) END,
            'type', CASE WHEN option_type.id IS NOT NULL THEN shop.shipping_type_document(t, option_type) END,
            'data', o.data, 'metadata', o.metadata->'document',
            'rules', (SELECT coalesce(jsonb_agg(shop.shipping_option_rule_document(t, r) ORDER BY r.created_at, r.id), '[]')
                       FROM public.shipping_option_rule r
                       WHERE r.shipping_option_id = o.id AND r.deleted_at IS NULL
                       AND shop.shipping_option_external(t, r.id) NOT LIKE 'rule\_%'));
    END IF;
    IF left(fields, 1) IN ('+', ' ') THEN
        SELECT concat_ws(',', fields, string_agg(k, ',')) INTO fields FROM jsonb_object_keys(doc) k;
        fields := substr(fields, 2);
    END IF;
    IF fields IS NOT NULL THEN
        SELECT coalesce(jsonb_object_agg(x.key, x.value), '{}') INTO doc
        FROM jsonb_each(doc || widened) x
        WHERE x.key = ANY(string_to_array(fields, ','));
    END IF;
    RETURN doc;
END;
$$;

CREATE FUNCTION shop.shipping_option_filter(value jsonb) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN jsonb_typeof(value) = 'array' THEN ARRAY(SELECT * FROM jsonb_array_elements_text(value))
                ELSE ARRAY[value #>> '{}'] END
$$;

CREATE FUNCTION shop.shipping_option_query(body jsonb, listing boolean) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    filter_keys text[] := ARRAY['id','service_zone_id','shipping_profile_id','provider_id','shipping_option_type_id','stock_location_id'];
    key text;
    fields text := body->>'fields';
    allowed_fields text[] := ARRAY['id','name','price_type','prices','provider_id','provider','rules',
        'service_zone_id','service_zone','shipping_profile_id','shipping_profile','type','created_at',
        'updated_at','data','metadata','deleted_at','is_return','price_set_id','type_id','country','currency','amount'];
BEGIN
    IF NOT shop.shipping_option_keys(body, ARRAY['fields','with_deleted'] || CASE WHEN listing THEN
        ARRAY['id','service_zone_id','shipping_profile_id','provider_id','shipping_option_type_id',
            'stock_location_id','is_return','q','limit','offset'] ELSE ARRAY[]::text[] END)
       OR octet_length(body::text) > 8192
       OR EXISTS (SELECT FROM jsonb_each(body) k WHERE jsonb_typeof(k.value) <> 'string' AND NOT (k.key = ANY(filter_keys) AND jsonb_typeof(k.value) = 'array')) THEN
        PERFORM shop.reject(400);
    END IF;
    FOREACH key IN ARRAY filter_keys LOOP
        IF NOT body ? key THEN CONTINUE; END IF;
        IF jsonb_typeof(body->key) = 'array' THEN
            IF jsonb_array_length(body->key) NOT BETWEEN 1 AND 64 OR EXISTS (
                SELECT FROM jsonb_array_elements(body->key) v WHERE jsonb_typeof(v) <> 'string') THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
        IF EXISTS (SELECT FROM unnest(shop.shipping_option_filter(body->key)) v
            WHERE v = '' OR octet_length(v) > 64 OR
            (key <> 'provider_id' AND v COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$')) THEN
            PERFORM shop.reject(400);
        END IF;
    END LOOP;
    IF octet_length(body->>'q') > 256 THEN PERFORM shop.reject(400); END IF;
    IF left(fields, 1) IN ('+', ' ') THEN fields := substr(fields, 2); END IF;
    IF (body ? 'fields' AND (fields = '' OR EXISTS (
            SELECT FROM unnest(string_to_array(fields, ',')) f GROUP BY f HAVING f <> ALL(allowed_fields) OR count(*) > 1)))
       OR (body ? 'with_deleted' AND body->>'with_deleted' NOT IN ('true','false'))
       OR (body ? 'is_return' AND body->>'is_return' NOT IN ('true','false'))
       OR (body ? 'limit' AND body->>'limit' !~ '^[0-9]{1,3}$')
       OR (body ? 'offset' AND body->>'offset' !~ '^[0-9]{1,7}$') THEN PERFORM shop.reject(400); END IF;
    IF coalesce((body->>'limit')::int, 20) NOT BETWEEN 1 AND 100
       OR coalesce((body->>'offset')::int, 0) > 1000000 THEN PERFORM shop.reject(400); END IF;
END;
$$;

CREATE FUNCTION shop.api_get_shipping_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    page_size int;
    skip int;
    reply jsonb;
BEGIN
    PERFORM shop.shipping_option_query(body, true);
    page_size := coalesce((body->>'limit')::int, 20);
    skip := coalesce((body->>'offset')::int, 0);
    WITH matched AS MATERIALIZED (
        SELECT o FROM public.shipping_option o
        WHERE o.metadata->>'tenant' = t AND (o.deleted_at IS NULL OR (body->>'with_deleted' = 'true' AND o.service_zone_id <> shop.pid(t, ':shipping-legacy')))
          AND (NOT body ? 'id' OR shop.shipping_option_external(t, o.id) = ANY(shop.shipping_option_filter(body->'id')))
          AND (NOT body ? 'service_zone_id' OR shop.shipping_option_external(t, o.service_zone_id) = ANY(shop.shipping_option_filter(body->'service_zone_id')))
          AND (NOT body ? 'shipping_profile_id' OR shop.shipping_option_external(t, o.shipping_profile_id) = ANY(shop.shipping_option_filter(body->'shipping_profile_id')))
          AND (NOT body ? 'provider_id' OR o.provider_id = ANY(shop.shipping_option_filter(body->'provider_id')))
          AND (NOT body ? 'shipping_option_type_id' OR shop.shipping_option_external(t, o.shipping_option_type_id) = ANY(shop.shipping_option_filter(body->'shipping_option_type_id')))
          AND (NOT body ? 'stock_location_id' OR EXISTS (
            SELECT FROM public.service_zone z
            JOIN public.location_fulfillment_set l ON l.fulfillment_set_id = z.fulfillment_set_id AND l.deleted_at IS NULL
            JOIN public.stock_location s ON s.id = l.stock_location_id AND s.deleted_at IS NULL AND s.metadata->>'tenant' = t
            WHERE z.id = o.service_zone_id AND shop.shipping_option_external(t, s.id) = ANY(shop.shipping_option_filter(body->'stock_location_id'))))
          AND (NOT body ? 'is_return' OR coalesce(o.metadata->>'is_return','false') = body->>'is_return')
          AND strpos(lower(o.name), lower(coalesce(body->>'q',''))) > 0
    ), page AS (
        SELECT m.o FROM matched m ORDER BY (m.o).created_at DESC, (m.o).id LIMIT page_size OFFSET skip
    )
    SELECT jsonb_build_object('shipping_options',
        coalesce((SELECT jsonb_agg(shop.shipping_option_document(t, p.o, body->>'fields')
            ORDER BY (p.o).created_at DESC, (p.o).id) FROM page p), '[]'),
        'count', (SELECT count(*) FROM matched), 'offset', skip, 'limit', page_size) INTO reply;
    RETURN reply;
END;
$$;

CREATE FUNCTION shop.api_get_shipping_options_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE held public.shipping_option;
BEGIN
    PERFORM shop.shipping_option_query(body, false);
    SELECT o.* INTO held FROM public.shipping_option o
    WHERE o.id = shop.pid(t, rid) AND o.metadata->>'tenant' = t
      AND (o.deleted_at IS NULL OR (body->>'with_deleted' = 'true' AND o.service_zone_id <> shop.pid(t, ':shipping-legacy')));
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('shipping_option', shop.shipping_option_document(t, held, body->>'fields'));
END;
$$;

CREATE FUNCTION shop.shipping_option_legacy_support(t text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    hidden text := shop.pid(t, ':shipping-legacy');
    internal_name text := ':shipping-legacy:' || t;
BEGIN
    INSERT INTO public.fulfillment_set (id, name, type, metadata)
        VALUES (hidden, internal_name, 'shipping', jsonb_build_object('tenant',t))
        ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.service_zone (id, name, fulfillment_set_id)
        VALUES (hidden, internal_name, hidden) ON CONFLICT (id) DO NOTHING;
    INSERT INTO public.shipping_option_type (id, label, code)
        VALUES (hidden, 'Legacy shipping', internal_name) ON CONFLICT (id) DO NOTHING;
END;
$$;

CREATE FUNCTION shop.shipping_option_priced(t text, price_set text, lane jsonb, creating boolean) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    item jsonb;
    rule jsonb;
    previous public.price;
    candidate_id text;
    currency text;
    area text;
    area_currency text;
    parsed_amount numeric;
    rules jsonb;
    ids text[] := '{}';
    operators text[];
BEGIN
    IF jsonb_typeof(lane) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(lane) > 32 THEN PERFORM shop.reject(400); END IF;
    FOR item IN SELECT * FROM jsonb_array_elements(lane) LOOP
        IF NOT shop.shipping_option_keys(item, ARRAY['id','currency_code','region_id','amount','rules'])
            OR item = '{}' OR (item ? 'id' AND (creating OR NOT shop.shipping_option_item_id(item, 'id')))
            OR (item ? 'region_id' AND NOT shop.shipping_option_item_id(item, 'region_id'))
            OR (item ? 'currency_code' AND (jsonb_typeof(item->'currency_code') <> 'string'
                OR (item->>'currency_code') COLLATE "C" !~ '^[a-z]{3}$'))
            OR (item ? 'amount' AND (jsonb_typeof(item->'amount') <> 'number'
                OR item->>'amount' !~ '^[0-9]{1,9}$'))
            OR (NOT item ? 'id' AND (NOT item ? 'amount' OR NOT item ?| ARRAY['currency_code','region_id']))
            OR (item ?& ARRAY['currency_code','region_id'] AND (creating OR NOT item ? 'amount'))
            OR (item ? 'id' AND NOT item ?| ARRAY['currency_code','region_id','amount','rules']) THEN
            PERFORM shop.reject(400);
        END IF;
        parsed_amount := (item->>'amount')::numeric;
        IF parsed_amount > 100000000 THEN PERFORM shop.reject(400); END IF;
        currency := item->>'currency_code';
        area := item->>'region_id';
        IF area IS NOT NULL THEN
            SELECT r.currency_code INTO area_currency FROM public.region r
            WHERE r.id IN (shop.pid(t, area), CASE WHEN area = 'reg_us' THEN area END) AND r.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
            currency := coalesce(currency, area_currency);
        END IF;
        IF item ? 'id' THEN
            candidate_id := shop.pid(t, item->>'id');
            SELECT p.* INTO previous FROM public.price p
            WHERE p.id = candidate_id AND p.price_set_id = price_set AND p.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
            IF candidate_id = ANY(ids) THEN PERFORM shop.reject(400); END IF;
            parsed_amount := coalesce(parsed_amount, previous.amount);
            IF currency IS NULL THEN
                currency := previous.currency_code;
                SELECT r.value INTO area FROM public.price_rule r
                WHERE r.price_id = candidate_id AND r.attribute = 'region_id' AND r.deleted_at IS NULL;
            END IF;
        ELSE
            candidate_id := shop.pid(t, shop.uid('soprice_'));
        END IF;
        ids := array_append(ids, candidate_id);
        rules := coalesce(item->'rules','[]');
        IF jsonb_typeof(rules) <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(rules) > 8 THEN PERFORM shop.reject(400); END IF;
        operators := '{}';
        FOR rule IN SELECT * FROM jsonb_array_elements(rules) LOOP
            IF jsonb_typeof(rule) IS DISTINCT FROM 'object'
                OR rule->>'attribute' IS DISTINCT FROM 'item_total'
                OR coalesce(rule->>'operator','') NOT IN ('eq','gt','lt','gte','lte','ne')
                OR jsonb_typeof(rule->'value') IS DISTINCT FROM 'number'
                OR rule->>'value' !~ '^[0-9]{1,9}(\.[0-9]{1,6})?$'
                OR rule->>'operator' = ANY(operators) THEN PERFORM shop.reject(400); END IF;
            IF (rule->>'value')::numeric > 100000000 THEN PERFORM shop.reject(400); END IF;
            operators := array_append(operators, rule->>'operator');
        END LOOP;
        -- Medusa's price-rule constraint supports ordered comparisons and equality.
        -- Encode inequality as equality on a marked attribute within this example.
        IF item ? 'id' THEN
            UPDATE public.price p SET currency_code = currency, amount = parsed_amount,
                raw_amount = shop.raw(parsed_amount),
                rules_count = jsonb_array_length(rules) + (area IS NOT NULL)::int, updated_at = now()
            WHERE p.id = candidate_id;
            UPDATE public.price_rule r SET deleted_at = now(), updated_at = now()
            WHERE r.price_id = candidate_id AND r.deleted_at IS NULL;
        ELSE
            INSERT INTO public.price (id, price_set_id, currency_code, amount, raw_amount, rules_count, created_at)
                VALUES (candidate_id, price_set, currency, parsed_amount, shop.raw(parsed_amount),
                    jsonb_array_length(rules) + (area IS NOT NULL)::int, clock_timestamp());
        END IF;
        INSERT INTO public.price_rule (id, price_id, attribute, operator, value)
            SELECT shop.pid(t, shop.uid('soprule_')), candidate_id,
                CASE WHEN r->>'operator' = 'ne' THEN 'item_total_ne' ELSE 'item_total' END,
                CASE WHEN r->>'operator' = 'ne' THEN 'eq' ELSE r->>'operator' END, r->>'value'
            FROM jsonb_array_elements(rules) r;
        IF area IS NOT NULL THEN
            INSERT INTO public.price_rule (id, price_id, attribute, operator, value)
                VALUES (shop.pid(t, shop.uid('soprule_')), candidate_id, 'region_id', 'eq', area);
        END IF;
    END LOOP;

    UPDATE public.price_rule r SET deleted_at = now(), updated_at = now()
    FROM public.price p WHERE p.id = r.price_id AND p.price_set_id = price_set
      AND p.id <> ALL(ids) AND r.deleted_at IS NULL;
    UPDATE public.price p SET deleted_at = now(), updated_at = now()
    WHERE p.price_set_id = price_set AND p.id <> ALL(ids) AND p.deleted_at IS NULL;
END;
$$;

CREATE FUNCTION shop.shipping_option_rules(t text, oid text, lane jsonb, creating boolean) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    item jsonb;
    rule_id text;
    ids text[] := '{}';
BEGIN
    IF jsonb_typeof(lane) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(lane) > 32 THEN PERFORM shop.reject(400); END IF;
    FOR item IN SELECT * FROM jsonb_array_elements(lane) LOOP
        IF NOT shop.shipping_option_keys(item, ARRAY['id','attribute','operator','value'])
            OR (item ? 'id' AND (creating OR NOT shop.shipping_option_item_id(item, 'id')
                OR starts_with(item->>'id', 'rule_')))
            OR jsonb_typeof(item->'attribute') IS DISTINCT FROM 'string'
            OR btrim(item->>'attribute') = '' OR octet_length(item->>'attribute') > 64
            OR coalesce(item->>'operator','') NOT IN ('in','eq','ne','gt','gte','lt','lte','nin')
            OR coalesce(jsonb_typeof(item->'value'),'') NOT IN ('string','array')
            OR octet_length((item->'value')::text) > 4096 THEN PERFORM shop.reject(400); END IF;
        IF jsonb_typeof(item->'value') = 'array' THEN
            IF jsonb_array_length(item->'value') NOT BETWEEN 1 AND 16 OR EXISTS (
                SELECT FROM jsonb_array_elements(item->'value') v WHERE jsonb_typeof(v) <> 'string') THEN
                PERFORM shop.reject(400);
            END IF;
        END IF;
        rule_id := shop.pid(t, coalesce(item->>'id', shop.uid('sorule_')));
        IF rule_id = ANY(ids) THEN PERFORM shop.reject(400); END IF;
        ids := array_append(ids, rule_id);
        IF item ? 'id' THEN
            UPDATE public.shipping_option_rule r SET attribute = item->>'attribute',
                operator = item->>'operator', value = item->'value', updated_at = now()
            WHERE r.id = rule_id AND r.shipping_option_id = oid AND r.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
        ELSE
            INSERT INTO public.shipping_option_rule (id, shipping_option_id, attribute, operator, value, created_at)
                VALUES (rule_id, oid, item->>'attribute', item->>'operator', item->'value', clock_timestamp());
        END IF;
    END LOOP;
    UPDATE public.shipping_option_rule r SET deleted_at = now(), updated_at = now()
    WHERE r.shipping_option_id = oid AND r.deleted_at IS NULL AND r.id <> ALL(ids)
      AND shop.shipping_option_external(t, r.id) NOT LIKE 'rule\_%';
END;
$$;

CREATE FUNCTION shop.shipping_option_write(t text, who text, rid text, body jsonb, creating boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    legacy boolean := body ?| ARRAY['id','country','currency','amount'];
    held public.shipping_option;
    oid text;
    zone_id text;
    profile_id text;
    type_id text;
    provider text;
    price_set text;
    zone_set text;
    lane jsonb;
    member text;
    fields text := nullif(current_setting('shop.query', true), '')::jsonb->>'fields';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}' THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.shipping_option_query(coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'), false);
    IF NOT creating THEN
        held := shop.shipping_option_lock(t, rid);
        IF legacy <> (held.service_zone_id = shop.pid(t, ':shipping-legacy')) THEN PERFORM shop.reject(400); END IF;
    END IF;

    IF (creating OR body ? 'name') AND (jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR btrim(body->>'name') = '' OR octet_length(body->>'name') > 256) THEN PERFORM shop.reject(400); END IF;
    IF legacy THEN
        IF NOT shop.shipping_option_keys(body, ARRAY['id','name','country','currency','amount'])
            OR NOT shop.shipping_option_item_id(body, 'id')
            OR jsonb_typeof(body->'name') IS DISTINCT FROM 'string' OR btrim(body->>'name') = ''
            OR jsonb_typeof(body->'country') IS DISTINCT FROM 'string' OR (body->>'country') COLLATE "C" !~ '^[a-z]{2}$'
            OR jsonb_typeof(body->'currency') IS DISTINCT FROM 'string' OR (body->>'currency') COLLATE "C" !~ '^[a-z]{3}$'
            OR jsonb_typeof(body->'amount') IS DISTINCT FROM 'number' OR body->>'amount' !~ '^[0-9]{1,9}$'
            OR (NOT creating AND body->>'id' <> rid) THEN PERFORM shop.reject(400); END IF;
        rid := body->>'id';
        zone_id := shop.pid(t, ':shipping-legacy');
        type_id := zone_id;
        lane := jsonb_build_array(jsonb_build_object('currency_code', body->'currency', 'amount', body->'amount'));
        PERFORM shop.shipping_option_legacy_support(t);
    ELSE
        -- Medusa's create schema only names these three as required; provider_id and prices are
        -- checked by the same validator but are reported after them, so they stay a plain 400.
        IF creating THEN
            IF NOT body ?& ARRAY['service_zone_id','shipping_profile_id','price_type'] THEN
                PERFORM shop.refuse('invalid_data', 'Invalid request: ' || concat_ws('; ',
                    CASE WHEN NOT body ? 'service_zone_id' THEN 'Field ''service_zone_id'' is required' END,
                    CASE WHEN NOT body ? 'shipping_profile_id' THEN 'Field ''shipping_profile_id'' is required' END,
                    CASE WHEN NOT body ? 'price_type' THEN 'Field ''price_type'' is required' END));
            END IF;
            IF NOT body ?| ARRAY['type','type_id'] THEN
                PERFORM shop.refuse('invalid_data',
                    'Invalid request: Exactly one of ''type'' or ''type_id'' must be provided, but not both');
            END IF;
        ELSIF body ?& ARRAY['type','type_id'] THEN
            PERFORM shop.refuse('invalid_data',
                'Invalid request: Only one of ''type'' or ''type_id'' can be provided');
        END IF;
        IF body ?& ARRAY['type','type_id'] AND creating THEN
            PERFORM shop.refuse('invalid_data',
                'Invalid request: Exactly one of ''type'' or ''type_id'' must be provided, but not both');
        END IF;
        IF NOT shop.shipping_option_keys(body, ARRAY['name','shipping_profile_id','provider_id','price_type',
            'type','type_id','prices','rules','data','metadata'] || CASE WHEN creating THEN ARRAY['service_zone_id','is_return'] ELSE ARRAY[]::text[] END)
            OR (body ? 'is_return' AND jsonb_typeof(body->'is_return') <> 'boolean')
            OR (creating AND NOT body ?& ARRAY['service_zone_id','shipping_profile_id','price_type','provider_id','prices'])
            OR (body ? 'price_type' AND coalesce(body->>'price_type','') NOT IN ('flat','calculated'))
            OR (body ? 'type_id' AND NOT shop.shipping_option_item_id(body, 'type_id'))
            OR (body ?& ARRAY['type','type_id']) OR (creating AND NOT body ?| ARRAY['type','type_id'])
            OR (body ? 'service_zone_id' AND NOT shop.shipping_option_item_id(body, 'service_zone_id'))
            OR (body ? 'shipping_profile_id' AND NOT shop.shipping_option_item_id(body, 'shipping_profile_id'))
            OR (body ? 'provider_id' AND (jsonb_typeof(body->'provider_id') <> 'string'
                OR btrim(body->>'provider_id') = '' OR octet_length(body->>'provider_id') > 64)) THEN
            PERFORM shop.reject(400);
        END IF;
        FOREACH member IN ARRAY ARRAY['data','metadata'] LOOP
            IF body ? member THEN
                IF jsonb_typeof(body->member) <> 'object' OR octet_length((body->member)::text) > 8192 THEN PERFORM shop.reject(400); END IF;
                IF (SELECT count(*) FROM jsonb_object_keys(body->member)) > 32 THEN PERFORM shop.reject(400); END IF;
            END IF;
        END LOOP;
        IF creating THEN
            rid := shop.uid('so_');
            zone_id := shop.pid(t, body->>'service_zone_id');
            SELECT z.fulfillment_set_id INTO zone_set
            FROM public.service_zone z JOIN public.fulfillment_set s ON s.id = z.fulfillment_set_id
            WHERE z.id = zone_id AND z.deleted_at IS NULL AND s.deleted_at IS NULL AND s.metadata->>'tenant' = t
            FOR UPDATE OF z;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        ELSE
            zone_id := held.service_zone_id;
            SELECT z.fulfillment_set_id INTO zone_set FROM public.service_zone z WHERE z.id = zone_id;
        END IF;
        profile_id := coalesce(shop.pid(t, body->>'shipping_profile_id'), held.shipping_profile_id);
        IF body ? 'shipping_profile_id' THEN
            PERFORM FROM public.shipping_profile p
            WHERE p.id = profile_id AND p.deleted_at IS NULL AND shop.shipping_registry_tenant(p.id) = t FOR UPDATE;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        END IF;
        provider := coalesce(body->>'provider_id', held.provider_id);
        IF body ? 'provider_id' THEN
            -- Medusa rejects an unattached provider on the option document, not the route.
            PERFORM FROM public.fulfillment_provider p
            WHERE p.id = provider AND p.is_enabled AND p.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.refuse('invalid_data',
                'Providers (' || provider || ') are not enabled for the service location'); END IF;

            -- A set attached to a location may only use providers attached to that location.
            IF EXISTS (SELECT FROM public.location_fulfillment_set link
                        WHERE link.fulfillment_set_id = zone_set AND link.deleted_at IS NULL)
              AND NOT EXISTS (SELECT FROM public.location_fulfillment_set link
                    JOIN public.location_fulfillment_provider lp ON lp.stock_location_id = link.stock_location_id
                       AND lp.fulfillment_provider_id = provider AND lp.deleted_at IS NULL
                    JOIN public.stock_location s ON s.id = link.stock_location_id AND s.deleted_at IS NULL
                       AND s.metadata->>'tenant' = t
                    WHERE link.fulfillment_set_id = zone_set AND link.deleted_at IS NULL) THEN PERFORM shop.reject(400); END IF;
        END IF;
        IF body ? 'type' THEN
            IF NOT shop.shipping_option_keys(body->'type', ARRAY['label','description','code']) THEN PERFORM shop.reject(400); END IF;
            type_id := shop.pid(t,
                shop.api_post_shipping_option_types(t, who, '', '', '', body->'type')->'shipping_option_type'->>'id');
        ELSIF body ? 'type_id' THEN
            type_id := shop.pid(t, body->>'type_id');
            PERFORM FROM public.shipping_option_type k WHERE k.id = type_id AND k.deleted_at IS NULL FOR UPDATE;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        ELSE
            type_id := held.shipping_option_type_id;
        END IF;
        lane := body->'prices';
    END IF;

    oid := shop.pid(t, rid);
    IF creating THEN
        INSERT INTO public.shipping_option (id, name, service_zone_id, shipping_profile_id, shipping_option_type_id,
            provider_id, price_type, data, metadata)
        VALUES (oid, body->>'name', zone_id, profile_id, type_id, provider, coalesce(body->>'price_type','flat'),
            body->'data', jsonb_build_object('tenant',t,'document',body->'metadata','is_return',coalesce(body->'is_return','false'::jsonb),'legacy_country',body->'country'))
        ON CONFLICT (id) DO UPDATE SET name = EXCLUDED.name, metadata = EXCLUDED.metadata,
            updated_at = now(), deleted_at = NULL
        WHERE legacy AND shipping_option.deleted_at IS NOT NULL AND shipping_option.service_zone_id = zone_id
          AND shipping_option.metadata->>'tenant' = t
        RETURNING * INTO held;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
        price_set := shop.pid(t, shop.uid('priceset_'));
        INSERT INTO public.price_set (id) VALUES (price_set);
        INSERT INTO public.shipping_option_price_set (id, shipping_option_id, price_set_id)
            VALUES (shop.uid('sops_'), oid, price_set);
    ELSE
        UPDATE public.shipping_option o SET name = coalesce(body->>'name', o.name), provider_id = provider,
            shipping_profile_id = profile_id, shipping_option_type_id = type_id,
            price_type = coalesce(body->>'price_type', o.price_type), data = coalesce(body->'data', o.data),
            metadata = CASE WHEN legacy THEN jsonb_set(o.metadata, '{legacy_country}', body->'country')
                            WHEN body ? 'metadata' THEN jsonb_set(o.metadata, '{document}', body->'metadata')
                            ELSE o.metadata END, updated_at = now()
        WHERE o.id = oid RETURNING * INTO held;
        SELECT link.price_set_id INTO price_set FROM public.shipping_option_price_set link
        WHERE link.shipping_option_id = oid AND link.deleted_at IS NULL;
    END IF;

    IF lane IS NOT NULL THEN PERFORM shop.shipping_option_priced(t, price_set, lane, creating); END IF;
    IF body ? 'rules' THEN PERFORM shop.shipping_option_rules(t, oid, body->'rules', creating); END IF;
    RETURN jsonb_build_object('shipping_option', shop.shipping_option_document(t, held, fields));
END;
$$;

CREATE FUNCTION shop.api_post_shipping_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SET search_path = pg_catalog AS $$
    SELECT shop.shipping_option_write(t, who, rid, body, true)
$$;

CREATE FUNCTION shop.api_post_shipping_options_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SET search_path = pg_catalog AS $$
    SELECT shop.shipping_option_write(t, who, rid, body, false)
$$;

CREATE FUNCTION shop.api_delete_shipping_options_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE held public.shipping_option := shop.shipping_option_lock(t, rid);
BEGIN
    UPDATE public.shipping_option_rule SET deleted_at = now(), updated_at = now()
    WHERE shipping_option_id = held.id AND deleted_at IS NULL AND shop.shipping_option_external(t, id) LIKE 'rule\_%';
    IF held.service_zone_id = shop.pid(t, ':shipping-legacy') THEN
        UPDATE public.price_rule r SET deleted_at = now(), updated_at = now()
        FROM public.price p JOIN public.shipping_option_price_set link
            ON link.price_set_id = p.price_set_id AND link.deleted_at IS NULL
        WHERE r.price_id = p.id AND link.shipping_option_id = held.id AND r.deleted_at IS NULL;
        UPDATE public.price p SET deleted_at = now(), updated_at = now()
        FROM public.shipping_option_price_set link
        WHERE link.price_set_id = p.price_set_id AND link.shipping_option_id = held.id
          AND p.deleted_at IS NULL AND link.deleted_at IS NULL;
        UPDATE public.price_set ps SET deleted_at = now(), updated_at = now()
        FROM public.shipping_option_price_set link
        WHERE link.price_set_id = ps.id AND link.shipping_option_id = held.id AND link.deleted_at IS NULL;
        UPDATE public.shipping_option_price_set SET deleted_at = now(), updated_at = now()
        WHERE shipping_option_id = held.id AND deleted_at IS NULL;
    END IF;
    UPDATE public.shipping_option SET deleted_at = now(), updated_at = now() WHERE id = held.id;
    RETURN jsonb_build_object('id', rid, 'object', 'shipping_option', 'deleted', true);
END;
$$;

CREATE FUNCTION shop.shipping_batch_condition(item jsonb, revising boolean) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    attribute text := item->>'attribute';
    comparison text := item->>'operator';
    target jsonb := item->'value';
    is_set boolean := comparison IN ('IN','NIN');
    values_array jsonb;
    element jsonb;
    value text;
BEGIN
    IF NOT shop.shipping_option_keys(item, ARRAY['attribute','operator','value','id'])
        OR (item ? 'id') <> revising
        OR (revising AND (jsonb_typeof(item->'id') <> 'string' OR (item->>'id') COLLATE "C" !~ '^rule_[0-9a-f]{32}$'))
        OR coalesce(attribute,'') NOT IN ('country','currency','item_total')
        OR coalesce(comparison,'') NOT IN ('EQ','NE','IN','NIN','GT','LT')
        OR (attribute = 'item_total' AND comparison NOT IN ('EQ','GT','LT'))
        OR (attribute <> 'item_total' AND comparison NOT IN ('EQ','NE','IN','NIN'))
        OR jsonb_typeof(target) IS DISTINCT FROM (CASE WHEN is_set THEN 'array' ELSE 'string' END) THEN
        PERFORM shop.reject(400);
    END IF;
    values_array := CASE WHEN is_set THEN target ELSE jsonb_build_array(target) END;
    IF jsonb_array_length(values_array) NOT BETWEEN 1 AND 4 THEN PERFORM shop.reject(400); END IF;
    FOR element IN SELECT * FROM jsonb_array_elements(values_array) LOOP
        value := element #>> '{}';
        IF jsonb_typeof(element) <> 'string' OR
           (attribute = 'country' AND value COLLATE "C" !~ '^[a-z]{2}$') OR
           (attribute = 'currency' AND value COLLATE "C" !~ '^[a-z]{3}$') OR
           (attribute = 'item_total' AND value !~ '^(0|[1-9][0-9]{0,8})$') THEN PERFORM shop.reject(400); END IF;
        IF attribute = 'item_total' AND value::numeric > 100000000 THEN PERFORM shop.reject(400); END IF;
    END LOOP;
    IF is_set THEN
        SELECT jsonb_agg(DISTINCT v ORDER BY v) INTO target FROM jsonb_array_elements(values_array) v;
        IF jsonb_array_length(target) <> jsonb_array_length(values_array) THEN PERFORM shop.reject(400); END IF;
    END IF;
    RETURN item || jsonb_build_object('operator', lower(comparison), 'value', target);
END;
$$;

CREATE FUNCTION shop.api_shippingrules_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    held public.shipping_option;
    add jsonb := coalesce(body->'create', '[]');
    revise jsonb := coalesce(body->'update', '[]');
    drop_ids jsonb := coalesce(body->'delete', '[]');
    creates jsonb := '[]';
    updates jsonb := '[]';
    created jsonb := '[]';
    updated jsonb := '[]';
    item jsonb;
    rule public.shipping_option_rule;
    named text[] := '{}';
    dropping text[] := '{}';
    internal_id text;
    owner text;
    missing boolean := false;
BEGIN
    -- The batch route resolves the option before it reads the batch, so a missing option is a
    -- rejected relation rather than a bare 404. The id shape is tested first so the phrase never
    -- carries an unbounded caller value.
    IF (coalesce(rid, '') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$') THEN
        PERFORM shop.reject(400);
    ELSIF NOT EXISTS (SELECT FROM public.shipping_option WHERE id = shop.pid(t, rid)) THEN
        PERFORM shop.refuse('not_found',
            'You tried to set relationship shipping_option_id: ' || rid || ', but such entity does not exist');
    END IF;
    IF NOT shop.shipping_option_keys(body, ARRAY['create','update','delete'])
        OR jsonb_typeof(add) <> 'array' OR jsonb_typeof(revise) <> 'array' OR jsonb_typeof(drop_ids) <> 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(add) > 6 OR jsonb_array_length(revise) > 6 OR jsonb_array_length(drop_ids) > 8
        OR add || revise || drop_ids = '[]' THEN PERFORM shop.reject(400); END IF;
    FOR item IN SELECT * FROM jsonb_array_elements(add) LOOP
        creates := creates || shop.shipping_batch_condition(item, false);
    END LOOP;
    FOR item IN SELECT * FROM jsonb_array_elements(revise) LOOP
        updates := updates || shop.shipping_batch_condition(item, true);
        named := array_append(named, shop.pid(t, item->>'id'));
    END LOOP;
    FOR item IN SELECT * FROM jsonb_array_elements(drop_ids) LOOP
        IF jsonb_typeof(item) <> 'string' OR (item #>> '{}') COLLATE "C" !~ '^rule_[0-9a-f]{32}$' THEN PERFORM shop.reject(400); END IF;
        internal_id := shop.pid(t, item #>> '{}');
        named := array_append(named, internal_id);
        dropping := array_append(dropping, internal_id);
    END LOOP;
    IF EXISTS (SELECT FROM unnest(named) n GROUP BY n HAVING count(*) > 1)
        OR EXISTS (SELECT FROM jsonb_array_elements(creates || updates) v
            GROUP BY v - 'id' HAVING count(*) > 1) THEN PERFORM shop.reject(400); END IF;

    held := shop.shipping_option_lock(t, rid);
    FOREACH internal_id IN ARRAY named LOOP
        SELECT o.id INTO owner FROM public.shipping_option_rule r
        JOIN public.shipping_option o ON o.id = r.shipping_option_id AND o.deleted_at IS NULL AND o.metadata->>'tenant' = t
        WHERE r.id = internal_id AND r.deleted_at IS NULL;
        IF owner <> held.id THEN PERFORM shop.reject(409); END IF;
        IF owner IS NULL THEN missing := true; END IF;
    END LOOP;
    IF missing THEN PERFORM shop.reject(404); END IF;
    IF EXISTS (SELECT FROM public.shipping_option_rule r
            JOIN jsonb_array_elements(creates || updates) v
            ON r.attribute = v->>'attribute' AND r.operator = v->>'operator' AND r.value = v->'value'
            WHERE r.shipping_option_id = held.id AND r.deleted_at IS NULL
              AND shop.shipping_option_external(t, r.id) LIKE 'rule\_%' AND r.id <> ALL(named)) THEN
        PERFORM shop.reject(409);
    END IF;
    IF (SELECT count(*) FROM public.shipping_option_rule r
        WHERE r.shipping_option_id = held.id AND r.deleted_at IS NULL
          AND shop.shipping_option_external(t, r.id) LIKE 'rule\_%')
        + jsonb_array_length(creates) - cardinality(dropping) > 12 THEN PERFORM shop.reject(400); END IF;

    UPDATE public.shipping_option_rule r SET deleted_at = now(), updated_at = now()
    WHERE r.shipping_option_id = held.id AND r.id = ANY(dropping);
    FOR item IN SELECT * FROM jsonb_array_elements(updates) LOOP
        UPDATE public.shipping_option_rule r SET attribute = item->>'attribute',
            operator = item->>'operator', value = item->'value', updated_at = now()
        WHERE r.id = shop.pid(t, item->>'id') AND r.shipping_option_id = held.id RETURNING r.* INTO rule;
        updated := updated || (shop.shipping_option_rule_document(t, rule) - ARRAY['deleted_at','shipping_option_id']);
    END LOOP;
    FOR item IN SELECT * FROM jsonb_array_elements(creates) LOOP
        INSERT INTO public.shipping_option_rule (id, attribute, operator, value, shipping_option_id)
        VALUES (shop.pid(t, shop.uid('rule_')), item->>'attribute', item->>'operator', item->'value', held.id)
        RETURNING * INTO rule;
        created := created || (shop.shipping_option_rule_document(t, rule) - ARRAY['deleted_at','shipping_option_id']);
    END LOOP;
    RETURN jsonb_build_object('created', created, 'updated', updated, 'deleted',
        jsonb_build_object('ids', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', v) ORDER BY v), '[]')
            FROM jsonb_array_elements_text(drop_ids) v), 'object', 'shipping_option_rule', 'deleted', true));
END;
$$;

GRANT SELECT, INSERT ON public.shipping_option, public.shipping_option_rule, public.shipping_option_price_set,
    public.price_rule, public.shipping_option_type, public.fulfillment_set, public.service_zone TO shop;
GRANT SELECT ON public.fulfillment_provider, public.location_fulfillment_provider,
    public.location_fulfillment_set, public.stock_location TO shop;
GRANT UPDATE (name, provider_id, shipping_profile_id, shipping_option_type_id, price_type, data,
    metadata, updated_at, deleted_at) ON public.shipping_option TO shop;
GRANT UPDATE (attribute, operator, value, updated_at, deleted_at) ON public.shipping_option_rule TO shop;
GRANT UPDATE (updated_at, deleted_at) ON public.shipping_option_price_set, public.price_rule, public.price_set TO shop;
GRANT UPDATE (currency_code, rules_count, deleted_at) ON public.price TO shop;
