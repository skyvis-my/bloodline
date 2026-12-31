-- Keep repeated values in the same filter disjunctive and combine different
-- filters conjunctively. The dispatcher already normalizes indexed brackets.
CREATE FUNCTION shop.catalog_product_filters(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    name text;
    input jsonb;
    values text[];
    filters jsonb := '{}'::jsonb;
BEGIN
    FOR name, input IN SELECT key, value FROM jsonb_each(body) LOOP
        IF name = ANY(ARRAY['q','limit','offset','order','fields','is_giftcard',
            'variants[manage_inventory]','variants[allow_backorder]']) THEN
            IF jsonb_typeof(input) <> 'string' THEN PERFORM shop.reject(400); END IF;
            filters := filters || jsonb_build_object(name, input);
            CONTINUE;
        END IF;

        IF NOT name = ANY(ARRAY['id','title','handle','status','external_id','category_id',
            'collection_id','tag_id','type_id','sales_channel_id','price_list_id','option_id','option_value_id',
            'variants[id]','variants[sku]','variants[ean]','variants[upc]','variants[barcode]']) THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(input) = 'string' THEN input := jsonb_build_array(input); END IF;
        IF jsonb_typeof(input) <> 'array' OR EXISTS (
            SELECT FROM jsonb_array_elements(input) v WHERE jsonb_typeof(v) <> 'string'
        ) THEN PERFORM shop.reject(400); END IF;
        SELECT array_agg(part) INTO values
        FROM jsonb_array_elements_text(input) v
        CROSS JOIN LATERAL unnest(string_to_array(v, ',')) part;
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

CREATE FUNCTION shop.catalog_product_variants_match(product_key text, filters jsonb)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT NOT filters ?| ARRAY['variants[id]','variants[sku]','variants[ean]','variants[upc]',
        'variants[barcode]','variants[manage_inventory]','variants[allow_backorder]']
        OR EXISTS (
            SELECT FROM public.product_variant v WHERE v.product_id = product_key AND v.deleted_at IS NULL
            AND (NOT filters ? 'variants[id]' OR (filters->'variants[id]') ? coalesce(v.metadata->>'external_id',v.id))
            AND (NOT filters ? 'variants[sku]' OR (filters->'variants[sku]') ? coalesce(v.metadata->>'sku',v.sku))
            AND (NOT filters ? 'variants[ean]' OR (filters->'variants[ean]') ? v.ean)
            AND (NOT filters ? 'variants[upc]' OR (filters->'variants[upc]') ? v.upc)
            AND (NOT filters ? 'variants[barcode]' OR (filters->'variants[barcode]') ? v.barcode)
            AND (NOT filters ? 'variants[manage_inventory]' OR filters->>'variants[manage_inventory]' = v.manage_inventory::text)
            AND (NOT filters ? 'variants[allow_backorder]' OR filters->>'variants[allow_backorder]' = v.allow_backorder::text)
        );
$$;

CREATE FUNCTION shop.catalog_product_document(t text, p public.product, base jsonb, selected text[])
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    product_key text := p.metadata->>'external_id';
    result jsonb := (to_jsonb(p) - 'metadata') || coalesce(base,'{}') || jsonb_build_object(
        'id', product_key, 'metadata', p.metadata - ARRAY['tenant','external_id']);
BEGIN
    IF 'images' = ANY(selected) THEN
        result := result || jsonb_build_object('images', coalesce((
            SELECT jsonb_agg(jsonb_build_object('id', i.id, 'url', i.url, 'rank', i.rank,
                'created_at',i.created_at,'updated_at',i.updated_at) ORDER BY i.rank, i.id)
            FROM public.image i WHERE i.product_id = p.id AND i.deleted_at IS NULL), '[]'::jsonb));
    END IF;
    IF 'variants' = ANY(selected) THEN
        result := result || jsonb_build_object('variants', coalesce((
            SELECT jsonb_agg((shop.catalog_variant_document(v, product_key) ||
                jsonb_build_object('origin_country',v.origin_country,'options',coalesce((
                    SELECT jsonb_agg(jsonb_build_object('id',val.id,'value',val.value,
                        'option_id',coalesce(o.metadata->>'external_id',o.id)) ORDER BY l.rank,o.id)
                    FROM public.product_product_option l
                    JOIN public.product_option o ON o.id = l.product_option_id AND o.deleted_at IS NULL
                    JOIN public.product_option_value val ON val.option_id = o.id AND val.deleted_at IS NULL
                    WHERE l.product_id = p.id AND l.deleted_at IS NULL
                      AND val.value = v.metadata->'options'->>coalesce(o.metadata->>'display_title',o.title)),'[]'::jsonb)))
                - CASE WHEN 'variants.prices' = ANY(selected) THEN ARRAY[]::text[] ELSE ARRAY['prices'] END
                ORDER BY v.variant_rank,v.created_at,v.metadata->'input_position',v.id)
            FROM public.product_variant v WHERE v.product_id = p.id AND v.deleted_at IS NULL), '[]'::jsonb));
    END IF;
    IF selected && ARRAY['categories','collection','tags','type'] THEN
        result := result || (
            SELECT jsonb_build_object('categories', links->'categories',
                'collection', links->'collections'->0, 'tags', links->'tags', 'type', links->'types'->0)
            FROM (SELECT shop.api_get_products_one_taxonomy(t, '', product_key, '', '', '{}')->'catalog_links' AS links) s
        );
    END IF;
    IF 'options' = ANY(selected) THEN
        result := result || jsonb_build_object('options',
            coalesce((SELECT jsonb_agg(d.document || jsonb_build_object('updated_at',o.updated_at,
                'values',coalesce((SELECT jsonb_agg(jsonb_build_object('id',v.id,'value',v.value,
                    'option_id',d.id,'rank',v.rank) ORDER BY v.rank,v.value,v.id)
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
    IF 'sales_channels' = ANY(selected) THEN
        result := result || jsonb_build_object('sales_channels', coalesce((
            SELECT jsonb_agg(shop.catalog_channel_doc(c) ORDER BY c.id)
            FROM public.product_sales_channel link
            JOIN public.sales_channel c ON c.id = link.sales_channel_id AND c.deleted_at IS NULL
                AND c.metadata->>'tenant' = t
            WHERE link.product_id = p.id AND link.deleted_at IS NULL), '[]'::jsonb));
    END IF;
    RETURN (SELECT coalesce(jsonb_object_agg(f.key,f.value),'{}'::jsonb) FROM jsonb_each(result) f WHERE f.key = ANY(selected));
END;
$$;

CREATE FUNCTION shop.catalog_product_fields(fields text) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    defaults CONSTANT text[] := ARRAY['id','title','subtitle','status','external_id','description',
        'handle','is_giftcard','discountable','thumbnail','collection_id','type_id','weight','length',
        'height','width','hs_code','origin_country','mid_code','material','created_at','updated_at',
        'deleted_at','metadata','unit_price','stock','type','collection','options','tags','images',
        'variants','sales_channels','variants.prices'];
    selected text[] := defaults;
    entry text;
    head text;
BEGIN
    IF fields IS NULL THEN RETURN selected; END IF;
    IF fields = '' OR octet_length(fields) > 2048 THEN PERFORM shop.reject(400); END IF;
    IF EXISTS (SELECT FROM unnest(string_to_array(fields, ',')) f
        WHERE f !~ '^[-+* ]' AND right(f, 2) <> '.*') THEN
        selected := ARRAY['id'];
    END IF;
    FOREACH entry IN ARRAY string_to_array(fields, ',') LOOP
        entry := ltrim(entry, ' ');
        head := split_part(ltrim(entry, '+-*'), '.', 1);
        IF entry COLLATE "C" !~ '^[-+]?\*?[a-z0-9_]+(\.[a-z0-9_]+){0,3}(\.\*)?$'
           OR NOT head = ANY(defaults || ARRAY['categories']) THEN PERFORM shop.reject(400); END IF;
        IF ltrim(entry,'+-*') = 'variants.prices' THEN
            selected := array_remove(selected,'variants.prices');
            IF NOT starts_with(entry,'-') THEN selected := array_append(selected,'variants.prices'); END IF;
            IF starts_with(entry,'-') THEN CONTINUE; END IF;
        END IF;
        IF starts_with(entry, '-') THEN
            IF head <> 'id' THEN selected := array_remove(selected, head); END IF;
        ELSIF NOT head = ANY(selected) THEN selected := array_append(selected, head);
        END IF;
    END LOOP;
    RETURN selected;
END;
$$;

CREATE FUNCTION shop.catalog_products_page(t text, body jsonb, storefront boolean, context jsonb DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    filters jsonb := shop.catalog_product_filters(CASE WHEN storefront THEN body - ARRAY['variants.options[option_id]','variants.options[value]','region_id'] ELSE body END);
    term text := nullif(filters->>'q','');
    sort_key text := coalesce(filters->>'order','id');
    selected text[] := shop.catalog_product_fields(filters->>'fields');
    page_limit integer;
    page_offset integer;
    result jsonb;
BEGIN
    IF (term IS NOT NULL AND (octet_length(term) > 64 OR term <> btrim(term) OR term ~ '[[:cntrl:]]'))
       OR (filters ? 'limit' AND filters->>'limit' !~ '^[0-9]{1,7}$')
       OR (filters ? 'offset' AND filters->>'offset' !~ '^[0-9]{1,7}$')
       OR sort_key COLLATE "C" !~ '^-?(id|title|created_at|updated_at|handle|status|variants[.]title)$'
       OR EXISTS (
            SELECT FROM unnest(ARRAY['is_giftcard','variants[manage_inventory]','variants[allow_backorder]']) k
            WHERE filters ? k AND filters->>k NOT IN ('true','false')
       ) THEN PERFORM shop.reject(400); END IF;
    page_limit := coalesce((filters->>'limit')::integer, CASE WHEN term IS NULL THEN 50 ELSE 20 END);
    page_offset := coalesce((filters->>'offset')::integer, 0);
    IF page_limit NOT BETWEEN 0 AND 200 OR page_offset NOT BETWEEN 0 AND 1000000 THEN
        PERFORM shop.reject(400);
    END IF;

    WITH matches AS (
        SELECT p AS product, p.metadata->>'external_id' AS id, p.title, p.handle, p.status, p.created_at, p.updated_at,
            CASE WHEN sort_key IN ('variants.title','-variants.title') THEN
                (SELECT min(v.title) FROM public.product_variant v WHERE v.product_id=p.id AND v.deleted_at IS NULL)
            END AS variant_title
        FROM public.product p
        WHERE p.metadata->>'tenant' = t AND p.metadata ? 'external_id' AND p.deleted_at IS NULL
          AND (NOT storefront OR (p.status='published' AND shop.channel_allows(p.id)
              AND shop.store_variant_choices(p.id,body,filters)))
          AND (term IS NULL OR strpos(lower(p.title),lower(term)) > 0
            OR strpos(lower(p.description),lower(term)) > 0 OR EXISTS (
                SELECT FROM public.product_variant v
                WHERE v.product_id = p.id AND v.deleted_at IS NULL
                  AND strpos(lower(coalesce(v.metadata->>'sku', v.sku)),lower(term)) > 0))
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
              WHERE l.product_id = p.id AND (filters->'category_id') ? c.id
                AND (NOT storefront OR (c.is_active AND NOT c.is_internal))))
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
            CASE WHEN sort_key='variants.title' THEN variant_title END,
            CASE WHEN sort_key='-variants.title' THEN variant_title END DESC,
            CASE sort_key WHEN '-id' THEN id WHEN '-title' THEN title WHEN '-handle' THEN handle WHEN '-status' THEN status END DESC,
            CASE sort_key WHEN 'title' THEN title WHEN 'handle' THEN handle WHEN 'status' THEN status END,
            CASE sort_key WHEN '-created_at' THEN created_at WHEN '-updated_at' THEN updated_at END DESC,
            CASE sort_key WHEN 'created_at' THEN created_at WHEN 'updated_at' THEN updated_at END,
            id) AS position FROM matches
    ), page AS (
        SELECT * FROM ordered ORDER BY position LIMIT page_limit OFFSET page_offset
    )
    SELECT jsonb_build_object('count', (SELECT count(*) FROM matches), 'limit', page_limit, 'offset', page_offset,
        'products', coalesce(jsonb_agg(CASE WHEN storefront THEN
            shop.store_product_document(t,page.product,jsonb_strip_nulls(jsonb_build_object(
                'unit_price',base.unit_price,'stock',base.stock)),selected,context,body)
            ELSE shop.catalog_product_document(t, page.product,
            jsonb_build_object('unit_price', base.unit_price, 'stock', base.stock), selected) END
            ORDER BY page.position), '[]'::jsonb)) INTO result
    FROM page LEFT JOIN LATERAL shop.product_rows(t, false, page.id) base ON true;
    IF storefront AND term IS NOT NULL THEN result:=result || jsonb_build_object('q',term); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.api_get_products(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
    SELECT shop.catalog_products_page(t,body,false)
$$;


-- Admin reads include unpublished products and products without a default stock slot.
CREATE FUNCTION shop.catalog_product_detail(t text, rid text, filters jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    result jsonb;
BEGIN
    IF filters - 'fields' <> '{}'::jsonb OR
        (filters ? 'fields' AND jsonb_typeof(filters->'fields') <> 'string') THEN PERFORM shop.reject(400); END IF;
    SELECT jsonb_build_object('product', shop.catalog_product_document(t, p,
        jsonb_strip_nulls(jsonb_build_object('unit_price', base.unit_price, 'stock', base.stock)),
        shop.catalog_product_fields(filters->>'fields'))) INTO result
    FROM public.product p LEFT JOIN LATERAL shop.product_rows(t,false,rid) base ON true
    WHERE p.id = shop.pid(t,rid) AND p.metadata->>'tenant' = t
      AND p.metadata->>'external_id' = rid AND p.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END $$;

CREATE FUNCTION shop.api_get_products_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.catalog_product_detail(t,rid,body);
$$;

-- Values of the same option are alternatives. All distinct options must
-- match a single live variant, even if their IDs came from different products.
CREATE FUNCTION shop.store_variant_choices(product_key text, body jsonb, filters jsonb)
RETURNS boolean LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
    WITH wanted AS (
        SELECT DISTINCT value FROM jsonb_array_elements_text(filters->'option_value_id')
    ), choices AS (
        SELECT o.id,coalesce(o.metadata->>'display_title',o.title) AS title,
            coalesce(o.metadata->>'external_id',o.id) AS handle,v.id AS choice,v.value
        FROM public.product_product_option l
        JOIN public.product_option o ON o.id=l.product_option_id AND o.deleted_at IS NULL
        JOIN public.product_product_option_value c ON c.product_product_option_id=l.id AND c.deleted_at IS NULL
        JOIN public.product_option_value v ON v.id=c.product_option_value_id AND v.option_id=o.id AND v.deleted_at IS NULL
        WHERE l.product_id=product_key AND l.deleted_at IS NULL
    )
    SELECT NOT (body ?| ARRAY['option_value_id','variants.options[option_id]','variants.options[value]']) OR (
        NOT EXISTS (SELECT FROM wanted w WHERE NOT EXISTS (SELECT FROM choices c WHERE c.choice=w.value))
        AND EXISTS (SELECT FROM public.product_variant v WHERE v.product_id=product_key AND v.deleted_at IS NULL
            AND (NOT body ? 'variants.options[option_id]' OR EXISTS (
                SELECT FROM choices c WHERE c.handle=body->>'variants.options[option_id]'
                AND c.value=body->>'variants.options[value]' AND v.metadata->'options'->>c.title=c.value))
            AND NOT EXISTS (SELECT FROM choices c JOIN wanted w ON w.value=c.choice
                GROUP BY c.id HAVING NOT coalesce(bool_or(v.metadata->'options'->>c.title=c.value),false)))
    )
$$;

-- Inventory is opt-in. Project only public handles and levels at the authorized sites.
CREATE FUNCTION shop.store_inventory(t text, product_key text, variant jsonb, sites text[], quantity boolean, items boolean, levels boolean)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE variant_key text; result jsonb := '{}'; links jsonb;
BEGIN
    SELECT v.id INTO variant_key FROM public.product_variant v
    WHERE v.product_id=product_key AND v.deleted_at IS NULL
      AND coalesce(v.metadata->>'external_id',v.id)=variant->>'id';
    IF quantity AND variant->>'manage_inventory'='true' THEN
        result:=jsonb_build_object('inventory_quantity',shop.available_units(t,variant_key,sites));
    END IF;
    IF items THEN
        SELECT jsonb_agg(jsonb_build_object('inventory_item_id',i.external_id,'required_quantity',link.required)
            || CASE WHEN levels THEN jsonb_build_object('inventory',jsonb_build_object(
                'id',i.external_id,'location_levels',coalesce((
                    SELECT jsonb_agg(jsonb_build_object('location_id',coalesce(site.metadata->>'external_id','main'),
                        'stocked_quantity',l.stocked_quantity,'reserved_quantity',l.reserved_quantity,
                        'available_quantity',greatest(l.stocked_quantity-l.reserved_quantity,0)) ORDER BY site.id)
                    FROM public.inventory_level l JOIN public.stock_location site ON site.id=l.location_id
                    WHERE l.inventory_item_id=link.item_id AND l.deleted_at IS NULL AND l.location_id=ANY(sites)
                ),'[]'::jsonb))) ELSE '{}'::jsonb END ORDER BY i.external_id) INTO links
        FROM shop.variant_components(t,variant_key) link
        JOIN shop.catalog_inventory_items(t,NULL) i ON i.physical_id=link.item_id;
        result:=result || jsonb_build_object('inventory_items',coalesce(links,'[]'::jsonb));
    END IF;
    RETURN result;
END $$;

CREATE FUNCTION shop.store_product_document(t text, p public.product, base jsonb, selected text[], context jsonb, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE
    doc jsonb;
    fields text := coalesce(body->>'fields','');
    quantity boolean := fields ~ '(^|,)[+* ]*variants[.]inventory_quantity(,|$)';
    items boolean := fields ~ '(^|,)[+* ]*variants[.]inventory_items([.,]|$)';
    levels boolean := fields ~ '(^|,)[+* ]*variants[.]inventory_items[.]inventory[.]location_levels([.,]|$)';
    sites text[];
BEGIN
    -- Never pass Admin relation objects, price rules or inventory records through to the Store.
    SELECT array_agg(k) INTO selected FROM unnest(selected) k WHERE k NOT IN
        ('sales_channels','variants.prices','categories','collection','tags','type','metadata');
    doc:=shop.catalog_product_document(t,p,base,selected);
    IF fields !~ '(^|,)[+* ]?external_id(,|$)' THEN doc:=doc-'external_id'; END IF;
    IF doc ? 'variants' THEN
        IF quantity OR items THEN sites:=shop.variant_sites(t,p.id,context->>'channel'); END IF;
        doc:=doc || jsonb_build_object('variants',coalesce((
            SELECT jsonb_agg((v-ARRAY['prices','inventory_items','unit_price']) ||
                CASE WHEN sites IS NULL THEN '{}'::jsonb ELSE
                    shop.store_inventory(t,p.id,v,sites,quantity,items,levels) END ||
                CASE WHEN context->>'region' IS NULL THEN '{}'::jsonb ELSE jsonb_build_object(
                    'calculated_price',shop.store_variant_price(t,p.id,v->>'id',context)) END ORDER BY n)
            FROM jsonb_array_elements(doc->'variants') WITH ORDINALITY item(v,n)),'[]'::jsonb));
    END IF;
    IF doc ? 'options' THEN
        doc:=doc || jsonb_build_object('options',coalesce((
            SELECT jsonb_agg(v-'metadata' ORDER BY n)
            FROM jsonb_array_elements(doc->'options') WITH ORDINALITY item(v,n)),'[]'::jsonb));
    END IF;
    IF fields ~ '(^|,)[+* ]?categories([.,]|$)' THEN
        doc:=doc || jsonb_build_object('categories',coalesce((
            SELECT jsonb_agg(jsonb_build_object('id',c.id,'name',c.name,'handle',c.handle,
                'parent_category_id',parent.id,'parent_category',CASE WHEN parent.id IS NOT NULL THEN
                    jsonb_build_object('id',parent.id,'name',parent.name,'handle',parent.handle) END)
                ORDER BY c.rank,c.id)
            FROM public.product_category_product l
            JOIN public.product_category c ON c.id=l.product_category_id AND c.deleted_at IS NULL
                AND c.metadata->>'tenant'=t AND c.is_active AND NOT c.is_internal
            LEFT JOIN public.product_category parent ON parent.id=c.parent_category_id AND parent.deleted_at IS NULL
                AND parent.metadata->>'tenant'=t AND parent.is_active AND NOT parent.is_internal
            WHERE l.product_id=p.id),'[]'::jsonb));
    END IF;
    RETURN doc;
END $$;

CREATE FUNCTION shop.store_catalog(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog AS $$
DECLARE
    result jsonb;
    area public.region;
    held public.cart;
    country text := lower(body->>'country_code');
    province text;
    context jsonb;
    channels jsonb := nullif(current_setting('shop.channels',true),'')::jsonb;
BEGIN
    IF country IS NOT NULL AND country COLLATE "C" !~ '^[a-z]{2}$' THEN PERFORM shop.reject(400); END IF;
    IF body ? 'cart_id' THEN
        held:=shop.owned_read(t,who,body->>'cart_id');
        IF held.region_id IS NULL THEN PERFORM shop.reject(400); END IF;
        IF NOT body ? 'region_id' THEN body:=body || jsonb_build_object('region_id',held.region_id); END IF;
        SELECT coalesce(country,a.country_code),
            CASE WHEN country IS NULL OR country=a.country_code THEN shop.tax_province(a.province) END
        INTO country,province FROM (VALUES (1)) seed(n)
        LEFT JOIN public.cart_address a ON a.id=held.shipping_address_id AND a.deleted_at IS NULL;
    END IF;
    body:=body-ARRAY['country_code','cart_id'];
    IF body ? '$and[0][category_id]' THEN
        IF body ? 'category_id' THEN PERFORM shop.reject(400); END IF;
        body:=(body-'$and[0][category_id]') || jsonb_build_object('category_id',body->'$and[0][category_id]');
    END IF;
    IF body ? 'sales_channel_id' THEN
        SELECT jsonb_agg(DISTINCT shop.pid(t,channel)) INTO channels
        FROM jsonb_array_elements_text(shop.catalog_product_filters(
            jsonb_build_object('sales_channel_id',body->'sales_channel_id'))->'sales_channel_id') channel;
        IF NOT coalesce(nullif(current_setting('shop.channels',true),'')::jsonb @> channels,false)
            THEN RAISE SQLSTATE 'BC422'; END IF;
    END IF;
    IF body ? 'variants.options[option_id]' <> body ? 'variants.options[value]'
        OR (body ? 'limit' AND body->>'limit' !~ '^([1-9]|[1-4][0-9]|50)$')
        OR (body ? 'offset' AND body->>'offset' !~ '^([0-9]{1,4}|10000)$')
        OR body ?| ARRAY['status','price_list_id','variants[manage_inventory]','variants[allow_backorder]']
        THEN PERFORM shop.reject(400); END IF;
    IF rid IS NOT NULL THEN
        IF body - ARRAY['fields','region_id'] <> '{}' THEN PERFORM shop.reject(400); END IF;
        body:=body || jsonb_build_object('id',rid);
    END IF;
    IF body ? 'region_id' THEN
        SELECT * INTO area FROM shop.store_region(t,body->>'region_id');
        IF area.id IS NULL OR area.id <> held.region_id THEN PERFORM shop.reject(400); END IF;
        SELECT jsonb_build_object('region',area.id,'currency',area.currency_code,
            'region_key',coalesce(area.metadata->>'external_id',area.id),
            'country',CASE WHEN area.automatic_taxes THEN country END,'province',province,
            'groups',coalesce(jsonb_agg(DISTINCT member.id),'[]'::jsonb)) INTO context
        FROM public.customer c CROSS JOIN LATERAL shop.pricing_groups(t,c.id) g
        CROSS JOIN LATERAL (VALUES (g.id),(g.external_id),(shop.pricing_rules_external(t,g.id))) member(id)
        WHERE c.metadata->>'tenant'=t AND c.metadata->>'subject'=who AND c.has_account
            AND c.deleted_at IS NULL AND member.id IS NOT NULL;
    ELSIF body->>'fields' ~ '(^|,)[+* ]*variants[.]calculated_price([.,]|$)' THEN RAISE SQLSTATE 'BC439';
    END IF;
    IF body->>'fields' ~ '(^|,)[+* ]*variants[.]inventory_(quantity|items)([.,]|$)' THEN
        IF coalesce(jsonb_array_length(channels),0) <> 1 THEN RAISE SQLSTATE 'BC440'; END IF;
        context:=coalesce(context,'{}') || jsonb_build_object('channel',channels->>0);
    END IF;
    result:=shop.catalog_products_page(t,body,true,context);
    IF rid IS NULL THEN RETURN result; END IF;
    IF result->>'count'='0' THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('product',result#>'{products,0}');
END $$;
