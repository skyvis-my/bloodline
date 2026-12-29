GRANT SELECT (order_id, change_type, status, deleted_at, metadata) ON public.order_change TO shop;
GRANT UPDATE (title, metadata, updated_at, deleted_at) ON public.product TO shop;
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
    result jsonb := '{"created":[],"updated":[],"deleted":[]}';
    snapshot jsonb;
    qty numeric;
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
                IF entry - ARRAY['id','title','unit_price','stock','metadata','images'] <> '{}'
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
                result := jsonb_set(result, '{deleted}', result->'deleted' || entry);
                CONTINUE;
            END IF;
            IF lane = 'create' THEN
                PERFORM shop.publish(t, who, '', jsonb_build_object('id',key,'title',entry->>'title',
                    'unit_price',0,'stock',0));
            END IF;
            UPDATE public.product p SET title = coalesce(entry->>'title',p.title),
                metadata = p.metadata || coalesce(entry->'metadata','{}'), updated_at = now()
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
            SELECT to_jsonb(p) - 'internal_id' INTO snapshot FROM shop.product_rows(t,false,key) p;
            IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
            result := jsonb_set(result, ARRAY[lane || 'd'], result->(lane || 'd') || snapshot);
        END LOOP;
    END LOOP;
    IF cardinality(seen) = 0 THEN PERFORM shop.reject(400); END IF;
    RETURN result;
EXCEPTION WHEN unique_violation OR foreign_key_violation OR lock_not_available OR deadlock_detected THEN
    PERFORM shop.reject(409);
END $$;

CREATE FUNCTION shop.catalog_edit(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF body ? 'id' OR jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.api_catalog_batch(t,who,'','','',jsonb_build_object('update',
        jsonb_build_array(body || jsonb_build_object('id',rid))));
    RETURN shop.product_get(t,who,rid,'{"storefront":false}');
END $$;
