-- P05 Product Lane: SQL Read Path Enhancements
-- Provides enhanced product/variant list and detail projections with Medusa-compatible
-- field selection, filtering, pagination, counts, and response envelopes.
-- All functions are prefixed with p05_ to avoid collisions with other lanes.

-- ============================================================================
-- P05 Product List Filters: Extended filter validation for Medusa compatibility
-- ============================================================================

CREATE FUNCTION shop.p05_product_list_filters(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    name text;
    input jsonb;
    values text[];
    filters jsonb := '{}'::jsonb;
BEGIN
    -- Validate body is an object
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;

    FOR name, input IN SELECT key, value FROM jsonb_each(body) LOOP
        -- Pass through string-only query params
        IF name = ANY(ARRAY['q','limit','offset','order','fields','is_giftcard',
            'variants[manage_inventory]','variants[allow_backorder]']) THEN
            IF jsonb_typeof(input) <> 'string' THEN PERFORM shop.reject(400); END IF;
            filters := filters || jsonb_build_object(name, input);
            CONTINUE;
        END IF;

        -- Validate allowed filter keys (extends catalog_product_filters)
        IF NOT name = ANY(ARRAY['id','title','handle','status','external_id','category_id',
            'collection_id','tag_id','type_id','sales_channel_id','price_list_id','option_id','option_value_id',
            'variants[id]','variants[sku]','variants[ean]','variants[upc]','variants[barcode]',
            'deleted_at','with_deleted']) THEN
            PERFORM shop.reject(400);
        END IF;

        -- Normalize single values to arrays
        IF jsonb_typeof(input) = 'string' THEN input := jsonb_build_array(input); END IF;
        IF jsonb_typeof(input) <> 'array' OR EXISTS (
            SELECT FROM jsonb_array_elements(input) v WHERE jsonb_typeof(v) <> 'string'
        ) THEN PERFORM shop.reject(400); END IF;

        -- Split comma-separated values within array elements
        SELECT array_agg(part) INTO values
        FROM jsonb_array_elements_text(input) v
        CROSS JOIN LATERAL unnest(string_to_array(v, ',')) part;

        -- Validate array size and individual values
        IF coalesce(cardinality(values), 0) NOT BETWEEN 1 AND 32 OR EXISTS (
            SELECT FROM unnest(values) v WHERE octet_length(v) NOT BETWEEN 1 AND 512
                OR v <> btrim(v) OR v ~ '[[:cntrl:]]'
                OR (name IN ('id','category_id','collection_id','tag_id','type_id',
                             'sales_channel_id','price_list_id','option_id','option_value_id','variants[id]')
                    AND v COLLATE "C" !~ '^[a-zA-Z0-9_-]{1,96}$')
                OR (name = 'status' AND v NOT IN ('draft','proposed','published','rejected'))
        ) THEN PERFORM shop.reject(400); END IF;

        filters := filters || jsonb_build_object(name, values);
    END LOOP;
    RETURN filters;
END;
$$;

-- ============================================================================
-- P05 Product Variant Fields: Extended field selection for variant responses
-- ============================================================================

CREATE FUNCTION shop.p05_variant_fields(fields text) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    defaults CONSTANT text[] := ARRAY['id','product_id','sku','title','unit_price','options',
        'allow_backorder','manage_inventory','inventory_items','prices','created_at','updated_at',
        'inventory_quantity','ean','upc','barcode'];
    selected text[] := defaults;
    entry text;
    head text;
BEGIN
    IF fields IS NULL THEN RETURN selected; END IF;
    IF fields = '' OR octet_length(fields) > 2048 THEN PERFORM shop.reject(400); END IF;

    -- If explicit field list provided (no wildcard), start with id only
    IF EXISTS (SELECT FROM unnest(string_to_array(fields, ',')) f
        WHERE f !~ '^[-+* ]' AND right(f, 2) <> '.*') THEN
        selected := ARRAY['id'];
    END IF;

    FOREACH entry IN ARRAY string_to_array(fields, ',') LOOP
        entry := ltrim(entry, ' ');
        head := split_part(ltrim(entry, '+-*'), '.', 1);

        -- Validate field pattern
        IF entry COLLATE "C" !~ '^[-+]?\*?[a-z0-9_]+(\.[a-z0-9_]+){0,3}(\.\*)?$'
           OR NOT head = ANY(defaults) THEN PERFORM shop.reject(400); END IF;

        -- Handle prices subfield specially
        IF ltrim(entry,'+-*') = 'prices' THEN
            selected := array_remove(selected,'prices');
            IF NOT starts_with(entry,'-') THEN selected := array_append(selected,'prices'); END IF;
            IF starts_with(entry,'-') THEN CONTINUE; END IF;
        END IF;

        -- Apply include/exclude logic
        IF starts_with(entry, '-') THEN
            IF head <> 'id' THEN selected := array_remove(selected, head); END IF;
        ELSIF NOT head = ANY(selected) THEN selected := array_append(selected, head);
        END IF;
    END LOOP;
    RETURN selected;
END;
$$;

-- ============================================================================
-- P05 Product Document: Enhanced projection with Medusa-compatible default keys
-- ============================================================================

CREATE FUNCTION shop.p05_product_document(t text, p public.product, base jsonb, selected text[])
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    product_key text := p.metadata->>'external_id';
    result jsonb := (to_jsonb(p) - 'metadata') || coalesce(base,'{}') || jsonb_build_object(
        'id', product_key, 'metadata', p.metadata - ARRAY['tenant','external_id']);
BEGIN
    -- Images with rank ordering
    IF 'images' = ANY(selected) THEN
        result := result || jsonb_build_object('images', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', i.id, 'url', i.url, 'rank', i.rank,
                'created_at',i.created_at,'updated_at',i.updated_at) ORDER BY i.rank, i.id)
            FROM public.image i WHERE i.product_id = p.id AND i.deleted_at IS NULL), '[]'::jsonb));
    END IF;

    -- Variants with prices and inventory
    IF 'variants' = ANY(selected) THEN
        result := result || jsonb_build_object('variants', coalesce((
            SELECT jsonb_agg(shop.catalog_variant_document(v, product_key)
                - CASE WHEN 'variants.prices' = ANY(selected) THEN ARRAY[]::text[] ELSE ARRAY['prices'] END
                ORDER BY v.variant_rank, v.id)
            FROM public.product_variant v WHERE v.product_id = p.id AND v.deleted_at IS NULL), '[]'::jsonb));
    END IF;

    -- Taxonomy links (categories, collection, tags, type)
    IF selected && ARRAY['categories','collection','tags','type'] THEN
        result := result || (
            SELECT jsonb_build_object('categories', links->'categories',
                'collection', links->'collections'->0, 'tags', links->'tags', 'type', links->'types'->0)
            FROM (SELECT shop.api_get_products_one_taxonomy(t, '', product_key, '', '', '{}')->'catalog_links' AS links) s
        );
    END IF;

    -- Options with values
    IF 'options' = ANY(selected) THEN
        result := result || jsonb_build_object('options',
            coalesce((SELECT jsonb_agg(d.document || jsonb_build_object('updated_at',o.updated_at,
                'values',coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'value',v.value,
                    'option_id',d.id) ORDER BY v.rank,v.id)
                    FROM public.product_product_option_value choice
                    JOIN public.product_option_value v ON v.id = choice.product_option_value_id
                        AND v.option_id = o.id AND v.deleted_at IS NULL
                    WHERE choice.product_product_option_id = l.id AND choice.deleted_at IS NULL),'[]'::jsonb))
                ORDER BY l.rank,l.created_at,l.id)
                FROM public.product_product_option l
                JOIN shop.catalog_option_defs(t) d ON d.internal_id = l.product_option_id
                JOIN public.product_option o ON o.id = d.internal_id
                WHERE l.product_id = p.id AND l.deleted_at IS NULL),
                shop.api_get_products_id_options(t, '', product_key, '', '', '{}')->'product_options'));
    END IF;

    -- Sales channels
    IF 'sales_channels' = ANY(selected) THEN
        result := result || jsonb_build_object('sales_channels', coalesce((
            SELECT jsonb_agg(shop.catalog_channel_doc(c) ORDER BY c.id)
            FROM public.product_sales_channel link
            JOIN public.sales_channel c ON c.id = link.sales_channel_id AND c.deleted_at IS NULL
                AND c.metadata->>'tenant' = t
            WHERE link.product_id = p.id AND link.deleted_at IS NULL), '[]'::jsonb));
    END IF;

    RETURN shop.edits_project(result, selected);
END;
$$;

-- ============================================================================
-- P05 Product List: Enhanced list with extended filters and pagination
-- ============================================================================

CREATE FUNCTION shop.p05_product_list(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    filters jsonb := shop.p05_product_list_filters(body);
    term text := nullif(filters->>'q','');
    sort_key text := coalesce(filters->>'order','id');
    selected text[] := shop.catalog_product_fields(filters->>'fields');
    page_limit integer;
    page_offset integer;
    include_deleted boolean := coalesce((filters->>'with_deleted')::boolean, false);
    deleted_since timestamp with time zone := null;
    result jsonb;
BEGIN
    -- Validate search term
    IF (term IS NOT NULL AND (octet_length(term) > 64 OR term <> btrim(term) OR term ~ '[[:cntrl:]]'))
       OR (filters ? 'limit' AND filters->>'limit' !~ '^[0-9]{1,7}$')
       OR (filters ? 'offset' AND filters->>'offset' !~ '^[0-9]{1,7}$')
       OR sort_key COLLATE "C" !~ '^-?(id|title|created_at|updated_at|handle|status)$'
       OR EXISTS (
            SELECT FROM unnest(ARRAY['is_giftcard','variants[manage_inventory]','variants[allow_backorder]']) k
            WHERE filters ? k AND filters->>k NOT IN ('true','false')
       ) THEN PERFORM shop.reject(400); END IF;

    -- Parse pagination
    page_limit := coalesce((filters->>'limit')::integer, CASE WHEN term IS NULL THEN 50 ELSE 20 END);
    page_offset := coalesce((filters->>'offset')::integer, 0);
    IF page_limit NOT BETWEEN 0 AND 200 OR page_offset NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Handle deleted_at filter for soft-deleted products
    IF filters ? 'deleted_at' THEN
        deleted_since := '1990-01-26'::timestamp with time zone; -- Medusa uses this as a sentinel
    END IF;

    WITH matches AS (
        SELECT p AS product, p.metadata->>'external_id' AS id, p.title, p.handle, p.status, p.created_at, p.updated_at
        FROM public.product p
        WHERE p.metadata->>'tenant' = t AND p.metadata ? 'external_id'
          AND (NOT include_deleted OR p.deleted_at IS NULL)
          AND (include_deleted OR p.deleted_at IS NULL)
          AND (deleted_since IS NULL OR p.deleted_at >= deleted_since)
          AND (term IS NULL OR strpos(lower(p.title),lower(term)) > 0
            OR strpos(lower(p.description),lower(term)) > 0 OR EXISTS (
                SELECT FROM public.product_variant v
                WHERE v.product_id = p.id AND v.deleted_at IS NULL
                  AND strpos(lower(coalesce(v.metadata->>'sku', v.sku)),lower(term)) > 0
                  OR strpos(lower(v.ean),lower(term)) > 0
                  OR strpos(lower(v.upc),lower(term)) > 0
                  OR strpos(lower(v.barcode),lower(term)) > 0
            ))
          AND (NOT filters ? 'id' OR (filters->'id') ? (p.metadata->>'external_id'))
          AND (NOT filters ? 'title' OR (filters->'title') ? p.title)
          AND (NOT filters ? 'handle' OR (filters->'handle') ? p.handle)
          AND (NOT filters ? 'status' OR (filters->'status') ? p.status)
          AND (NOT filters ? 'external_id' OR (filters->'external_id') ? p.external_id)
          AND (NOT filters ? 'is_giftcard' OR filters->>'is_giftcard' = p.is_giftcard::text)
          AND (NOT filters ? 'collection_id' OR EXISTS (
              SELECT FROM public.product_collection c WHERE c.id = p.collection_id
                AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND (filters->'collection_id') ? c.id))
          AND (NOT filters ? 'type_id' OR EXISTS (
              SELECT FROM public.product_type y WHERE y.id = p.type_id
                AND y.metadata->>'tenant' = t AND y.deleted_at IS NULL AND (filters->'type_id') ? y.id))
          AND (NOT filters ? 'category_id' OR EXISTS (
              SELECT FROM public.product_category_product l
              JOIN public.product_category c ON c.id = l.product_category_id AND c.deleted_at IS NULL
                AND c.metadata->>'tenant' = t
              WHERE l.product_id = p.id AND (filters->'category_id') ? c.id))
          AND (NOT filters ? 'tag_id' OR EXISTS (
              SELECT FROM public.product_tags l
              JOIN public.product_tag g ON g.id = l.product_tag_id AND g.deleted_at IS NULL
                AND g.metadata->>'tenant' = t
              WHERE l.product_id = p.id AND (filters->'tag_id') ? g.id))
          AND (NOT filters ? 'sales_channel_id' OR EXISTS (
              SELECT FROM public.product_sales_channel l
              JOIN public.sales_channel c ON c.id = l.sales_channel_id AND c.deleted_at IS NULL
                AND c.metadata->>'tenant' = t
              WHERE l.product_id = p.id AND l.deleted_at IS NULL
                AND (filters->'sales_channel_id') ? coalesce(c.metadata->>'external_id', c.id)))
          AND (NOT filters ? 'price_list_id' OR EXISTS (
              SELECT FROM public.product_variant v
              JOIN public.product_variant_price_set vp ON vp.variant_id = v.id AND vp.deleted_at IS NULL
              JOIN public.price_set ps ON ps.id = vp.price_set_id AND ps.deleted_at IS NULL
              JOIN public.price r ON r.price_set_id = ps.id AND r.deleted_at IS NULL
              JOIN public.price_list l ON l.id = r.price_list_id AND l.deleted_at IS NULL
                AND l.metadata->>'tenant' = t
              WHERE v.product_id = p.id AND v.deleted_at IS NULL
                AND (filters->'price_list_id') ? coalesce(l.metadata->>'external_id', l.id)))
          AND (NOT filters ? 'option_id' OR EXISTS (
              SELECT FROM public.product_product_option l
              JOIN shop.catalog_option_defs(t) o ON o.internal_id = l.product_option_id
              WHERE l.product_id = p.id AND l.deleted_at IS NULL AND (filters->'option_id') ? o.id))
          AND (NOT filters ? 'option_value_id' OR EXISTS (
              SELECT FROM public.product_product_option l
              JOIN shop.catalog_option_defs(t) o ON o.internal_id = l.product_option_id
              JOIN public.product_product_option_value choice ON choice.product_product_option_id = l.id
                AND choice.deleted_at IS NULL
              JOIN public.product_option_value v ON v.id = choice.product_option_value_id
                AND v.option_id = o.internal_id AND v.deleted_at IS NULL
              WHERE l.product_id = p.id AND l.deleted_at IS NULL AND (filters->'option_value_id') ? v.id))
          AND shop.catalog_product_variants_match(p.id, filters)
    ), ordered AS (
        SELECT *, row_number() OVER (ORDER BY
            CASE sort_key WHEN '-id' THEN id WHEN '-title' THEN title WHEN '-handle' THEN handle WHEN '-status' THEN status END DESC,
            CASE sort_key WHEN 'title' THEN title WHEN 'handle' THEN handle WHEN 'status' THEN status END,
            CASE sort_key WHEN '-created_at' THEN created_at WHEN '-updated_at' THEN updated_at END DESC,
            CASE sort_key WHEN 'created_at' THEN created_at WHEN 'updated_at' THEN updated_at END,
            id) AS position FROM matches
    ), page AS (
        SELECT * FROM ordered ORDER BY position LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('count', (SELECT count(*) FROM matches), 'limit', page_limit, 'offset', page_offset,
        'products', coalesce(jsonb_agg(shop.p05_product_document(t, page.product,
            jsonb_build_object('unit_price', base.unit_price, 'stock', base.stock), selected)
            ORDER BY page.position), '[]'::jsonb)) INTO result
    FROM page LEFT JOIN LATERAL shop.product_rows(t, false, page.id) base ON true;

    IF term IS NOT NULL THEN result := result || jsonb_build_object('q', term); END IF;
    RETURN result;
END;
$$;

-- ============================================================================
-- P05 Product Get: Enhanced detail with full field expansion
-- ============================================================================

CREATE FUNCTION shop.p05_product_get(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    selected text[] := shop.catalog_product_fields(body->>'fields');
    result jsonb;
    p public.product;
BEGIN
    -- Validate product ID
    IF rid IS NULL OR rid = '' OR NOT shop.catalog_variant_key(rid) THEN PERFORM shop.reject(404); END IF;

    -- Fetch product
    SELECT * INTO p FROM public.product p
    WHERE p.id = shop.pid(t, rid) AND p.metadata->>'tenant' = t
      AND p.metadata->>'external_id' = rid AND p.deleted_at IS NULL;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- Build document with full expansion
    SELECT jsonb_build_object('product', shop.p05_product_document(t, p,
        jsonb_build_object('unit_price', base.unit_price, 'stock', base.stock), selected))
    INTO result
    FROM shop.product_rows(t, false, rid) base;

    IF NOT FOUND THEN
        -- Fallback without base pricing
        SELECT jsonb_build_object('product', shop.p05_product_document(t, p, '{}'::jsonb, selected))
        INTO result;
    END IF;

    RETURN result;
END;
$$;

-- ============================================================================
-- P05 Variant List: Enhanced variant listing with inventory quantity
-- ============================================================================

CREATE FUNCTION shop.p05_variant_list(t text, who text, product_key text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    allowed CONSTANT text[] := ARRAY['id','product_id','sku','title','unit_price','options',
        'allow_backorder','manage_inventory','inventory_items','prices','created_at','updated_at',
        'inventory_quantity','ean','upc','barcode'];
    owned_id text;
    result jsonb;
    term text := btrim(body->>'q');
    sort_key text := coalesce(body->>'order', 'id');
    page_limit integer;
    page_offset integer;
    kept text[];
    sku_filter text := body->>'sku';
    manage_inv_filter text := body->>'manage_inventory';
BEGIN
    -- Validate query parameters
    PERFORM shop.catalog_variant_check_query(body);
    IF body ?| ARRAY['sku','manage_inventory'] AND product_key IS NULL THEN PERFORM shop.reject(400); END IF;

    -- Parse pagination
    page_limit := coalesce((body->>'limit')::integer, 50);
    page_offset := coalesce((body->>'offset')::integer, 0);

    -- Determine fields to keep
    kept := shop.p05_variant_fields(body->>'fields') || ARRAY['id'];

    -- Validate product ownership
    IF product_key IS NOT NULL THEN
        IF NOT shop.catalog_variant_key(product_key) THEN PERFORM shop.reject(400); END IF;
        SELECT p.id INTO owned_id FROM public.product p
        WHERE p.id = shop.pid(t, product_key) AND p.metadata->>'tenant' = t
          AND p.metadata->>'external_id' = product_key AND p.deleted_at IS NULL;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    END IF;

    -- Query variants with filters
    WITH matches AS (
        SELECT v AS variant, v.metadata->>'external_id' AS id, v.metadata->>'sku' AS sku,
            v.title, v.created_at, v.updated_at, p.metadata->>'external_id' AS external_product,
            base.amount,
            CASE WHEN v.manage_inventory THEN
                shop.variant_available(t, v.id,
                    ARRAY(SELECT location_id FROM shop.stock_locations(t)))
            ELSE 0 END AS inventory_quantity
        FROM public.product p
        JOIN public.product_variant v ON v.product_id = p.id AND v.deleted_at IS NULL
        LEFT JOIN public.price base ON base.id = 'price_' || v.id AND base.deleted_at IS NULL
        WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL
          AND (owned_id IS NULL OR p.id = owned_id)
          AND (sku_filter IS NULL OR coalesce(v.metadata->>'sku', v.sku) = sku_filter)
          AND (manage_inv_filter IS NULL OR v.manage_inventory::text = manage_inv_filter)
          AND v.metadata ? 'external_id'
          AND (term IS NULL OR strpos(lower(coalesce(v.metadata->>'sku', v.sku)), lower(term)) > 0
                            OR strpos(lower(v.title), lower(term)) > 0
                            OR strpos(lower(v.ean), lower(term)) > 0
                            OR strpos(lower(v.upc), lower(term)) > 0
                            OR strpos(lower(v.barcode), lower(term)) > 0)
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
             FROM jsonb_each(shop.catalog_variant_projection(t, page.variant, page.external_product, kept)
                 || CASE WHEN 'inventory_quantity' = ANY(kept)
                     THEN jsonb_build_object('inventory_quantity', page.inventory_quantity)
                     ELSE '{}'::jsonb END) f
             WHERE f.key = ANY(kept)) ORDER BY page.position), '[]'::jsonb)) INTO result FROM page;

    RETURN result;
END;
$$;

-- ============================================================================
-- P05 Variant Get: Enhanced variant detail with inventory quantity
-- ============================================================================

CREATE FUNCTION shop.p05_variant_get(t text, who text, product_key text, variant_key text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    allowed CONSTANT text[] := ARRAY['id','product_id','sku','title','unit_price','options',
        'allow_backorder','manage_inventory','inventory_items','prices','created_at','updated_at',
        'inventory_quantity','ean','upc','barcode'];
    owned_id text;
    result jsonb;
    kept text[];
    v public.product_variant;
    inv_qty integer;
BEGIN
    -- Validate keys
    IF NOT shop.catalog_variant_key(product_key) OR NOT shop.catalog_variant_key(variant_key) THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate product ownership
    SELECT p.id INTO owned_id FROM public.product p
    WHERE p.id = shop.pid(t, product_key) AND p.metadata->>'tenant' = t
      AND p.metadata->>'external_id' = product_key AND p.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- Determine fields
    kept := shop.p05_variant_fields(body->>'fields') || ARRAY['id'];

    -- Fetch variant
    SELECT * INTO v FROM public.product_variant v
    WHERE v.product_id = owned_id AND v.metadata->>'external_id' = variant_key AND v.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- Compute inventory quantity if requested
    IF 'inventory_quantity' = ANY(kept) THEN
        inv_qty := CASE WHEN v.manage_inventory THEN
            shop.variant_available(t, v.id,
                ARRAY(SELECT location_id FROM shop.stock_locations(t)))
        ELSE 0 END;
    END IF;

    -- Build response
    SELECT jsonb_build_object('variant',
        (SELECT jsonb_object_agg(f.key, f.value)
         FROM jsonb_each(shop.catalog_variant_projection(t, v, product_key, kept)
             || CASE WHEN 'inventory_quantity' = ANY(kept)
                 THEN jsonb_build_object('inventory_quantity', inv_qty)
                 ELSE '{}'::jsonb END) f
         WHERE f.key = ANY(kept)))
    INTO result;

    RETURN result;
END;
$$;

-- ============================================================================
-- P05 SKU Search: Case-insensitive search across all SKU-like fields
-- ============================================================================

CREATE FUNCTION shop.p05_sku_search(t text, who text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    term text := btrim(body->>'q');
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    -- Validate search term
    IF term IS NULL OR octet_length(term) NOT BETWEEN 1 AND 64 OR term ~ '[[:cntrl:]]' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Parse pagination
    page_limit := coalesce((body->>'limit')::integer, 20);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit NOT BETWEEN 1 AND 100 OR page_offset NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Search across product title, description, and all variant SKU fields (case-insensitive)
    WITH matches AS (
        SELECT p AS product, p.metadata->>'external_id' AS id, p.title, p.created_at, p.updated_at
        FROM public.product p
        WHERE p.metadata->>'tenant' = t AND p.metadata ? 'external_id' AND p.deleted_at IS NULL
          AND (strpos(lower(p.title), lower(term)) > 0
            OR strpos(lower(p.description), lower(term)) > 0
            OR EXISTS (
                SELECT FROM public.product_variant v
                WHERE v.product_id = p.id AND v.deleted_at IS NULL
                  AND (strpos(lower(coalesce(v.metadata->>'sku', v.sku)), lower(term)) > 0
                    OR strpos(lower(v.ean), lower(term)) > 0
                    OR strpos(lower(v.upc), lower(term)) > 0
                    OR strpos(lower(v.barcode), lower(term)) > 0)
            ))
    ), ordered AS (
        SELECT *, row_number() OVER (ORDER BY id) AS position FROM matches
    ), page AS (
        SELECT * FROM ordered ORDER BY position LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('count', (SELECT count(*) FROM matches),
        'limit', page_limit, 'offset', page_offset,
        'products', coalesce(jsonb_agg(
            shop.catalog_product_document(t, page.product,
                jsonb_build_object('unit_price', base.unit_price, 'stock', base.stock),
                ARRAY['id','title','variants','images'])
            ORDER BY page.position), '[]'::jsonb),
        'q', term) INTO result
    FROM page LEFT JOIN LATERAL shop.product_rows(t, false, page.id) base ON true;

    RETURN result;
END;
$$;

-- Revoke execution from PUBLIC - only authorized callers can use these functions
REVOKE EXECUTE ON FUNCTION
    shop.p05_product_list_filters(jsonb),
    shop.p05_variant_fields(text),
    shop.p05_product_document(text, public.product, jsonb, text[]),
    shop.p05_product_list(text, text, text, jsonb),
    shop.p05_product_get(text, text, text, jsonb),
    shop.p05_variant_list(text, text, text, jsonb),
    shop.p05_variant_get(text, text, text, text, jsonb),
    shop.p05_sku_search(text, text, jsonb)
FROM PUBLIC;
