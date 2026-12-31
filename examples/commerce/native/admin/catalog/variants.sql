CREATE FUNCTION shop.catalog_variant_key(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(value COLLATE "C" ~ '^[a-z0-9_-]{1,64}$', false);
$$;

CREATE FUNCTION shop.catalog_variant_parent(t text, product_key text, writing boolean)
RETURNS public.product LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    product public.product;
BEGIN
    IF NOT shop.catalog_variant_key(product_key) THEN PERFORM shop.reject(400); END IF;
    IF writing THEN
        -- A tenant can reuse a SKU from another tenant. Within this tenant, serialize
        -- changes even when two requests create the same handle on different products.
        PERFORM pg_advisory_xact_lock(hashtextextended('shop/catalog/variant/' || t, 0));
        SELECT * INTO product FROM public.product p
        WHERE p.id = shop.pid(t, product_key) AND p.metadata->>'tenant' = t
          AND p.metadata->>'external_id' = product_key AND p.deleted_at IS NULL
        FOR UPDATE;
    ELSE
        SELECT * INTO product FROM public.product p
        WHERE p.id = shop.pid(t, product_key) AND p.metadata->>'tenant' = t
          AND p.metadata->>'external_id' = product_key AND p.deleted_at IS NULL;
    END IF;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN product;
END;
$$;

CREATE FUNCTION shop.catalog_variant_document(v public.product_variant, external_product text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', coalesce(v.metadata->>'external_id', v.id),
        'barcode', v.barcode, 'ean', v.ean, 'upc', v.upc,
        'product_id', external_product, 'sku', coalesce(v.metadata->>'sku', v.sku),
        'title', v.title, 'unit_price', (SELECT trim_scale(p.amount * 100)
            FROM public.product_variant_price_set vp
            JOIN public.price_set ps ON ps.id = vp.price_set_id AND ps.deleted_at IS NULL
            JOIN public.price p ON p.price_set_id = ps.id AND p.deleted_at IS NULL
            WHERE vp.variant_id = v.id AND vp.deleted_at IS NULL
              AND p.id IN ('price_' || v.id, 'price_' || v.product_id)
            ORDER BY (p.id = 'price_' || v.id) DESC LIMIT 1),
        'options', coalesce(v.metadata->'options', '{}'::jsonb),
        'allow_backorder', v.allow_backorder, 'manage_inventory', v.manage_inventory,
        'created_at', v.created_at, 'updated_at', v.updated_at,
        'inventory_items', coalesce((
            SELECT jsonb_agg(jsonb_build_object(
                'id', item.handle,
                'variant_id', coalesce(v.metadata->>'external_id', v.id),
                'inventory_item_id', item.handle,
                'required_quantity', l.required_quantity, 'created_at', l.created_at,
                'inventory', jsonb_build_object('id', item.handle,
                    'sku', coalesce(i.metadata->>'sku', item.handle), 'title', i.title,
                    'unit_of_measure', i.unit_of_measure, 'requires_shipping', i.requires_shipping,
                    'manage_inventory', true))
                ORDER BY item.handle)
            FROM public.product_variant_inventory_item l
            JOIN public.inventory_item i ON i.id = l.inventory_item_id AND i.deleted_at IS NULL
            LEFT JOIN public.product parent ON parent.id = substr(i.id, 7)
                AND i.id = 'iitem_' || parent.id AND parent.deleted_at IS NULL
            CROSS JOIN LATERAL (SELECT coalesce(i.metadata->'bloodline'->>'external_id',
                parent.metadata->>'external_id', i.metadata->>'external_id', i.id) AS handle) item
            WHERE l.variant_id = v.id AND l.deleted_at IS NULL
        ), '[]'::jsonb),
        'prices', coalesce((
            SELECT jsonb_agg(jsonb_build_object(
                'currency_code', p.currency_code, 'variant_id', coalesce(v.metadata->>'external_id', v.id),
                'id',p.id,'updated_at',p.updated_at,'created_at',p.created_at,'amount',trim_scale(p.amount * 100))
                || CASE WHEN p.min_quantity IS NULL AND p.max_quantity IS NULL THEN '{}'::jsonb
                    ELSE jsonb_build_object('min_quantity', p.min_quantity, 'max_quantity', p.max_quantity) END
                || CASE WHEN r.id IS NULL THEN '{"rules":{}}'::jsonb
                    ELSE jsonb_build_object('rules', jsonb_build_object('region_id', r.value)) END
                ORDER BY p.currency_code, p.min_quantity, p.id)
            FROM public.product_variant_price_set vp
            JOIN public.price_set ps ON ps.id = vp.price_set_id AND ps.deleted_at IS NULL
            JOIN public.price p ON p.price_set_id = ps.id AND p.deleted_at IS NULL
            LEFT JOIN public.price_rule r ON r.price_id = p.id AND r.attribute = 'region_id'
                AND r.operator = 'eq' AND r.deleted_at IS NULL
            WHERE vp.variant_id = v.id AND vp.deleted_at IS NULL AND p.price_list_id IS NULL
              AND p.id <> 'price_' || v.id AND p.id <> 'price_' || v.product_id
        ), '[]'::jsonb));
$$;

CREATE FUNCTION shop.catalog_variant_fields(fields text, allowed text[]) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    known CONSTANT text[] := ARRAY['id','product_id','sku','title','unit_price','options',
        'allow_backorder','manage_inventory','inventory_items','prices','created_at','updated_at',
        'status','variants','shipping_profile_id','requires_shipping','images'];
    entry text;
    head text;
    seen text[] := '{}';
    kept text[] := '{}';
BEGIN
    IF fields IS NULL THEN RETURN allowed; END IF;
    IF fields = '' THEN PERFORM shop.reject(400); END IF;
    FOREACH entry IN ARRAY string_to_array(fields, ',') LOOP
        IF entry = '*images' THEN entry := 'images'; END IF;
        IF entry = ANY(seen) OR entry COLLATE "C" !~ '^\+?[a-z0-9_]{1,32}(\.[a-z0-9_]{1,32}){0,2}(\.\*)?$' THEN
            PERFORM shop.reject(400);
        END IF;
        seen := array_append(seen, entry);
        head := split_part(ltrim(entry, '+'), '.', 1);
        IF NOT head = ANY(known) THEN PERFORM shop.reject(400); END IF;
        IF NOT starts_with(entry, '+') AND head = ANY(allowed) THEN
            kept := array_append(kept, head);
        END IF;
    END LOOP;
    RETURN CASE WHEN cardinality(kept) = 0 THEN allowed ELSE kept END;
END;
$$;

CREATE FUNCTION shop.catalog_variant_check_query(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    term text := btrim(body->>'q');
    sort_key text := coalesce(body->>'order', 'id');
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR
       body - ARRAY['q','order','limit','offset','fields'] <> '{}'::jsonb OR
       EXISTS (SELECT FROM jsonb_each(body) x WHERE jsonb_typeof(x.value) <> 'string') OR
       (body ? 'q' AND (octet_length(term) NOT BETWEEN 1 AND 64 OR term ~ '[[:cntrl:]]')) OR
       (body ? 'limit' AND body->>'limit' !~ '^[0-9]{1,7}$') OR
       (body ? 'offset' AND body->>'offset' !~ '^[0-9]{1,7}$') OR
       sort_key COLLATE "C" !~ '^-?(id|sku|title|unit_price|created_at|updated_at)$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF (body->>'limit')::integer > 200 OR (body->>'offset')::integer > 1000000 THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

-- An image without a live assignment is shared by every variant of the product.
CREATE FUNCTION shop.catalog_variant_images(v public.product_variant)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'url',i.url,'rank',i.rank,
        'created_at',i.created_at,'updated_at',i.updated_at) ORDER BY i.rank,i.id),'[]'::jsonb)
    FROM public.image i
    WHERE i.product_id=v.product_id AND i.deleted_at IS NULL AND coalesce((
        SELECT bool_or(l.variant_id=v.id) FROM public.product_variant_product_image l
        JOIN public.product_variant other ON other.id=l.variant_id AND other.product_id=i.product_id
            AND other.deleted_at IS NULL
        WHERE l.image_id=i.id AND l.deleted_at IS NULL
    ),true);
$$;

CREATE FUNCTION shop.catalog_variant_select(t text, product_key text, variant_key text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    allowed CONSTANT text[] := ARRAY['id','product_id','sku','title','unit_price','options',
        'allow_backorder','manage_inventory','inventory_items','prices','created_at','updated_at'];
    owned_id text;
    result jsonb;
    term text := btrim(body->>'q');
    sort_key text := coalesce(body->>'order', 'id');
    page_limit integer;
    page_offset integer;
    kept text[];
BEGIN
    IF variant_key IS NULL THEN
        IF (body ? 'sku' AND (jsonb_typeof(body->'sku') <> 'string' OR octet_length(body->>'sku') NOT BETWEEN 1 AND 255))
           OR (body ? 'manage_inventory' AND body->>'manage_inventory' NOT IN ('true','false')) THEN
            PERFORM shop.reject(400);
        END IF;
        PERFORM shop.catalog_variant_check_query(body - ARRAY['sku','manage_inventory']);
    ELSE
        PERFORM shop.catalog_variant_check_query(body);
    END IF;
    page_limit := coalesce((body->>'limit')::integer, 50);
    page_offset := coalesce((body->>'offset')::integer, 0);
    kept := shop.catalog_variant_fields(body->>'fields', allowed || ARRAY['images']) || ARRAY['id'];
    IF body->>'fields' IS NULL THEN kept := allowed; END IF;
    IF product_key IS NOT NULL THEN
        SELECT p.id INTO owned_id FROM public.product p
        WHERE p.id = shop.pid(t, product_key) AND p.metadata->>'tenant' = t
          AND p.metadata->>'external_id' = product_key AND p.deleted_at IS NULL;
        IF NOT shop.catalog_variant_key(product_key) THEN PERFORM shop.reject(400); END IF;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;
    IF variant_key IS NOT NULL THEN
        IF NOT shop.catalog_variant_key(variant_key) THEN PERFORM shop.reject(400); END IF;
        SELECT jsonb_build_object('variant',
            (SELECT jsonb_object_agg(f.key, f.value)
             FROM jsonb_each(shop.catalog_variant_document(v, product_key)) f WHERE f.key = ANY(kept))
             || CASE WHEN 'images'=ANY(kept) THEN jsonb_build_object('images',shop.catalog_variant_images(v)) ELSE '{}'::jsonb END)
        INTO result FROM public.product_variant v
        WHERE v.product_id = owned_id AND v.metadata->>'external_id' = variant_key AND v.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        RETURN result;
    END IF;

    WITH matches AS (
        SELECT v AS variant, v.metadata->>'external_id' AS id, v.metadata->>'sku' AS sku,
            v.title, v.created_at, v.updated_at, p.metadata->>'external_id' AS external_product,
            base.amount
        FROM public.product p
        JOIN public.product_variant v ON v.product_id = p.id AND v.deleted_at IS NULL
        LEFT JOIN public.price base ON base.id = 'price_' || v.id AND base.deleted_at IS NULL
        WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL
          AND (owned_id IS NULL OR p.id = owned_id)
          AND (NOT body ? 'sku' OR coalesce(v.metadata->>'sku',v.sku) = body->>'sku')
          AND (NOT body ? 'manage_inventory' OR v.manage_inventory::text = body->>'manage_inventory')
          AND v.metadata ? 'external_id'
          AND (term IS NULL OR strpos(lower(v.metadata->>'sku'), lower(term)) > 0
                            OR strpos(lower(v.title), lower(term)) > 0)
    ), ordered AS (
        SELECT *, row_number() OVER (ORDER BY
            CASE sort_key WHEN '-id' THEN id WHEN '-sku' THEN sku WHEN '-title' THEN title END DESC,
            CASE sort_key WHEN 'sku' THEN sku WHEN 'title' THEN title END,
            CASE WHEN sort_key = 'unit_price' THEN amount END,
            CASE WHEN sort_key = '-unit_price' THEN amount END DESC,
            CASE sort_key WHEN 'created_at' THEN created_at WHEN 'updated_at' THEN updated_at END,
            CASE sort_key WHEN '-created_at' THEN created_at WHEN '-updated_at' THEN updated_at END DESC,
            id) AS position
        FROM matches
    ), page AS (
        SELECT * FROM ordered ORDER BY position LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('count', (SELECT count(*) FROM matches), 'limit', page_limit,
        'offset', page_offset, 'variants', coalesce(jsonb_agg(
            (SELECT jsonb_object_agg(f.key, f.value)
             FROM jsonb_each(shop.catalog_variant_document(page.variant, page.external_product)) f
             WHERE f.key = ANY(kept))
             || CASE WHEN 'images'=ANY(kept) THEN jsonb_build_object('images',shop.catalog_variant_images(page.variant)) ELSE '{}'::jsonb END
             ORDER BY page.position), '[]'::jsonb)) INTO result FROM page;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_get_products_id_variants(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.catalog_variant_select(t, rid, NULL, body);
$$;

CREATE FUNCTION shop.api_get_products_id_variants_variant(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.catalog_variant_select(t, rid, sub_id, body);
$$;

CREATE FUNCTION shop.api_get_product_variants(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT shop.catalog_variant_select(t, NULL, NULL, body);
$$;

CREATE FUNCTION shop.catalog_variant_validate(body jsonb, entire boolean, batch boolean,
    generated_id boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    allowed text[] := ARRAY['title','sku','unit_price','options','allow_backorder','manage_inventory','prices'];
    required text[] := ARRAY['id','title','sku','unit_price','options'];
BEGIN
    IF entire THEN
        IF batch THEN required := required || ARRAY['prices']; END IF;
        allowed := required;
        IF generated_id THEN
            -- A nested create mints the variant handle itself, so the handle is accepted
            -- but never demanded. Its shape is still checked whenever it is present.
            required := array_remove(array_remove(required,'id'),'options');
        END IF;
    END IF;
    allowed := allowed || ARRAY['barcode','ean','upc'];
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF EXISTS (SELECT FROM jsonb_each(body) f WHERE f.key IN ('barcode','ean','upc')
       AND f.value <> 'null'::jsonb AND (jsonb_typeof(f.value) <> 'string'
       OR (f.value #>> '{}') COLLATE "C" !~ '^[!-~]{1,128}$')) THEN PERFORM shop.reject(400); END IF;
    IF body = '{}'::jsonb OR
       body - allowed <> '{}'::jsonb OR (entire AND NOT body ?& required) OR
       (entire AND NOT generated_id AND NOT body ? 'id') OR
       (entire AND body ? 'id' AND (jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
                  OR NOT shop.catalog_variant_key(body->>'id'))) OR
       (body ? 'title' AND (jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
                  OR body->>'title' !~ '[^[:space:]]' OR octet_length(body->>'title') > 512)) OR
       (body ? 'sku' AND (jsonb_typeof(body->'sku') IS DISTINCT FROM 'string'
                  OR body->>'sku' COLLATE "C" !~ '^[ -~]{1,64}$' OR btrim(body->>'sku') = '')) OR
       (body ? 'unit_price' AND (jsonb_typeof(body->'unit_price') IS DISTINCT FROM 'number'
                  OR body->>'unit_price' !~ '^[0-9]{1,9}([.][0-9]{1,2})?$')) OR
       (body ? 'allow_backorder' AND jsonb_typeof(body->'allow_backorder') IS DISTINCT FROM 'boolean') OR
       (body ? 'manage_inventory' AND jsonb_typeof(body->'manage_inventory') IS DISTINCT FROM 'boolean') THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'unit_price' AND (body->>'unit_price')::numeric > 100000000 THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'options' THEN
        IF jsonb_typeof(body->'options') IS DISTINCT FROM 'object' OR
            body->'options' = '{}'::jsonb OR
            octet_length(regexp_replace((body->'options')::text,
                $pattern$("(?:[^"\\]|\\.)*")|[[:space:]]$pattern$, $replacement$\1$replacement$, 'g')) > 1024 THEN
            PERFORM shop.reject(400);
        END IF;
        IF (SELECT count(*) FROM jsonb_object_keys(body->'options')) > 16 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
END;
$$;

CREATE FUNCTION shop.catalog_variant_options(parent public.product, offered jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    declared jsonb;
BEGIN
    IF jsonb_typeof(offered) IS DISTINCT FROM 'object' OR offered = '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Same map the nested product create builds for itself: the public option title as the key
    -- and the option's live values as the accepted choices. A product published without options
    -- declares nothing, so its variant metadata keeps the free-form shape the examples use.
    SELECT coalesce(jsonb_object_agg(entry.key, entry.choices), '{}'::jsonb) INTO declared
    FROM (
        SELECT coalesce(o.metadata->>'external_id', o.title) AS key, jsonb_agg(v.value) AS choices
        FROM public.product_product_option l
        JOIN public.product_option o ON o.id = l.product_option_id AND o.deleted_at IS NULL
        JOIN public.product_option_value v ON v.option_id = o.id AND v.deleted_at IS NULL
        WHERE l.product_id = parent.id AND l.deleted_at IS NULL
        GROUP BY coalesce(o.metadata->>'external_id', o.title)
    ) entry;
    IF declared = '{}'::jsonb THEN RETURN; END IF;
    -- The standalone variant routes predate the option table and several fixtures keep free-form
    -- variant metadata that never names a declared option (tea records {"size":"large"} although
    -- its product declares "Pack"). Only a payload that addresses the declared set is held to it,
    -- so a mistyped choice or a half-declared tuple is invalid data while legacy metadata survives.
    IF NOT (declared ?| ARRAY(SELECT jsonb_object_keys(offered))) THEN RETURN; END IF;
    IF (SELECT count(*) FROM jsonb_object_keys(offered)) <>
        (SELECT count(*) FROM jsonb_object_keys(declared)) OR EXISTS (
        SELECT FROM jsonb_each(offered) choice
        WHERE jsonb_typeof(choice.value) IS DISTINCT FROM 'string'
           OR NOT declared ? choice.key OR NOT (declared->choice.key) ? (choice.value #>> '{}')
    ) THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

CREATE FUNCTION shop.catalog_variant_prices(t text, price_set_key text, variant_key text,
    entries jsonb, batch boolean) RETURNS numeric
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry jsonb;
    allowed text[] := ARRAY['currency_code','amount','id','min_quantity','max_quantity','rules'];
    currencies text[] := '{}';
    code text;
    amount numeric;
    low numeric;
    high numeric;
    region text;
    price_key text;
    usd_base numeric;
BEGIN
    IF jsonb_typeof(entries) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    IF jsonb_array_length(entries) > (CASE WHEN batch THEN 4 ELSE 8 END) THEN PERFORM shop.reject(400); END IF;
    IF batch THEN allowed := ARRAY['currency_code','amount']; END IF;

    UPDATE public.price p SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
    WHERE p.price_set_id = price_set_key AND p.deleted_at IS NULL AND p.price_list_id IS NULL
      AND p.id <> 'price_' || variant_key;
    FOR entry IN SELECT value FROM jsonb_array_elements(entries) LOOP
        code := entry->>'currency_code';
        IF jsonb_typeof(entry) IS DISTINCT FROM 'object' OR entry - allowed <> '{}'::jsonb OR
           jsonb_typeof(entry->'currency_code') IS DISTINCT FROM 'string' OR
           code COLLATE "C" !~ '^[a-z]{3}$' OR (code = ANY(currencies) AND (batch OR NOT entry ?| ARRAY['min_quantity','max_quantity','rules'])) OR
           jsonb_typeof(entry->'amount') IS DISTINCT FROM 'number' OR
           entry->>'amount' !~ '^[0-9]{1,9}([.][0-9]{1,2})?$' OR
           (entry ? 'id' AND (jsonb_typeof(entry->'id') IS DISTINCT FROM 'string'
               OR NOT shop.catalog_variant_key(entry->>'id'))) OR
           (code <> 'usd' AND entry ?| ARRAY['min_quantity','max_quantity']) THEN
            PERFORM shop.reject(400);
        END IF;
        currencies := array_append(currencies, code);
        amount := (entry->>'amount')::numeric;
        -- Every currency arrives in minor units and is stored in major units, the same scale
        -- shop.publish, the price-list tiers and shop.variant_base_price use. Keeping usd on the
        -- batch rule stops the default price row from holding cents in a dollars column.
        IF amount > 100000000 THEN
            PERFORM shop.reject(400);
        END IF;
        amount := trim_scale(amount / 100);

        IF (entry ? 'min_quantity' AND (jsonb_typeof(entry->'min_quantity') IS DISTINCT FROM 'number'
                 OR entry->>'min_quantity' !~ '^[0-9]{1,10}$')) OR
           (entry ? 'max_quantity' AND (jsonb_typeof(entry->'max_quantity') IS DISTINCT FROM 'number'
                 OR entry->>'max_quantity' !~ '^[0-9]{1,10}$')) THEN
            PERFORM shop.reject(400);
        END IF;
        low := (entry->>'min_quantity')::numeric;
        high := (entry->>'max_quantity')::numeric;
        IF low NOT BETWEEN 1 AND 1000000000 OR high NOT BETWEEN 1 AND 1000000000 OR low > high THEN
            PERFORM shop.reject(400);
        END IF;

        region := entry#>>'{rules,region_id}';
        IF entry ? 'rules' AND (
            jsonb_typeof(entry->'rules') IS DISTINCT FROM 'object' OR
            (entry->'rules') - 'region_id' <> '{}'::jsonb OR
            jsonb_typeof(entry#>'{rules,region_id}') IS DISTINCT FROM 'string' OR
            NOT shop.catalog_variant_key(region) OR NOT EXISTS (
                SELECT FROM public.region r WHERE r.deleted_at IS NULL AND
                ((r.metadata->>'tenant' = t AND coalesce(r.metadata->>'external_id', r.id) = region)
                  OR (r.id = 'reg_us' AND r.id = region AND r.metadata->>'tenant' IS NULL))
            )
        ) THEN
            PERFORM shop.reject(400);
        END IF;
        IF code = 'usd' AND NOT batch THEN low := coalesce(low, 1); END IF;
        price_key := shop.uid(CASE WHEN batch THEN 'price_vbatch_' ELSE 'price_vadmin_' END);
        INSERT INTO public.price (id, price_set_id, currency_code, amount, raw_amount,
            min_quantity, max_quantity, raw_min_quantity, raw_max_quantity, rules_count)
        VALUES (price_key, price_set_key, code, amount, shop.raw(amount),
            low, high, shop.raw(low), shop.raw(high), CASE WHEN region IS NULL THEN 0 ELSE 1 END);
        IF region IS NOT NULL THEN
            INSERT INTO public.price_rule (id, price_id, attribute, value)
            VALUES (shop.uid('prule_'), price_key, 'region_id', region);
        END IF;
        IF NOT batch AND code = 'usd' AND region IS NULL AND low = 1 AND high IS NULL THEN
            usd_base := amount;
        END IF;
    END LOOP;
    RETURN usd_base;
END;
$$;

CREATE FUNCTION shop.catalog_variant_inventory(t text, v public.product_variant) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    item_handle text := 'inv_' || v.id;
    item_key text := 'iitem_' || shop.pid(t, item_handle);
BEGIN
    IF NOT v.manage_inventory THEN
        UPDATE public.product_variant_inventory_item
        SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
        WHERE variant_id = v.id AND deleted_at IS NULL;
    ELSIF NOT EXISTS (SELECT FROM public.product_variant_inventory_item l
                     WHERE l.variant_id = v.id AND l.deleted_at IS NULL) THEN
        INSERT INTO public.inventory_item (id, sku, title, metadata)
        VALUES (item_key, shop.pid(t, item_handle), v.title,
            jsonb_build_object('bloodline', jsonb_build_object('tenant', t, 'external_id', item_handle),
                'sku', v.metadata->>'sku', 'variant', v.id))
        ON CONFLICT (id) DO NOTHING;
        IF NOT EXISTS (SELECT FROM public.inventory_item i
            WHERE i.id = item_key AND i.metadata->>'variant' = v.id AND i.deleted_at IS NULL) THEN
            PERFORM shop.reject(409);
        END IF;
        INSERT INTO public.product_variant_inventory_item (id, variant_id, inventory_item_id)
        VALUES ('vitem_' || v.id, v.id, item_key)
        ON CONFLICT (variant_id, inventory_item_id)
        DO UPDATE SET deleted_at = NULL, updated_at = statement_timestamp();
        INSERT INTO public.inventory_level (id, inventory_item_id, location_id, stocked_quantity,
            raw_stocked_quantity, raw_reserved_quantity, raw_incoming_quantity)
        VALUES ('ilevel_' || shop.pid(t, item_handle), item_key, 'loc_' || t, 0, shop.raw(0), shop.raw(0), shop.raw(0))
        ON CONFLICT (id) DO NOTHING;
    END IF;
END;
$$;

CREATE FUNCTION shop.catalog_variant_write(t text, parent public.product, variant_key text, body jsonb,
    creating boolean, batch boolean, generated_id boolean DEFAULT false) RETURNS public.product_variant
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    v public.product_variant;
    physical_id text;
    price_set_key text;
    external_sku text := btrim(body->>'sku');
    external_title text := regexp_replace(body->>'title', '^[[:space:]]+|[[:space:]]+$', '', 'g');
    new_amount numeric := (body->>'unit_price')::numeric / 100;
    override_amount numeric;
BEGIN
    IF NOT generated_id AND NOT shop.catalog_variant_key(variant_key) THEN PERFORM shop.reject(400); END IF;
    IF creating THEN
        IF NOT generated_id AND EXISTS (SELECT FROM public.product_variant s JOIN public.product p ON p.id = s.product_id
            WHERE p.metadata->>'tenant' = t AND s.metadata->>'external_id' = variant_key
              AND p.deleted_at IS NULL AND s.deleted_at IS NULL) THEN
            PERFORM shop.reject(409);
        END IF;
        physical_id := CASE WHEN generated_id THEN variant_key ELSE shop.uid('variant_admin_') END;
    ELSE
        SELECT * INTO v FROM public.product_variant s
        WHERE s.product_id = parent.id AND s.metadata->>'external_id' = variant_key AND s.deleted_at IS NULL
        FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        physical_id := v.id;
    END IF;
    IF body ? 'options' THEN
        PERFORM shop.catalog_variant_options(parent, body->'options');
        -- A repeated option tuple is invalid data on every path, matching the batch pre-check.
        IF EXISTS (SELECT FROM public.product_variant s
            WHERE s.product_id = parent.id AND s.id <> physical_id AND s.deleted_at IS NULL
              AND s.metadata->'options' = body->'options') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    price_set_key := 'pset_' || physical_id;
    IF creating THEN
        INSERT INTO public.product_variant (id, product_id, title, sku, barcode, ean, upc, manage_inventory, metadata)
        VALUES (physical_id, parent.id, external_title, 'admin:' || length(t) || ':' || t || ':' || external_sku,
            body->>'barcode', body->>'ean', body->>'upc',
            false, jsonb_build_object('external_id', variant_key, 'sku', external_sku, 'options', coalesce(body->'options', '{}'::jsonb)))
        RETURNING * INTO v;
        INSERT INTO public.price_set (id) VALUES (price_set_key);
        INSERT INTO public.product_variant_price_set (id, variant_id, price_set_id)
        VALUES ('pvps_' || physical_id, physical_id, price_set_key);
        INSERT INTO public.price (id, price_set_id, currency_code, amount, raw_amount)
        VALUES ('price_' || physical_id, price_set_key, 'usd', new_amount, shop.raw(new_amount));
    ELSE
        UPDATE public.product_variant s
        SET title = coalesce(external_title, s.title),
            barcode = CASE WHEN body ? 'barcode' THEN body->>'barcode' ELSE s.barcode END,
            ean = CASE WHEN body ? 'ean' THEN body->>'ean' ELSE s.ean END,
            upc = CASE WHEN body ? 'upc' THEN body->>'upc' ELSE s.upc END,
            sku = coalesce('admin:' || length(t) || ':' || t || ':' || external_sku, s.sku),
            allow_backorder = coalesce((body->>'allow_backorder')::boolean, s.allow_backorder),
            manage_inventory = coalesce((body->>'manage_inventory')::boolean, s.manage_inventory),
            metadata = s.metadata || jsonb_strip_nulls(jsonb_build_object('sku', external_sku))
                || CASE WHEN body ? 'options' THEN jsonb_build_object('options', body->'options') ELSE '{}'::jsonb END,
            updated_at = statement_timestamp()
        WHERE s.id = physical_id RETURNING * INTO v;
    END IF;
    IF body ? 'prices' THEN
        override_amount := shop.catalog_variant_prices(t, price_set_key, physical_id, body->'prices', batch AND NOT generated_id);
    END IF;
    new_amount := coalesce(override_amount, new_amount);
    IF new_amount IS NOT NULL AND (NOT creating OR override_amount IS NOT NULL) THEN
        UPDATE public.price SET amount = new_amount,
            raw_amount = shop.raw(new_amount), updated_at = statement_timestamp()
        WHERE id = 'price_' || physical_id AND price_set_id = price_set_key AND deleted_at IS NULL;
    END IF;
    IF body ? 'manage_inventory' THEN PERFORM shop.catalog_variant_inventory(t, v); END IF;
    RETURN v;
EXCEPTION
    WHEN unique_violation OR foreign_key_violation THEN PERFORM shop.reject(409);
END;
$$;

CREATE FUNCTION shop.catalog_variant_delete(t text, parent public.product, variant_key text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    physical_id text;
    item_id text;
BEGIN
    IF NOT shop.catalog_variant_key(variant_key) THEN PERFORM shop.reject(400); END IF;
    SELECT v.id INTO physical_id FROM public.product_variant v
    WHERE v.product_id = parent.id AND v.metadata->>'external_id' = variant_key AND v.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF EXISTS (SELECT FROM public.cart_line_item l JOIN public.cart c ON c.id = l.cart_id
        WHERE c.metadata->>'tenant' = t AND c.completed_at IS NULL AND c.deleted_at IS NULL
          AND l.variant_id IN (physical_id, variant_key) AND l.deleted_at IS NULL)
    OR EXISTS (SELECT FROM public.order_line_item l JOIN public.order_item i ON i.item_id = l.id
        JOIN public."order" o ON o.id = i.order_id
        WHERE o.metadata->>'tenant' = t AND o.is_draft_order AND o.status <> 'canceled'
          AND o.deleted_at IS NULL AND l.variant_id IN (physical_id, variant_key) AND l.deleted_at IS NULL) THEN
        PERFORM shop.reject(409);
    END IF;
    UPDATE public.product_variant SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
    WHERE id = physical_id;
    -- Retire the variant's own price rows and price-set link. shop.variant_base_price follows
    -- live links, so a live link would keep selling the deleted variant's price. Price-list
    -- rows belong to the list, not the variant, and stay untouched.
    UPDATE public.price SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
    WHERE deleted_at IS NULL AND price_list_id IS NULL AND price_set_id IN (
        SELECT l.price_set_id FROM public.product_variant_price_set l
        WHERE l.variant_id = physical_id AND l.deleted_at IS NULL);
    UPDATE public.product_variant_price_set SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
    WHERE variant_id = physical_id AND deleted_at IS NULL;
    -- The set is located through the variant rather than by handle, because the links above are
    -- already retired and shop.publish names its set after the product. It is retired only when no
    -- live link and no live price row is left behind.
    UPDATE public.price_set SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
    WHERE deleted_at IS NULL AND id IN (
        SELECT l.price_set_id FROM public.product_variant_price_set l WHERE l.variant_id = physical_id)
      AND NOT EXISTS (SELECT FROM public.product_variant_price_set l
          WHERE l.price_set_id = price_set.id AND l.deleted_at IS NULL)
      AND NOT EXISTS (SELECT FROM public.price p
          WHERE p.price_set_id = price_set.id AND p.deleted_at IS NULL);
    -- Detach the inventory links, then remove the item this route auto-created for the variant
    -- alone. An item another live variant still uses, or one holding reserved stock for a placed
    -- order, is left in place: the guard style above is about live references, and inventory
    -- history outlives the catalog row that borrowed it.
    UPDATE public.product_variant_inventory_item SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
    WHERE variant_id = physical_id AND deleted_at IS NULL;
    SELECT i.id INTO item_id FROM public.inventory_item i
    WHERE i.deleted_at IS NULL AND i.id = 'iitem_' || shop.pid(t, 'inv_' || physical_id)
      AND i.metadata->'bloodline'->>'tenant' = t AND i.metadata->>'variant' = physical_id
      AND NOT EXISTS (SELECT FROM public.product_variant_inventory_item l
          JOIN public.product_variant s ON s.id = l.variant_id AND s.deleted_at IS NULL
          WHERE l.inventory_item_id = i.id AND l.deleted_at IS NULL)
      AND NOT EXISTS (SELECT FROM public.reservation_item r
          WHERE r.inventory_item_id = i.id AND r.deleted_at IS NULL)
      AND NOT EXISTS (SELECT FROM public.inventory_level l
          WHERE l.inventory_item_id = i.id AND l.deleted_at IS NULL
            AND coalesce(l.reserved_quantity, 0) > 0);
    IF FOUND THEN
        UPDATE public.inventory_level SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
        WHERE inventory_item_id = item_id AND deleted_at IS NULL;
        UPDATE public.inventory_item SET deleted_at = statement_timestamp(), updated_at = statement_timestamp()
        WHERE id = item_id;
    END IF;
END;
$$;

CREATE FUNCTION shop.catalog_variant_append(t text, parent public.product, body jsonb)
RETURNS public.product_variant LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    key text := shop.uid('variant_');
    amount jsonb;
    written public.product_variant;
BEGIN
    IF jsonb_typeof(body) <> 'object' OR body ?| ARRAY['id','unit_price']
       OR jsonb_typeof(body->'prices') IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    SELECT p->'amount' INTO amount FROM jsonb_array_elements(body->'prices') p
    WHERE p->>'currency_code'='usd' AND NOT p ? 'rules' LIMIT 1;
    body := jsonb_build_object('id',key,'sku',key,'unit_price',coalesce(amount,'0'::jsonb)) || body;
    PERFORM shop.catalog_variant_validate(body,true,true,true);
    written := shop.catalog_variant_write(t,parent,key,body,true,true,true);
    UPDATE public.product_variant SET manage_inventory=true,
        metadata=metadata || '{"price_list_minor_units":true}'::jsonb
    WHERE id=key RETURNING * INTO written;
    PERFORM shop.catalog_variant_inventory(t,written);
    RETURN written;
END $$;

CREATE FUNCTION shop.api_variants_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
BEGIN
    IF NOT body ? 'id' AND body ? 'prices' THEN
        parent := shop.catalog_variant_parent(t,rid,true);
        PERFORM shop.catalog_variant_append(t,parent,body);
        RETURN shop.catalog_product_detail(t,rid,'{}');
    END IF;
    PERFORM shop.catalog_variant_validate(body, true, false);
    parent := shop.catalog_variant_parent(t, rid, true);
    PERFORM shop.catalog_variant_write(t, parent, body->>'id', body, true, false);
    RETURN jsonb_build_object('variant', (body - 'unit_price') || jsonb_build_object(
        'unit_price', (body->>'unit_price')::numeric));
END;
$$;

CREATE FUNCTION shop.api_post_products_id_variants_variant(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
    kept text[];
    product_doc jsonb;
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
BEGIN
    PERFORM shop.catalog_variant_check_query(query);
    kept := shop.catalog_variant_fields(query->>'fields', ARRAY['id','title','status','options',
        'shipping_profile_id','manage_inventory','requires_shipping','variants']) || ARRAY['id','variants'];
    PERFORM shop.catalog_variant_validate(body, false, false);
    parent := shop.catalog_variant_parent(t, rid, true);
    PERFORM shop.catalog_variant_write(t, parent, sub_id, body, false, false);
    product_doc := jsonb_build_object(
        'id', rid, 'title', parent.title, 'status', parent.status,
        'options', coalesce(parent.metadata->'options', '{}'::jsonb),
        'shipping_profile_id', (SELECT l.shipping_profile_id FROM public.product_shipping_profile l
            WHERE l.product_id = parent.id AND l.deleted_at IS NULL ORDER BY l.id LIMIT 1),
        'manage_inventory', coalesce((parent.metadata->>'manage_inventory')::boolean, true),
        'requires_shipping', coalesce((parent.metadata->>'requires_shipping')::boolean, true),
        'variants', coalesce((SELECT jsonb_agg(shop.catalog_variant_document(v, rid)
            ORDER BY v.metadata->>'external_id') FROM public.product_variant v
            WHERE v.product_id = parent.id AND v.metadata ? 'external_id' AND v.deleted_at IS NULL), '[]'::jsonb));
    RETURN jsonb_build_object('product', (SELECT jsonb_object_agg(f.key, f.value)
        FROM jsonb_each(product_doc) f WHERE f.key = ANY(kept)));
END;
$$;

CREATE FUNCTION shop.api_delete_products_id_variants_variant(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
BEGIN
    PERFORM shop.catalog_variant_check_query(query);
    PERFORM shop.catalog_variant_fields(query->>'fields', ARRAY[]::text[]);
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    parent := shop.catalog_variant_parent(t, rid, true);
    PERFORM shop.catalog_variant_delete(t, parent, sub_id);
    RETURN jsonb_build_object('id', sub_id, 'object', 'product_variant', 'deleted', true);
END;
$$;

CREATE FUNCTION shop.api_variantbatch_post_products_id_variants_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
    lane text;
    entry jsonb;
    variant_key text;
    v public.product_variant;
    doc jsonb;
    handles text[] := '{}';
    skus text[] := '{}';
    options jsonb[] := '{}';
    result jsonb := '{"created":[],"updated":[],"deleted":[]}';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['create','update','delete'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Validate the entire batch shape and duplicate keys before taking locks.
    FOREACH lane IN ARRAY ARRAY['delete','update','create'] LOOP
        IF NOT body ? lane THEN CONTINUE; END IF;
        IF jsonb_typeof(body->lane) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->lane) + cardinality(handles) > 8 THEN PERFORM shop.reject(400); END IF;
        FOR entry IN SELECT value FROM jsonb_array_elements(body->lane) LOOP
            IF lane = 'delete' THEN
                variant_key := entry #>> '{}';
                IF jsonb_typeof(entry) IS DISTINCT FROM 'string' OR NOT shop.catalog_variant_key(variant_key) THEN
                    PERFORM shop.reject(400);
                END IF;
            ELSE
                IF jsonb_typeof(entry) <> 'object' THEN PERFORM shop.reject(400); END IF;
                IF lane = 'update' THEN
                    IF jsonb_typeof(entry->'id') IS DISTINCT FROM 'string' OR NOT shop.catalog_variant_key(entry->>'id')
                        THEN PERFORM shop.reject(400); END IF;
                    PERFORM shop.catalog_variant_validate(entry-'id',false,false);
                ELSIF entry ? 'id' THEN
                    PERFORM shop.catalog_variant_validate(entry,true,true);
                END IF;
                variant_key := entry->>'id';
                IF entry->>'sku' = ANY(skus) OR entry->'options' = ANY(options) THEN
                    PERFORM shop.reject(400);
                END IF;
                skus := array_append(skus, entry->>'sku');
                options := array_append(options, entry->'options');
            END IF;
            IF variant_key = ANY(handles) THEN PERFORM shop.reject(400); END IF;
            handles := array_append(handles, variant_key);
        END LOOP;
    END LOOP;
    IF cardinality(handles) = 0 THEN PERFORM shop.reject(400); END IF;
    parent := shop.catalog_variant_parent(t, rid, true);
    FOREACH lane IN ARRAY ARRAY['delete','update','create'] LOOP
        FOR entry IN SELECT value FROM jsonb_array_elements(coalesce(body->lane, '[]'::jsonb)) LOOP
            IF lane = 'delete' THEN
                PERFORM shop.catalog_variant_delete(t, parent, entry #>> '{}');
                doc := entry;
            ELSE
                IF lane = 'update' THEN
                    v := shop.catalog_variant_write(t,parent,entry->>'id',entry-'id',false,false);
                ELSIF NOT entry ? 'id' THEN
                    v := shop.catalog_variant_append(t,parent,entry);
                ELSE
                    v := shop.catalog_variant_write(t,parent,entry->>'id',entry,true,true);
                END IF;
                doc := shop.catalog_variant_document(v, rid)
                    - ARRAY['allow_backorder','manage_inventory','inventory_items','created_at','updated_at'];
                doc := jsonb_set(doc, '{prices}', coalesce((
                    SELECT jsonb_agg(p.value - 'variant_id' ORDER BY p.value->>'currency_code')
                    FROM jsonb_array_elements(doc->'prices') p
                ), '[]'::jsonb));
            END IF;
            result := jsonb_set(result, ARRAY[lane || 'd'], result->(lane || 'd') || jsonb_build_array(doc));
        END LOOP;
    END LOOP;
    RETURN result;
END;
$$;

GRANT UPDATE (updated_at) ON public.product TO shop;
GRANT UPDATE (title, sku, barcode, ean, upc, metadata, allow_backorder, manage_inventory, updated_at, deleted_at)
    ON public.product_variant TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.product_variant_inventory_item TO shop;
GRANT UPDATE (deleted_at) ON public.price TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.product_variant_price_set, public.price_set TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.inventory_item, public.inventory_level TO shop;
GRANT SELECT ON public.product_shipping_profile, public.price_rule TO shop;
GRANT SELECT ON public.product_option, public.product_option_value, public.product_product_option,
    public.reservation_item TO shop;
GRANT INSERT ON public.price_rule TO shop;
