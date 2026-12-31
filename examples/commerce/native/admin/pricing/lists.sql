-- The Medusa list owns both the catalog prices and quantity tiers. Native metadata
-- keeps the tenant and the caller's metadata in separate keys.
CREATE FUNCTION shop.pricing_lists_row(t text, rid text, writing boolean)
RETURNS public.price_list LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.price_list;
BEGIN
    IF coalesce(rid, '') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF writing THEN
        SELECT * INTO entry FROM public.price_list l
        WHERE l.id = shop.pid(t, 'price_list_' || rid)
          AND l.metadata->>'tenant' = t AND l.deleted_at IS NULL FOR UPDATE;
    ELSE
        SELECT * INTO entry FROM public.price_list l
        WHERE l.id = shop.pid(t, 'price_list_' || rid)
          AND l.metadata->>'tenant' = t AND l.deleted_at IS NULL;
    END IF;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN entry;
END;
$$;

CREATE FUNCTION shop.pricing_lists_stamp(value timestamptz)
RETURNS text LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT to_char(value AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')
$$;

CREATE FUNCTION shop.pricing_lists_instant(value jsonb)
RETURNS timestamptz LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    raw text := value #>> '{}';
BEGIN
    IF raw IS NULL THEN RETURN NULL; END IF;
    IF jsonb_typeof(value) <> 'string' OR raw COLLATE "C" !~
        '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]{1,6})?(Z|[+-]([01][0-9]|2[0-3]):[0-5][0-9])$' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN raw::timestamptz;
EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN
    PERFORM shop.reject(400);
    RETURN NULL;
END;
$$;

CREATE FUNCTION shop.pricing_lists_num(doc jsonb, key text, minimum numeric, maximum numeric)
RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    raw text := doc->>key;
BEGIN
    IF jsonb_typeof(doc->key) IS DISTINCT FROM 'number'
        OR raw COLLATE "C" !~ '^[0-9]{1,9}$' THEN PERFORM shop.reject(400); END IF;
    IF raw::numeric NOT BETWEEN minimum AND maximum THEN PERFORM shop.reject(400); END IF;
    RETURN raw::numeric;
END;
$$;

CREATE FUNCTION shop.pricing_lists_page(body jsonb, key text, fallback integer, minimum integer, maximum integer)
RETURNS integer LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    raw text := body->>key;
BEGIN
    IF NOT body ? key THEN RETURN fallback; END IF;
    IF coalesce(raw, '') COLLATE "C" !~ '^[0-9]{1,7}$' THEN PERFORM shop.reject(400); END IF;
    IF raw::integer NOT BETWEEN minimum AND maximum THEN PERFORM shop.reject(400); END IF;
    RETURN raw::integer;
END;
$$;

CREATE FUNCTION shop.pricing_lists_catalog_prices(list_key text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('product_id', p.title,
        'price', trim_scale(p.amount * 100)) ORDER BY p.title), '[]'::jsonb)
    FROM public.price p WHERE p.price_list_id = list_key AND p.deleted_at IS NULL
$$;

CREATE FUNCTION shop.pricing_lists_tier_handle(variant_key text, region_key text, minimum numeric, currency text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT 'tp_' || variant_key || '.' || coalesce(region_key, '-') || '.' || minimum
        || CASE WHEN currency = 'usd' THEN '' ELSE '.' || currency END
$$;

CREATE FUNCTION shop.pricing_lists_tiers(list_key text)
RETURNS TABLE (handle text, price_id text, document jsonb, variant_id text,
    region_id text, minimum numeric, maximum numeric, amount numeric, currency_code text)
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT tier.key,
        p.id,
        jsonb_build_object(
            'id', tier.key,
            'currency_code', p.currency_code, 'amount', p.amount, 'min_quantity', p.min_quantity,
            'max_quantity', p.max_quantity, 'created_at', shop.pricing_lists_stamp(p.created_at),
            'updated_at', shop.pricing_lists_stamp(p.updated_at), 'deleted_at', NULL,
            'variant_id', p.title,
            'rules', CASE WHEN region.value IS NULL THEN '{}'::jsonb
                ELSE jsonb_build_object('region_id', region.value) END,
            'price_set', jsonb_build_object('id', p.price_set_id,
                'variant', jsonb_build_object('id', p.title)),
            'price_rules', CASE WHEN region.value IS NULL THEN '[]'::jsonb ELSE
                jsonb_build_array(jsonb_build_object('attribute', 'region_id', 'value', region.value)) END),
        p.title, region.value, p.min_quantity, p.max_quantity, p.amount, p.currency_code
    FROM public.price p
    LEFT JOIN public.price_rule region ON region.price_id = p.id AND region.attribute = 'region_id'
         AND region.operator = 'eq' AND region.deleted_at IS NULL
    CROSS JOIN LATERAL (
        SELECT shop.pricing_lists_tier_handle(p.title, region.value, p.min_quantity, p.currency_code) AS key
    ) tier
    WHERE p.price_list_id = list_key AND p.deleted_at IS NULL
$$;

CREATE FUNCTION shop.pricing_lists_pick(requested text, defaults text[], offered text[], mode text)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    chosen text[] := ARRAY[]::text[];
    seen text[] := ARRAY[]::text[];
    field text;
    additions text[];
BEGIN
    IF requested IS NULL THEN RETURN defaults; END IF;
    IF requested = '' OR octet_length(requested) > 1024 THEN PERFORM shop.reject(400); END IF;
    IF left(requested, 1) IN ('+', ' ') THEN
        chosen := defaults;
        requested := substr(requested, 2);
    END IF;
    FOREACH field IN ARRAY string_to_array(requested, ',') LOOP
        IF field = '' OR field = ANY(seen) THEN PERFORM shop.reject(400); END IF;
        seen := array_append(seen, field);
        IF field = ANY(offered) THEN
            additions := ARRAY[field];
        ELSIF mode = 'list' AND field IN ('price_list_rules', 'price_list_rules.attribute', 'price_list_rules.value') THEN
            additions := ARRAY['rules'];
        ELSIF mode = 'list' AND left(field, 7) = 'prices.' THEN
            additions := ARRAY['prices'];
            PERFORM shop.pricing_lists_pick(substr(field, 8), ARRAY[]::text[],
                ARRAY['*','id','amount','currency_code','min_quantity','max_quantity','created_at',
                      'updated_at','deleted_at','variant_id','rules'], 'price');
        ELSIF mode = 'price' AND field IN ('price_set.*','price_set.id','price_set.variant',
              'price_set.variant.*','price_set.variant.id','price_set','price_rules',
              'price_rules.*','price_rules.attribute','price_rules.value') THEN
            additions := ARRAY[split_part(field, '.', 1)];
        ELSE
            PERFORM shop.reject(400);
        END IF;
        chosen := chosen || additions;
    END LOOP;
    IF cardinality(chosen) = 0 THEN PERFORM shop.reject(400); END IF;
    RETURN chosen;
END;
$$;

CREATE FUNCTION shop.pricing_lists_project(doc jsonb, keys text[])
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_object_agg(key, value), '{}'::jsonb) FROM jsonb_each(doc)
    WHERE key = ANY(keys)
$$;

CREATE FUNCTION shop.pricing_lists_tier_fields(requested text)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    fields text[] := ARRAY['id','amount','currency_code','min_quantity','max_quantity',
        'created_at','updated_at','deleted_at','variant_id','rules'];
    part text;
    nested text[] := ARRAY['id'];
    picked text[];
BEGIN
    FOREACH part IN ARRAY string_to_array(coalesce(requested, 'prices'), ',') LOOP
        part := ltrim(part, '+ ');
        IF part IN ('prices', 'prices.*') THEN RETURN fields; END IF;
        IF left(part,7) <> 'prices.' THEN CONTINUE; END IF;
        picked := shop.pricing_lists_pick(substr(part, 8), fields, fields, 'price');
        nested := nested || CASE picked[1] WHEN 'price_set' THEN ARRAY['variant_id']
            WHEN 'price_rules' THEN ARRAY['rules'] ELSE picked END;
    END LOOP;
    RETURN nested;
END;
$$;

CREATE FUNCTION shop.pricing_lists_doc(entry public.price_list, requested text, additive boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    doc jsonb;
    prices jsonb;
    defaults text[] := ARRAY['id','title','description','status','type','starts_at','ends_at',
        'created_at','updated_at','deleted_at','metadata','rules'];
    keys text[];
    names text[];
BEGIN
    IF entry.metadata ? 'catalog_currency' THEN
        RETURN jsonb_build_object('id', entry.metadata->>'external_id', 'name', entry.title,
            'currency', entry.metadata->>'catalog_currency', 'description', entry.description,
            'status', CASE entry.status WHEN 'draft' THEN 'inactive' ELSE 'active' END,
            'metadata', entry.metadata->'document', 'created_at', shop.pricing_lists_stamp(entry.created_at),
            'updated_at', shop.pricing_lists_stamp(entry.updated_at),
            'prices', shop.pricing_lists_catalog_prices(entry.id));
    END IF;
    keys := shop.pricing_lists_pick(requested, defaults, defaults || ARRAY['prices'], 'list');
    IF additive THEN keys := keys || defaults; END IF;
    doc := jsonb_build_object('id', entry.metadata->>'external_id', 'title', entry.title,
        'description', entry.description, 'status', entry.status, 'type', entry.type,
        'starts_at', shop.pricing_lists_stamp(entry.starts_at), 'ends_at', shop.pricing_lists_stamp(entry.ends_at),
        'created_at', shop.pricing_lists_stamp(entry.created_at), 'updated_at', shop.pricing_lists_stamp(entry.updated_at),
        'deleted_at', NULL, 'metadata', entry.metadata->'document', 'rules', coalesce((
            SELECT jsonb_object_agg(r.attribute, r.value) FROM public.price_list_rule r
            WHERE r.price_list_id = entry.id AND r.deleted_at IS NULL), '{}'::jsonb));
    IF 'prices' = ANY(keys) THEN
        names := shop.pricing_lists_tier_fields(requested);
        SELECT coalesce(jsonb_agg(shop.pricing_lists_project(p.document, names)
            ORDER BY p.variant_id, p.minimum, p.region_id NULLS FIRST, p.amount), '[]'::jsonb)
        INTO prices FROM shop.pricing_lists_tiers(entry.id) p;
        doc := doc || jsonb_build_object('prices', prices);
    END IF;
    RETURN shop.pricing_lists_project(doc, keys);
END;
$$;

CREATE FUNCTION shop.pricing_lists_anchor(t text, external_key text, catalog boolean)
RETURNS text LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    found_set text;
BEGIN
    SELECT s.id INTO found_set
    FROM public.product p
    JOIN public.product_variant v ON v.product_id = p.id AND v.deleted_at IS NULL
    JOIN public.product_variant_price_set link ON link.variant_id = v.id AND link.deleted_at IS NULL
    JOIN public.price_set s ON s.id = link.price_set_id AND s.deleted_at IS NULL
    WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND
        CASE WHEN catalog THEN p.id = shop.pid(t, external_key) AND v.id = 'variant_' || p.id
             ELSE external_key IN (v.id, v.metadata->>'external_id', shop.pid(t, v.metadata->>'external_id'))
                OR v.id = shop.pid(t, external_key) END
    ORDER BY v.id, s.id LIMIT 1;
    IF found_set IS NULL THEN PERFORM shop.reject(404); END IF;
    RETURN found_set;
END;
$$;

CREATE FUNCTION shop.pricing_lists_catalog_item(data jsonb)
RETURNS text LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(data) IS DISTINCT FROM 'object'
       OR data - ARRAY['product_id', 'price'] <> '{}'::jsonb
       OR jsonb_typeof(data->'product_id') IS DISTINCT FROM 'string'
       OR (data->>'product_id') COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM shop.pricing_lists_num(data, 'price', 0, 100000000);
    RETURN data->>'product_id';
END;
$$;

CREATE FUNCTION shop.pricing_lists_tier_input(data jsonb, patch boolean)
RETURNS jsonb LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := data - 'id';
    minimum numeric := 1;
    maximum numeric := 0;
BEGIN
    IF jsonb_typeof(data) IS DISTINCT FROM 'object'
        OR result - ARRAY['amount','currency_code','variant_id','min_quantity','max_quantity','rules'] <> '{}'::jsonb
        OR (NOT patch AND (data ? 'id' OR NOT data ?& ARRAY['amount','variant_id'])) THEN
        PERFORM shop.reject(400);
    END IF;
    IF data ? 'variant_id' AND (jsonb_typeof(data->'variant_id') IS DISTINCT FROM 'string'
        OR (data->>'variant_id') COLLATE "C" !~ '^[a-z0-9_:-]{1,129}$') THEN
        PERFORM shop.reject(400);
    END IF;
    IF data ? 'currency_code' AND (jsonb_typeof(data->'currency_code') IS DISTINCT FROM 'string'
        OR (data->>'currency_code') COLLATE "C" !~ '^[a-z]{3}$') THEN
        PERFORM shop.reject(400);
    END IF;
    IF data ? 'amount' THEN
        IF jsonb_typeof(data->'amount') IS DISTINCT FROM 'number' OR
            (data->>'amount') COLLATE "C" !~ '^[0-9]{1,7}(\.[0-9]{1,2})?$' THEN
            PERFORM shop.reject(400);
        END IF;
        IF (data->>'amount')::numeric > 1000000 THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF data ? 'min_quantity' THEN
        minimum := shop.pricing_lists_num(data, 'min_quantity', 1, 999999999);
    END IF;
    IF data ? 'max_quantity' THEN
        maximum := shop.pricing_lists_num(data, 'max_quantity', CASE WHEN patch THEN 1 ELSE 0 END, 999999999);
    END IF;
    IF data ? 'rules' AND (jsonb_typeof(data->'rules') IS DISTINCT FROM 'object'
        OR (data->'rules') - 'region_id' <> '{}'::jsonb OR
        jsonb_typeof(data#>'{rules,region_id}') IS DISTINCT FROM 'string' OR
        (data#>>'{rules,region_id}') COLLATE "C" !~ '^[a-z0-9_-]{1,64}$') THEN
        PERFORM shop.reject(400);
    END IF;
    IF NOT patch THEN
        IF maximum <> 0 AND maximum < minimum THEN PERFORM shop.reject(400); END IF;
        result := jsonb_build_object('min_quantity', minimum, 'max_quantity', maximum) || result;
    END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.pricing_lists_tier_key(data jsonb)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT shop.pricing_lists_tier_handle(data->>'variant_id', data#>>'{rules,region_id}',
        (data->>'min_quantity')::numeric, coalesce(data->>'currency_code', 'usd'))
$$;

CREATE FUNCTION shop.pricing_lists_insert(t text, entry public.price_list, data jsonb, catalog boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    price_key text := shop.uid('price_admin_');
    item_key text;
    set_key text;
    coin text;
    area text;
    quantity_min numeric;
    quantity_max numeric;
    amount numeric;
    result jsonb;
BEGIN
    IF catalog THEN
        item_key := shop.pricing_lists_catalog_item(data);
        amount := trim_scale((data->>'price')::numeric / 100);
        coin := entry.metadata->>'catalog_currency';
    ELSE
        data := shop.pricing_lists_tier_input(data, false);
        item_key := data->>'variant_id';
        coin := coalesce(data->>'currency_code', 'usd');
        IF NOT EXISTS (SELECT FROM shop.store_regions(t) r WHERE r.currency_code = coin) THEN
            PERFORM shop.reject(400);
        END IF;
        amount := (data->>'amount')::numeric;
        quantity_min := (data->>'min_quantity')::numeric;
        quantity_max := nullif((data->>'max_quantity')::numeric, 0);
        area := data#>>'{rules,region_id}';
        IF area IS NOT NULL AND (shop.store_region(t, area)).currency_code IS DISTINCT FROM coin THEN
            PERFORM shop.reject(404);
        END IF;
    END IF;
    set_key := shop.pricing_lists_anchor(t, item_key, catalog);
    IF catalog AND EXISTS (
        SELECT FROM public.price p WHERE p.price_list_id = entry.id AND p.title = item_key AND p.deleted_at IS NULL
    ) OR NOT catalog AND EXISTS (
        SELECT FROM shop.pricing_lists_tiers(entry.id) p
        JOIN public.price stored ON stored.id = p.price_id
        WHERE stored.price_set_id = set_key AND p.region_id IS NOT DISTINCT FROM area AND p.currency_code = coin
          AND (quantity_max IS NULL OR p.minimum <= quantity_max)
          AND (p.maximum IS NULL OR quantity_min <= p.maximum)
    ) THEN PERFORM shop.reject(409); END IF;
    INSERT INTO public.price (id, title, price_set_id, currency_code, raw_amount, amount,
        price_list_id, min_quantity, max_quantity, raw_min_quantity, raw_max_quantity, rules_count)
    VALUES (price_key, item_key, set_key, coin, shop.raw(amount), amount,
        entry.id, quantity_min, quantity_max, shop.raw(quantity_min), shop.raw(quantity_max),
        CASE WHEN area IS NULL THEN 0 ELSE 1 END);
    IF area IS NOT NULL THEN
        INSERT INTO public.price_rule (id, price_id, attribute, value)
        VALUES (shop.uid('prule_'), price_key, 'region_id', area);
    END IF;
    IF catalog THEN RETURN data; END IF;
    SELECT shop.pricing_lists_project(p.document, ARRAY['id','amount','currency_code','min_quantity',
        'max_quantity','variant_id','rules']) INTO result
    FROM shop.pricing_lists_tiers(entry.id) p WHERE p.price_id = price_key;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_pricelists_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.price_list;
    catalog boolean := body ? 'name' OR body ? 'id' OR body ? 'currency';
    list_key text;
    title text;
    description text := '';
    currency text;
    status text;
    start_time timestamptz;
    end_time timestamptz;
    metadata jsonb;
    prices jsonb;
    item jsonb;
    audience jsonb;
    audience_key text;
    item_key text;
    item_keys text[] := ARRAY[]::text[];
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR query - 'fields' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF catalog THEN
        list_key := body->>'id';
        title := body->>'name';
        currency := body->>'currency';
        status := 'active';
        IF body - ARRAY['id','name','currency','prices'] <> '{}'::jsonb
            OR jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
            OR coalesce(list_key, '') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$'
            OR jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
            OR jsonb_typeof(body->'currency') IS DISTINCT FROM 'string'
            OR currency COLLATE "C" !~ '^[a-z]{3}$'
            OR jsonb_typeof(body->'prices') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        list_key := shop.uid('pl_');
        title := body->>'title';
        description := coalesce(body->>'description', '');
        status := coalesce(body->>'status', 'draft');
        IF body - ARRAY['title','description','starts_at','ends_at','status','type','rules','prices','metadata'] <> '{}'::jsonb
            OR jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
            OR (body ? 'description' AND jsonb_typeof(body->'description') <> 'string')
            OR (body ? 'status' AND coalesce(body->>'status', '') NOT IN ('active','draft'))
            OR coalesce(body->>'type', 'sale') NOT IN ('sale','override')
            OR jsonb_typeof(body->'metadata') NOT IN ('object','null')
            OR (body ? 'rules' AND (jsonb_typeof(body->'rules') <> 'object'
                OR (body->'rules') - 'customer.groups.id' <> '{}'::jsonb)) THEN
            PERFORM shop.reject(400);
        END IF;
        start_time := shop.pricing_lists_instant(body->'starts_at');
        end_time := shop.pricing_lists_instant(body->'ends_at');
        IF start_time >= end_time THEN PERFORM shop.reject(400); END IF;
        audience := body#>'{rules,customer.groups.id}';
        IF audience IS NOT NULL THEN
            IF jsonb_typeof(audience) <> 'array' THEN PERFORM shop.reject(400); END IF;
            IF jsonb_array_length(audience) > 32 OR (
                SELECT count(*) <> count(DISTINCT value) FROM jsonb_array_elements(audience)
            ) THEN PERFORM shop.reject(400); END IF;
            FOR item IN SELECT value FROM jsonb_array_elements(audience) LOOP
                audience_key := item #>> '{}';
                IF jsonb_typeof(item) <> 'string' OR NOT EXISTS (
                    SELECT FROM public.customer_group g WHERE g.deleted_at IS NULL
                    AND g.metadata->>'tenant' = t AND (g.id = audience_key
                    OR g.id = shop.pid(t, audience_key) OR g.metadata->>'external_id' = audience_key)
                ) THEN PERFORM shop.reject(400); END IF;
            END LOOP;
        END IF;
    END IF;
    prices := coalesce(body->'prices', '[]'::jsonb);
    IF title !~ '[^[:space:]]' OR octet_length(title) > 256 OR octet_length(description) > 512
        OR jsonb_typeof(prices) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(prices) > 64 OR (catalog AND jsonb_array_length(prices) = 0) THEN
        PERFORM shop.reject(400);
    END IF;
    metadata := jsonb_build_object('tenant', t, 'external_id', list_key,
        'document', coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb));
    IF catalog THEN metadata := metadata || jsonb_build_object('catalog_currency', currency); END IF;
    INSERT INTO public.price_list (id, title, description, status, starts_at, ends_at, metadata, rules_count, type)
    VALUES (shop.pid(t, 'price_list_' || list_key), title, description, status, start_time, end_time,
        metadata, CASE WHEN coalesce(jsonb_array_length(audience), 0) = 0 THEN 0 ELSE 1 END, coalesce(body->>'type','sale'))
    ON CONFLICT (id) DO UPDATE SET type = excluded.type, title = excluded.title, description = excluded.description,
        status = excluded.status, starts_at = excluded.starts_at, ends_at = excluded.ends_at,
        metadata = excluded.metadata, rules_count = excluded.rules_count, deleted_at = NULL,
        created_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE price_list.deleted_at IS NOT NULL AND price_list.metadata->>'tenant' = t
    RETURNING * INTO entry;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    IF coalesce(jsonb_array_length(audience), 0) > 0 THEN
        INSERT INTO public.price_list_rule (id, price_list_id, attribute, value)
        VALUES (shop.uid('plrule_'), entry.id, 'customer.groups.id', audience);
    END IF;
    FOR item IN SELECT value FROM jsonb_array_elements(prices) LOOP
        IF catalog THEN
            item_key := shop.pricing_lists_catalog_item(item);
        ELSE
            item := shop.pricing_lists_tier_input(item, false);
            item_key := shop.pricing_lists_tier_key(item);
        END IF;
        IF item_key = ANY(item_keys) THEN PERFORM shop.reject(400); END IF;
        item_keys := array_append(item_keys, item_key);
        PERFORM shop.pricing_lists_insert(t, entry, item, catalog);
    END LOOP;
    RETURN jsonb_build_object(CASE WHEN catalog THEN 'pricelist' ELSE 'price_list' END,
        shop.pricing_lists_doc(entry, query->>'fields', true));
END;
$$;

CREATE FUNCTION shop.api_pricelists_get(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.price_list;
BEGIN
    IF body - 'fields' <> '{}'::jsonb OR
        (body ? 'fields' AND jsonb_typeof(body->'fields') IS DISTINCT FROM 'string') THEN
        PERFORM shop.reject(400);
    END IF;
    entry := shop.pricing_lists_row(t, rid, false);
    RETURN jsonb_build_object(CASE WHEN entry.metadata ? 'catalog_currency' THEN 'pricelist' ELSE 'price_list' END,
        shop.pricing_lists_doc(entry, body->>'fields', false));
END;
$$;

CREATE FUNCTION shop.api_pricelists_list(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    requested text := body->>'fields';
    search text := btrim(body->>'q');
    terms text[];
    sort text := coalesce(body->>'order', '-created_at');
    sort_field text := ltrim(sort, '-');
    sort_dir text := CASE WHEN left(sort, 1) = '-' THEN 'DESC' ELSE 'ASC' END;
    sort_sql text;
    ids jsonb := coalesce(body->'id', '[]'::jsonb);
    states jsonb := coalesce(body->'status', '[]'::jsonb);
    page_limit integer := shop.pricing_lists_page(body, 'limit', 50, 1, 100);
    page_offset integer := shop.pricing_lists_page(body, 'offset', 0, 0, 1000000);
    result jsonb;
BEGIN
    IF body - ARRAY['fields','q','order','id','status','limit','offset'] <> '{}'::jsonb
        OR EXISTS (SELECT FROM jsonb_each(body) WHERE key NOT IN ('id','status') AND jsonb_typeof(value) <> 'string')
        OR sort NOT IN (sort_field, '-' || sort_field)
        OR sort_field NOT IN ('id','title','description','status','type','starts_at','ends_at',
                              'created_at','updated_at','metadata') THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'q' THEN
        terms := regexp_split_to_array(search, ' +');
        IF search = '' OR octet_length(search) > 512 OR cardinality(terms) > 8 OR
            EXISTS (SELECT FROM unnest(terms) AS term WHERE octet_length(term) > 256) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF jsonb_typeof(ids) = 'string' THEN ids := jsonb_build_array(ids); END IF;
    IF jsonb_typeof(states) = 'string' THEN states := jsonb_build_array(states); END IF;
    IF jsonb_typeof(ids) <> 'array' OR jsonb_typeof(states) <> 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(ids) > 32 OR jsonb_array_length(states) > 32
        OR EXISTS (SELECT FROM jsonb_array_elements(ids) WHERE jsonb_typeof(value) <> 'string'
            OR (value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$')
        OR EXISTS (SELECT FROM jsonb_array_elements(states) WHERE value NOT IN ('"active"'::jsonb,'"draft"'::jsonb)) THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM shop.pricing_lists_pick(requested, ARRAY['id','title','description','status','type','starts_at',
        'ends_at','created_at','updated_at','deleted_at','metadata','rules'],
        ARRAY['id','title','description','status','type','starts_at','ends_at','created_at','updated_at',
              'deleted_at','metadata','rules','prices'], 'list');
    sort_sql := CASE sort_field WHEN 'id' THEN 'l.metadata->>''external_id'''
        WHEN 'metadata' THEN 'l.metadata->''document''' ELSE format('l.%I', sort_field) END;
    EXECUTE format($statement$
        WITH picked AS (
            SELECT l AS entry, row_number() OVER (ORDER BY %s %s, l.id) AS position
            FROM public.price_list l
            WHERE l.metadata->>'tenant' = $1 AND NOT l.metadata ? 'catalog_currency'
              AND l.deleted_at IS NULL
              AND ($2 = '[]'::jsonb OR $2 ? (l.metadata->>'external_id'))
              AND ($3 = '[]'::jsonb OR $3 ? l.status)
              AND NOT EXISTS (SELECT FROM unnest($4) AS term WHERE
                 strpos(lower(l.title), lower(term)) = 0 AND strpos(lower(l.description), lower(term)) = 0)
        ), page AS (
            SELECT entry, position FROM picked ORDER BY position LIMIT $5 OFFSET $6
        )
        SELECT jsonb_build_object('price_lists', coalesce(jsonb_agg(shop.pricing_lists_doc(entry, $7, false)
            ORDER BY position), '[]'::jsonb), 'count', (SELECT count(*) FROM picked),
            'limit', $5, 'offset', $6) FROM page
    $statement$, sort_sql, sort_dir) INTO result USING t, ids, states, terms, page_limit, page_offset, requested;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_get_price_lists_id_prices(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.price_list := shop.pricing_lists_row(t, rid, false);
    defaults text[] := ARRAY['id','amount','currency_code','min_quantity','max_quantity','created_at',
        'updated_at','deleted_at','price_set','price_rules'];
    keys text[];
    sort text := body->>'order';
    sort_field text := ltrim(sort, '-');
    sort_dir text := CASE WHEN left(sort, 1) = '-' THEN 'DESC' ELSE 'ASC' END;
    sort_sql text := 'p.variant_id, p.minimum, p.region_id NULLS FIRST, p.amount';
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF entry.metadata ? 'catalog_currency' THEN
        RETURN jsonb_build_object('pricelist', rid, 'name', entry.title, 'currency',
            entry.metadata->>'catalog_currency', 'prices', shop.pricing_lists_catalog_prices(entry.id));
    END IF;
    IF body - ARRAY['fields','order','limit','offset'] <> '{}'::jsonb OR
        EXISTS (SELECT FROM jsonb_each(body) WHERE jsonb_typeof(value) <> 'string') THEN
        PERFORM shop.reject(400);
    END IF;
    IF sort IS NOT NULL THEN
        IF sort NOT IN (sort_field, '-' || sort_field)
            OR sort_field NOT IN ('id','amount','min_quantity','max_quantity','variant_id') THEN
            PERFORM shop.reject(400);
        END IF;
        sort_field := CASE sort_field WHEN 'id' THEN 'handle' WHEN 'min_quantity' THEN 'minimum'
            WHEN 'max_quantity' THEN 'maximum' ELSE sort_field END;
        sort_sql := format('p.%I %s, %s', sort_field, sort_dir, sort_sql);
    END IF;
    keys := shop.pricing_lists_pick(body->>'fields', defaults, defaults || ARRAY['variant_id','rules'], 'price')
        || ARRAY['id'];
    page_limit := shop.pricing_lists_page(body, 'limit', 50, 1, 100);
    page_offset := shop.pricing_lists_page(body, 'offset', 0, 0, 1000000);
    EXECUTE format($statement$
        WITH ranked AS (
            SELECT p.document, row_number() OVER (ORDER BY %s) AS position FROM shop.pricing_lists_tiers($1) p
        ), page AS (
            SELECT document, position FROM ranked ORDER BY position LIMIT $2 OFFSET $3
        )
        SELECT jsonb_build_object('prices', coalesce(jsonb_agg(shop.pricing_lists_project(document, $4)
            ORDER BY position), '[]'::jsonb), 'count', (SELECT count(*) FROM ranked),
            'limit', $2, 'offset', $3) FROM page
    $statement$, sort_sql) INTO result USING entry.id, page_limit, page_offset, keys;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_pricebatch_update(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.price_list;
    new_status text := body->>'status';
BEGIN
    IF body - ARRAY['name','description','status','metadata'] <> '{}'::jsonb
        OR jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
        OR jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object'
        OR body->>'name' !~ '[^[:space:]]'
        OR octet_length(body->>'name') > 256 OR octet_length(body->>'description') > 512
        OR octet_length((body->'metadata')::text) > 1024
        OR coalesce(new_status, '') NOT IN ('active','inactive','draft') THEN
        PERFORM shop.reject(400);
    END IF;
    entry := shop.pricing_lists_row(t, rid, true);
    UPDATE public.price_list l SET title = body->>'name', description = body->>'description',
        status = CASE WHEN new_status = 'active' THEN 'active' ELSE 'draft' END,
        metadata = l.metadata || jsonb_build_object('document', body->'metadata'), updated_at = CURRENT_TIMESTAMP
    WHERE l.id = entry.id RETURNING * INTO entry;
    RETURN jsonb_build_object(CASE WHEN entry.metadata ? 'catalog_currency' THEN 'pricelist' ELSE 'price_list' END,
        shop.pricing_lists_doc(entry, NULL, false));
END;
$$;

CREATE FUNCTION shop.pricing_lists_retire_prices(price_ids text[])
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.price_rule SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE price_id = ANY(price_ids) AND deleted_at IS NULL;
    UPDATE public.price SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE id = ANY(price_ids) AND deleted_at IS NULL;
END;
$$;

CREATE FUNCTION shop.api_pricebatch_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.price_list;
    price_ids text[];
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    entry := shop.pricing_lists_row(t, rid, true);
    SELECT array_agg(p.id) INTO price_ids FROM public.price p WHERE p.price_list_id = entry.id
        AND p.deleted_at IS NULL;
    PERFORM shop.pricing_lists_retire_prices(price_ids);
    UPDATE public.price_list_rule SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE price_list_id = entry.id AND deleted_at IS NULL;
    UPDATE public.price_list SET deleted_at = CURRENT_TIMESTAMP, updated_at = CURRENT_TIMESTAMP
    WHERE id = entry.id;
    RETURN jsonb_build_object('pricelist', jsonb_build_object('id', rid, 'deleted', true));
END;
$$;

CREATE FUNCTION shop.pricing_lists_batch(t text, rid text, body jsonb, products_only boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry public.price_list;
    adds jsonb := coalesce(body->'create', '[]'::jsonb);
    edits jsonb := coalesce(body->'update', '[]'::jsonb);
    drops jsonb := coalesce(body->'delete', '[]'::jsonb);
    catalog boolean;
    lane text;
    item jsonb;
    patch jsonb;
    applied jsonb;
    addition jsonb := '[]'::jsonb;
    edits_to_file jsonb := '[]'::jsonb;
    adds_to_file jsonb := '[]'::jsonb;
    edited jsonb := '[]'::jsonb;
    named text[] := ARRAY[]::text[];
    retire text[] := ARRAY[]::text[];
    key text;
    stored_key text;
    kept bigint;
    former record;
    next_amount numeric;
    tier_key_pattern CONSTANT text := '^tp_[a-z0-9_:-]{1,129}\.[a-z0-9_-]{1,64}\.[1-9][0-9]{0,8}(\.[a-z]{3})?$';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['create','update','delete'] <> '{}'::jsonb
        OR jsonb_typeof(adds) <> 'array' OR jsonb_typeof(edits) <> 'array' OR jsonb_typeof(drops) <> 'array'
        THEN PERFORM shop.reject(400); END IF;
    IF greatest(jsonb_array_length(adds), jsonb_array_length(edits), jsonb_array_length(drops)) > 64
        OR jsonb_array_length(adds || edits || drops) = 0 THEN PERFORM shop.reject(400); END IF;
    entry := shop.pricing_lists_row(t, rid, true);
    catalog := entry.metadata ? 'catalog_currency';
    IF products_only AND NOT catalog THEN PERFORM shop.reject(404); END IF;
    IF catalog AND NOT products_only AND NOT body ?& ARRAY['create','update','delete'] THEN
        IF EXISTS (SELECT FROM jsonb_array_elements(adds || edits) WHERE value ? 'variant_id' OR value ? 'id')
            OR EXISTS (SELECT FROM jsonb_array_elements_text(drops) AS drop_key WHERE left(drop_key, 3) = 'tp_')
        THEN PERFORM shop.reject(409); END IF;
        PERFORM shop.reject(400);
    END IF;
    IF NOT catalog AND jsonb_array_length(adds || edits || drops) > 64 THEN PERFORM shop.reject(400); END IF;
    IF catalog AND entry.status <> 'active' THEN PERFORM shop.reject(409); END IF;

    -- Validate every lane and resolve all old identities before changing a price.
    FOREACH lane IN ARRAY ARRAY['create','update','delete'] LOOP
        FOR item IN SELECT value FROM jsonb_array_elements(coalesce(body->lane, '[]'::jsonb)) LOOP
            IF jsonb_typeof(item) = 'string' AND lane = 'delete' THEN
                key := item #>> '{}';
                IF (catalog AND key COLLATE "C" !~ '^[a-z0-9_-]{1,64}$') OR
                    (NOT catalog AND key COLLATE "C" !~ tier_key_pattern)
                    THEN PERFORM shop.reject(400); END IF;
            ELSIF lane = 'delete' THEN
                PERFORM shop.reject(400);
            ELSIF catalog THEN
                key := shop.pricing_lists_catalog_item(item);
            ELSIF lane = 'create' THEN
                item := shop.pricing_lists_tier_input(item, false);
                key := shop.pricing_lists_tier_key(item);
            ELSE
                patch := shop.pricing_lists_tier_input(item, true);
                key := item->>'id';
                IF jsonb_typeof(item->'id') IS DISTINCT FROM 'string' OR
                    key COLLATE "C" !~ tier_key_pattern
                    THEN PERFORM shop.reject(400); END IF;
            END IF;
            IF key = ANY(named) THEN PERFORM shop.reject(400); END IF;
            named := array_append(named, key);
            IF catalog THEN
                SELECT p.id INTO stored_key FROM public.price p
                WHERE p.price_list_id = entry.id AND p.title = key AND p.deleted_at IS NULL;
                IF lane = 'create' THEN
                    IF stored_key IS NOT NULL THEN PERFORM shop.reject(409); END IF;
                    adds_to_file := adds_to_file || jsonb_build_array(item);
                ELSE
                    IF stored_key IS NULL THEN PERFORM shop.reject(404); END IF;
                    IF lane = 'delete' THEN
                        retire := array_append(retire, stored_key);
                    ELSE
                        edits_to_file := edits_to_file || jsonb_build_array(item || jsonb_build_object('id', stored_key));
                    END IF;
                END IF;
            ELSE
                SELECT p.price_id, p.variant_id, p.region_id, p.minimum, p.maximum, p.amount, p.currency_code
                INTO former FROM shop.pricing_lists_tiers(entry.id) p WHERE p.handle = key;
                IF lane <> 'create' AND NOT FOUND THEN PERFORM shop.reject(404); END IF;
                IF former.price_id IS NOT NULL THEN retire := array_append(retire, former.price_id); END IF;
                IF lane = 'create' THEN
                    adds_to_file := adds_to_file || jsonb_build_array(item);
                ELSIF lane = 'update' THEN
                    applied := jsonb_build_object('variant_id', former.variant_id, 'amount', former.amount,
                        'currency_code', former.currency_code,
                        'min_quantity', former.minimum, 'max_quantity', coalesce(former.maximum, 0));
                    IF former.region_id IS NOT NULL THEN
                        applied := applied || jsonb_build_object('rules', jsonb_build_object('region_id', former.region_id));
                    END IF;
                    edits_to_file := edits_to_file || jsonb_build_array(applied || patch);
                END IF;
            END IF;
        END LOOP;
    END LOOP;
    IF catalog THEN
        SELECT count(*) INTO kept FROM public.price p WHERE p.price_list_id = entry.id AND p.deleted_at IS NULL;
        IF kept + jsonb_array_length(adds) - jsonb_array_length(drops) > 64 THEN PERFORM shop.reject(409); END IF;
    END IF;
    PERFORM shop.pricing_lists_retire_prices(retire);
    FOR item IN SELECT value FROM jsonb_array_elements(adds_to_file) LOOP
        addition := addition || jsonb_build_array(shop.pricing_lists_insert(t, entry, item, catalog));
    END LOOP;
    FOR item IN SELECT value FROM jsonb_array_elements(edits_to_file) LOOP
        IF catalog THEN
            next_amount := trim_scale((item->>'price')::numeric / 100);
            UPDATE public.price SET amount = next_amount, raw_amount = shop.raw(next_amount), updated_at = CURRENT_TIMESTAMP
            WHERE id = item->>'id';
            applied := item - 'id';
        ELSE
            applied := shop.pricing_lists_insert(t, entry, item, false);
        END IF;
        edited := edited || jsonb_build_array(applied);
    END LOOP;
    UPDATE public.price_list SET updated_at = CURRENT_TIMESTAMP WHERE id = entry.id RETURNING * INTO entry;
    applied := shop.pricing_lists_doc(entry, CASE WHEN catalog THEN NULL ELSE 'prices' END, true);
    IF products_only THEN RETURN jsonb_build_object('pricelist', applied); END IF;
    IF NOT catalog AND applied->'prices' = '[]'::jsonb THEN applied := NULL; END IF;
    RETURN jsonb_build_object('created', addition, 'updated', edited,
        'deleted', jsonb_build_object('ids', drops, 'object', 'price', 'deleted', true),
        CASE WHEN catalog THEN 'pricelist' ELSE 'price_list' END, applied);
END;
$$;

CREATE FUNCTION shop.api_pricebatch_prices_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.pricing_lists_batch(t, rid, body, false)
$$;

CREATE FUNCTION shop.api_pricebatch_products(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body->'remove') IS DISTINCT FROM 'array' OR body - 'remove' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN shop.pricing_lists_batch(t, rid, jsonb_build_object('delete', body->'remove'), true);
END;
$$;

GRANT SELECT, INSERT ON public.price_list, public.price_list_rule, public.price_rule TO shop;
GRANT UPDATE (type, title, description, status, starts_at, ends_at, metadata, rules_count,
    created_at, updated_at, deleted_at) ON public.price_list TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.price_list_rule, public.price_rule TO shop;
GRANT UPDATE (deleted_at) ON public.price TO shop;
GRANT SELECT (id, metadata, deleted_at) ON public.customer_group TO shop;
