GRANT SELECT (order_id, change_type, status, deleted_at, metadata) ON public.order_change TO shop;
GRANT UPDATE (title, status, weight, length, width, height, metadata, updated_at, deleted_at) ON public.product TO shop;
GRANT INSERT, DELETE, UPDATE (url, rank, updated_at, deleted_at) ON public.image TO shop;

-- An image can be replaced only by its owning product. Removing an image also
-- removes its Medusa variant associations through the upstream foreign key.
CREATE FUNCTION shop.catalog_images(t text, product_key text, images jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    img jsonb;
    image_key text;
    kept text[] := '{}';
BEGIN
    IF jsonb_typeof(images) IS DISTINCT FROM 'array' THEN PERFORM shop.reject(400); END IF;
    FOR img IN SELECT value FROM jsonb_array_elements(images) LOOP
        IF jsonb_typeof(img) <> 'object' THEN PERFORM shop.reject(400); END IF;
        IF img - ARRAY['id','url'] <> '{}' OR jsonb_typeof(img->'url') IS DISTINCT FROM 'string'
           OR btrim(img->>'url') = '' OR (img ? 'id' AND jsonb_typeof(img->'id') <> 'string') THEN
            PERFORM shop.reject(400);
        END IF;
        image_key := coalesce(img->>'id', shop.uid('img_'));
        IF image_key COLLATE "C" !~ '^[a-zA-Z0-9_-]{1,80}$' THEN PERFORM shop.reject(400); END IF;
        image_key := shop.pid(t, image_key);
        IF image_key = ANY(kept) THEN PERFORM shop.reject(400); END IF;
        INSERT INTO public.image AS i (id, product_id, url, rank)
        VALUES (image_key, product_key, img->>'url', cardinality(kept))
        ON CONFLICT (id) DO UPDATE SET url = excluded.url, rank = excluded.rank,
            updated_at = now(), deleted_at = NULL
        WHERE i.product_id = excluded.product_id;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
        kept := array_append(kept, image_key);
    END LOOP;
    DELETE FROM public.image WHERE product_id = product_key AND NOT id = ANY(kept);
END $$;

CREATE FUNCTION shop.api_catalog_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    product_key text := shop.pid(t, rid);
BEGIN
    PERFORM FROM public.product p WHERE p.id = product_key AND p.metadata->>'tenant' = t
        AND p.metadata->>'external_id' = rid AND p.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    PERFORM FROM public.inventory_item i WHERE i.id = 'iitem_' || product_key FOR UPDATE;
    PERFORM FROM public.inventory_level l WHERE l.inventory_item_id = 'iitem_' || product_key
        AND l.deleted_at IS NULL ORDER BY l.id FOR UPDATE;
    IF EXISTS (SELECT FROM public.cart_line_item l JOIN public.cart c ON c.id = l.cart_id
        WHERE l.product_id = product_key AND l.deleted_at IS NULL AND c.deleted_at IS NULL
          AND c.completed_at IS NULL AND c.metadata->>'tenant' = t)
       OR EXISTS (SELECT FROM public.inventory_level l WHERE l.inventory_item_id = 'iitem_' || product_key
          AND l.deleted_at IS NULL AND l.reserved_quantity > 0)
       OR EXISTS (SELECT FROM public.product_variant_inventory_item link
          JOIN public.product_variant v ON v.id = link.variant_id AND v.deleted_at IS NULL
          WHERE link.inventory_item_id = 'iitem_' || product_key AND link.deleted_at IS NULL
            AND v.product_id <> product_key)
       OR EXISTS (SELECT FROM public."order" o WHERE o.metadata->>'tenant' = t AND o.is_draft_order
          AND o.deleted_at IS NULL AND (
              EXISTS (SELECT FROM public.order_item i JOIN public.order_line_item l ON l.id = i.item_id
                WHERE i.order_id = o.id AND i.version = o.version AND i.deleted_at IS NULL
                  AND l.deleted_at IS NULL AND l.product_id = product_key)
              OR EXISTS (SELECT FROM public.order_change c WHERE c.order_id = o.id
                AND c.change_type = 'draft_order_edit' AND c.status IN ('pending','requested')
                AND c.deleted_at IS NULL AND c.metadata->'items' @>
                    jsonb_build_array(jsonb_build_object('_product', product_key))))) THEN
        PERFORM shop.reject(409);
    END IF;
    WITH removed AS (
        UPDATE public.product_product_option SET deleted_at=now(),updated_at=now()
        WHERE product_id=product_key AND deleted_at IS NULL RETURNING id
    )
    UPDATE public.product_product_option_value v SET deleted_at=now(),updated_at=now()
    FROM removed WHERE v.product_product_option_id=removed.id AND v.deleted_at IS NULL;
    UPDATE public.product_variant SET deleted_at = now(), updated_at = now()
    WHERE product_id = product_key AND deleted_at IS NULL;
    UPDATE public.product SET deleted_at = now(), updated_at = now() WHERE id = product_key;
    RETURN jsonb_build_object('id',rid,'object','product','deleted',true);
END $$;

CREATE FUNCTION shop.api_catalog_batch(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    lane text;
    entry jsonb;
    key text;
    product_key text;
    seen text[] := '{}';
    -- Medusa reports a batch deletion as a single tombstone object, not a list of ids.
    result jsonb := '{"created":[],"updated":[],"deleted":{"ids":[],"object":"product","deleted":true}}';
    snapshot jsonb;
    qty numeric;
    blank text[] := '{}'::text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF body - ARRAY['create','update','delete'] <> '{}' THEN PERFORM shop.reject(400); END IF;
    FOREACH lane IN ARRAY ARRAY['create','update','delete'] LOOP
        IF NOT body ? lane THEN CONTINUE; END IF;
        IF jsonb_typeof(body->lane) <> 'array' THEN PERFORM shop.reject(400); END IF;
        FOR entry IN SELECT value FROM jsonb_array_elements(body->lane) LOOP
            IF lane = 'delete' THEN
                IF jsonb_typeof(entry) <> 'string' THEN PERFORM shop.reject(400); END IF;
                key := entry#>>'{}';
            ELSE
                IF jsonb_typeof(entry) <> 'object' THEN PERFORM shop.reject(400); END IF;
                IF lane = 'create' AND entry ?| ARRAY['options','variants','shipping_profile_id','status','handle'] THEN
                    snapshot := shop.catalog_product_create(t,who,'',entry)->'product';
                    result := jsonb_set(result, ARRAY['created'], result->'created' || snapshot);
                    seen := array_append(seen,snapshot->>'id');
                    CONTINUE;
                END IF;
                IF entry - ARRAY['id','title','unit_price','stock','metadata','images','weight','length','width','height','variants'] <> '{}'
                   OR (entry ? 'id' AND jsonb_typeof(entry->'id') <> 'string')
                   OR (entry ? 'title' AND (jsonb_typeof(entry->'title') <> 'string'
                        OR btrim(entry->>'title') = '' OR octet_length(entry->>'title') > 512))
                   OR (entry ? 'unit_price' AND (entry->'unit_price')::text !~ '^[0-9]{1,9}$')
                   OR (entry ? 'stock' AND (entry->'stock')::text !~ '^[0-9]{1,9}$')
                   OR (entry ? 'metadata' AND (jsonb_typeof(entry->'metadata') <> 'object'
                        OR entry->'metadata' ?| ARRAY['tenant','external_id'])) THEN
                    PERFORM shop.reject(400);
                END IF;
                key := entry->>'id';
                IF lane = 'create' THEN
                    IF NOT entry ? 'title' THEN PERFORM shop.reject(400); END IF;
                    key := coalesce(key, shop.uid('prod_'));
                ELSIF entry - 'id' = '{}' THEN PERFORM shop.reject(400);
                END IF;
            END IF;
            IF key IS NULL OR key COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' OR key = ANY(seen) THEN
                PERFORM shop.reject(400);
            END IF;
            seen := array_append(seen, key);
            product_key := shop.pid(t, key);
            IF lane = 'delete' THEN
                PERFORM shop.api_catalog_delete(t, who, key, '', '', '{}');
                result := jsonb_set(result, ARRAY['deleted','ids'],
                    result->'deleted'->'ids' || entry);
                CONTINUE;
            END IF;
            IF lane = 'create' THEN
                PERFORM shop.publish(t, who, '', jsonb_build_object('id',key,'title',entry->>'title',
                    'unit_price',0,'stock',0));
            END IF;
            -- Medusa clears a metadata key by sending an empty string and stores an
            -- explicit null, so a plain merge would keep every retired key forever.
            blank := '{}'::text[];
            IF entry ? 'metadata' THEN
                SELECT coalesce(array_agg(k), '{}'::text[]) INTO blank
                FROM jsonb_object_keys(entry->'metadata') AS keys(k)
                WHERE entry->'metadata' -> k = '""'::jsonb;
            END IF;
            UPDATE public.product p SET title = coalesce(entry->>'title',p.title),
                weight = CASE WHEN entry ? 'weight' THEN shop.catalog_dimension(entry->'weight') ELSE p.weight END,
                length = CASE WHEN entry ? 'length' THEN shop.catalog_dimension(entry->'length') ELSE p.length END,
                width = CASE WHEN entry ? 'width' THEN shop.catalog_dimension(entry->'width') ELSE p.width END,
                height = CASE WHEN entry ? 'height' THEN shop.catalog_dimension(entry->'height') ELSE p.height END,
                metadata = (p.metadata - blank) || (coalesce(entry->'metadata','{}') - blank),
                updated_at = now()
            WHERE p.id = product_key AND p.metadata->>'tenant' = t
              AND p.metadata->>'external_id' = key AND p.deleted_at IS NULL;
            IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
            IF entry ? 'unit_price' THEN
                PERFORM shop.reprice(t, who, key, jsonb_build_object('unit_price',entry->'unit_price'));
            END IF;
            IF entry ? 'stock' THEN
                qty := (entry->>'stock')::numeric;
                UPDATE public.inventory_level l SET stocked_quantity = qty,
                    raw_stocked_quantity = shop.raw(qty), updated_at = now()
                WHERE l.id = 'ilevel_' || product_key AND l.deleted_at IS NULL AND l.reserved_quantity <= qty;
                IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
            END IF;
            IF entry ? 'images' THEN PERFORM shop.catalog_images(t, product_key, entry->'images'); END IF;
            IF entry ? 'variants' THEN
                PERFORM shop.catalog_patch_variants(t,key,entry->'variants');
            END IF;
            SELECT shop.catalog_product_detail(t,key,'{}')->'product' INTO snapshot;
            result := jsonb_set(result, ARRAY[lane || 'd'], result->(lane || 'd') || snapshot);
        END LOOP;
    END LOOP;
    IF cardinality(seen) = 0 THEN PERFORM shop.reject(400); END IF;
    RETURN result;
EXCEPTION WHEN unique_violation OR foreign_key_violation OR lock_not_available OR deadlock_detected THEN
    PERFORM shop.reject(409);
END $$;

CREATE FUNCTION shop.catalog_patch_variants(t text, rid text, items jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
    item jsonb;
BEGIN
    IF jsonb_typeof(items) <> 'array' THEN PERFORM shop.reject(400); END IF;
    parent := shop.catalog_variant_parent(t,rid,true);
    FOR item IN SELECT jsonb_array_elements(items) LOOP
        IF jsonb_typeof(item->'id') IS DISTINCT FROM 'string' THEN PERFORM shop.reject(400); END IF;
        PERFORM shop.catalog_variant_validate(item-'id',false,false);
        PERFORM shop.catalog_variant_write(t,parent,item->>'id',item-'id',false,false);
    END LOOP;
END $$;

CREATE FUNCTION shop.catalog_edit(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
    links jsonb;
    edits jsonb := body - ARRAY['collection_id','type_id','tags','status','option_ids'];
    option_ids text[];
    changed integer;
BEGIN
    IF body ? 'id' OR body = '{}' OR jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    parent := shop.catalog_variant_parent(t,rid,true);
    IF body ? 'option_ids' THEN
        option_ids := shop.catalog_groups_ids(body->'option_ids',128,false);
        UPDATE public.product_product_option l SET rank=ordered.position-1, updated_at=now()
        FROM unnest(option_ids) WITH ORDINALITY ordered(id,position)
        JOIN shop.catalog_option_defs(t) d ON d.id=ordered.id
        WHERE l.product_id=parent.id AND l.product_option_id=d.internal_id AND l.deleted_at IS NULL;
        GET DIAGNOSTICS changed = ROW_COUNT;
        IF changed <> cardinality(option_ids) OR changed <> (SELECT count(*) FROM public.product_product_option l
            WHERE l.product_id=parent.id AND l.deleted_at IS NULL) THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF edits <> '{}' THEN
        PERFORM shop.api_catalog_batch(t,who,'','','',jsonb_build_object('update',
            jsonb_build_array(edits || jsonb_build_object('id',rid))));
    END IF;
    IF body ? 'status' THEN
        IF coalesce(body->>'status','') NOT IN ('draft','proposed','published','rejected') THEN PERFORM shop.reject(400); END IF;
        UPDATE public.product SET status = body->>'status', updated_at = now() WHERE id = parent.id;
    END IF;
    IF body ?| ARRAY['tags','collection_id','type_id'] THEN
        links := shop.api_get_products_one_taxonomy(t,who,rid,'','','{}')->'catalog_links';
        IF body ? 'tags' THEN
            IF jsonb_typeof(body->'tags') <> 'array' THEN PERFORM shop.reject(400); END IF;
            links := links || jsonb_build_object('tags',body->'tags');
        END IF;
        PERFORM shop.api_post_products_one_taxonomy(t,who,rid,'','',jsonb_build_object(
            'categories',jsonb_path_query_array(links,'$.categories[*].id'),
            'tags',coalesce((SELECT jsonb_agg(tag->'id') FROM jsonb_array_elements(links->'tags') tag),'[]'),
            'collections',CASE WHEN NOT body ? 'collection_id' THEN jsonb_path_query_array(links,'$.collections[*].id')
                WHEN body->>'collection_id' IS NULL THEN '[]' ELSE jsonb_build_array(body->'collection_id') END,
            'types',CASE WHEN NOT body ? 'type_id' THEN jsonb_path_query_array(links,'$.types[*].id')
                WHEN body->>'type_id' IS NULL THEN '[]' ELSE jsonb_build_array(body->'type_id') END));
    END IF;
    RETURN shop.catalog_product_detail(t,rid,'{}');
END $$;
