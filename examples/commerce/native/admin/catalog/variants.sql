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
                'amount', trim_scale(p.amount * CASE WHEN p.currency_code = 'usd'
                    AND NOT starts_with(p.id, 'price_vbatch_') THEN 1 ELSE 100 END))
                || CASE WHEN p.min_quantity IS NULL AND p.max_quantity IS NULL THEN '{}'::jsonb
                    ELSE jsonb_build_object('min_quantity', p.min_quantity, 'max_quantity', p.max_quantity) END
                || CASE WHEN r.id IS NULL THEN '{}'::jsonb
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
        'status','variants','shipping_profile_id','requires_shipping'];
    entry text;
    head text;
    seen text[] := '{}';
    kept text[] := '{}';
BEGIN
    IF fields IS NULL THEN RETURN allowed; END IF;
    IF fields = '' THEN PERFORM shop.reject(400); END IF;
    FOREACH entry IN ARRAY string_to_array(fields, ',') LOOP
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
    PERFORM shop.catalog_variant_check_query(body);
    page_limit := coalesce((body->>'limit')::integer, 50);
    page_offset := coalesce((body->>'offset')::integer, 0);
    kept := shop.catalog_variant_fields(body->>'fields', allowed) || ARRAY['id'];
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
             FROM jsonb_each(shop.catalog_variant_document(v, product_key)) f WHERE f.key = ANY(kept)))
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
             WHERE f.key = ANY(kept)) ORDER BY page.position), '[]'::jsonb)) INTO result FROM page;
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

CREATE FUNCTION shop.catalog_variant_validate(body jsonb, entire boolean, batch boolean) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    allowed text[] := ARRAY['title','sku','unit_price','options','allow_backorder','manage_inventory','prices'];
    required text[] := ARRAY['id','title','sku','unit_price','options'];
BEGIN
    IF entire THEN
        IF batch THEN required := required || ARRAY['prices']; END IF;
        allowed := required;
    END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb OR
       body - allowed <> '{}'::jsonb OR (entire AND NOT body ?& required) OR
       (entire AND (jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
                  OR NOT shop.catalog_variant_key(body->>'id'))) OR
       (body ? 'title' AND (jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
                  OR body->>'title' !~ '[^[:space:]]' OR octet_length(body->>'title') > 512)) OR
       (body ? 'sku' AND (jsonb_typeof(body->'sku') IS DISTINCT FROM 'string'
                  OR body->>'sku' COLLATE "C" !~ '^[ -~]{1,64}$' OR btrim(body->>'sku') = '')) OR
       (body ? 'unit_price' AND (jsonb_typeof(body->'unit_price') IS DISTINCT FROM 'number'
                  OR body->>'unit_price' !~ '^[0-9]{1,9}$')) OR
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
           code COLLATE "C" !~ '^[a-z]{3}$' OR code = ANY(currencies) OR
           jsonb_typeof(entry->'amount') IS DISTINCT FROM 'number' OR
           entry->>'amount' !~ '^[0-9]{1,9}$' OR
           (entry ? 'id' AND (jsonb_typeof(entry->'id') IS DISTINCT FROM 'string'
               OR NOT shop.catalog_variant_key(entry->>'id'))) OR
           (code <> 'usd' AND entry ?| ARRAY['min_quantity','max_quantity','rules']) THEN
            PERFORM shop.reject(400);
        END IF;
        currencies := array_append(currencies, code);
        amount := (entry->>'amount')::numeric;
        IF amount > (CASE WHEN code = 'usd' AND NOT batch THEN 1000000 ELSE 100000000 END) THEN
            PERFORM shop.reject(400);
        END IF;
        IF batch OR code <> 'usd' THEN amount := trim_scale(amount / 100); END IF;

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
    creating boolean, batch boolean) RETURNS public.product_variant
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    v public.product_variant;
    physical_id text;
    price_set_key text;
    external_sku text := body->>'sku';
    external_title text := body->>'title';
    new_amount numeric := (body->>'unit_price')::numeric / 100;
    override_amount numeric;
BEGIN
    IF NOT shop.catalog_variant_key(variant_key) THEN PERFORM shop.reject(400); END IF;
    IF NOT creating AND NOT batch THEN
        external_sku := btrim(external_sku);
        external_title := regexp_replace(external_title, '^[[:space:]]+|[[:space:]]+$', '', 'g');
    END IF;
    IF creating THEN
        IF EXISTS (SELECT FROM public.product_variant s JOIN public.product p ON p.id = s.product_id
            WHERE p.metadata->>'tenant' = t AND s.metadata->>'external_id' = variant_key
              AND p.deleted_at IS NULL AND s.deleted_at IS NULL) THEN
            PERFORM shop.reject(409);
        END IF;
        physical_id := shop.uid('variant_admin_');
    ELSE
        SELECT * INTO v FROM public.product_variant s
        WHERE s.product_id = parent.id AND s.metadata->>'external_id' = variant_key AND s.deleted_at IS NULL
        FOR UPDATE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        physical_id := v.id;
    END IF;
    IF body ? 'options' AND EXISTS (SELECT FROM public.product_variant s
        WHERE s.product_id = parent.id AND s.id <> physical_id AND s.deleted_at IS NULL
          AND s.metadata->'options' = body->'options') THEN
        PERFORM shop.reject(409);
    END IF;
    price_set_key := 'pset_' || physical_id;
    IF creating THEN
        INSERT INTO public.product_variant (id, product_id, title, sku, manage_inventory, metadata)
        VALUES (physical_id, parent.id, external_title, 'admin:' || length(t) || ':' || t || ':' || external_sku,
            false, jsonb_build_object('external_id', variant_key, 'sku', external_sku, 'options', body->'options'))
        RETURNING * INTO v;
        INSERT INTO public.price_set (id) VALUES (price_set_key);
        INSERT INTO public.product_variant_price_set (id, variant_id, price_set_id)
        VALUES ('pvps_' || physical_id, physical_id, price_set_key);
        INSERT INTO public.price (id, price_set_id, currency_code, amount, raw_amount)
        VALUES ('price_' || physical_id, price_set_key, 'usd', new_amount, shop.raw(new_amount));
    ELSE
        UPDATE public.product_variant s
        SET title = coalesce(external_title, s.title),
            sku = coalesce('admin:' || length(t) || ':' || t || ':' || external_sku, s.sku),
            allow_backorder = coalesce((body->>'allow_backorder')::boolean, s.allow_backorder),
            manage_inventory = coalesce((body->>'manage_inventory')::boolean, s.manage_inventory),
            metadata = s.metadata || jsonb_strip_nulls(jsonb_build_object('sku', external_sku))
                || CASE WHEN body ? 'options' THEN jsonb_build_object('options', body->'options') ELSE '{}'::jsonb END,
            updated_at = statement_timestamp()
        WHERE s.id = physical_id RETURNING * INTO v;
    END IF;
    IF body ? 'prices' THEN
        override_amount := shop.catalog_variant_prices(t, price_set_key, physical_id, body->'prices', batch);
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
END;
$$;

CREATE FUNCTION shop.api_variants_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
BEGIN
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
                PERFORM shop.catalog_variant_validate(entry, true, true);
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
                v := shop.catalog_variant_write(t, parent, entry->>'id', entry, lane = 'create', true);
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
GRANT UPDATE (title, sku, metadata, allow_backorder, manage_inventory, updated_at, deleted_at)
    ON public.product_variant TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.product_variant_inventory_item TO shop;
GRANT UPDATE (deleted_at) ON public.price TO shop;
GRANT SELECT ON public.product_shipping_profile, public.price_rule TO shop;
GRANT INSERT ON public.price_rule TO shop;
