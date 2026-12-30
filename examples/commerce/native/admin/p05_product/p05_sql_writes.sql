-- P05 Product Lane — Write Path Extensions
-- Implements missing Medusa 2.25.6 write behaviors for product CRUD, variants,
-- options, inventory links, and batch operations.
-- All functions prefixed with p05_ to avoid collision with other lanes.

-- ============================================================================
-- Product Metadata Field Deletion Semantics
-- Medusa: metadata[""] = "" deletes the key; metadata[key] = null sets null
-- ============================================================================

CREATE FUNCTION shop.p05_metadata_merge(base jsonb, patch jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    result jsonb := coalesce(base, '{}'::jsonb);
    entry record;
BEGIN
    IF patch IS NULL OR patch = 'null'::jsonb THEN RETURN result; END IF;
    IF jsonb_typeof(patch) <> 'object' THEN PERFORM shop.reject(400); END IF;
    FOR entry IN SELECT * FROM jsonb_each(patch) LOOP
        IF jsonb_typeof(entry.value) = 'string' AND entry.value = '""'::jsonb THEN
            -- Empty string deletes the key
            result := result - entry.key;
        ELSIF jsonb_typeof(entry.value) = 'null' THEN
            -- Null preserves the key with null value
            result := jsonb_set(result, ARRAY[entry.key], 'null'::jsonb, true);
        ELSE
            result := jsonb_set(result, ARRAY[entry.key], entry.value, true);
        END IF;
    END LOOP;
    RETURN result;
END;
$$;

-- ============================================================================
-- Product Sales Channel Management (Replace/Add/Remove Semantics)
-- Medusa: sales_channels in update replaces the entire set unless explicitly
--         using add/remove patterns. Empty array removes all channels.
-- ============================================================================

CREATE FUNCTION shop.p05_product_channels_replace(t text, who text, product_key text, channels jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    channel_entry jsonb;
    channel_ids text[] := '{}';
    new_channel_id text;
BEGIN
    IF jsonb_typeof(channels) IS DISTINCT FROM 'array'
       OR jsonb_array_length(channels) > 32 THEN PERFORM shop.reject(400); END IF;

    -- Validate and collect channel IDs
    FOR channel_entry IN SELECT value FROM jsonb_array_elements(channels) ORDER BY value->>'id' COLLATE "C" LOOP
        IF jsonb_typeof(channel_entry) <> 'object'
           OR channel_entry - 'id' <> '{}'::jsonb
           OR jsonb_typeof(channel_entry->'id') IS DISTINCT FROM 'string'
           OR octet_length(channel_entry->>'id') NOT BETWEEN 1 AND 96 THEN
            PERFORM shop.reject(400);
        END IF;
        new_channel_id := shop.pid(t, channel_entry->>'id');
        IF new_channel_id = ANY(channel_ids) THEN PERFORM shop.reject(400); END IF;
        channel_ids := array_append(channel_ids, new_channel_id);
    END LOOP;

    -- Remove channels not in the new set
    UPDATE public.product_sales_channel link
    SET deleted_at = now(), updated_at = now()
    WHERE link.product_id = shop.pid(t, product_key)
      AND link.deleted_at IS NULL
      AND NOT EXISTS (SELECT FROM unnest(channel_ids) cid WHERE cid = link.sales_channel_id);

    -- Add new channels or restore previously removed ones
    INSERT INTO public.product_sales_channel (id, product_id, sales_channel_id)
    SELECT shop.uid('psc_'), shop.pid(t, product_key), cid
    FROM unnest(channel_ids) AS cid
    ON CONFLICT (product_id, sales_channel_id) DO UPDATE
        SET deleted_at = NULL, updated_at = now()
        WHERE product_sales_channel.deleted_at IS NOT NULL;
END;
$$;

-- ============================================================================
-- Product Update with Full Medusa Shape
-- Handles: title, description, status, tags, type_id, collection_id, categories,
--          variants (create/update), option_ids, shipping_profile_id,
--          sales_channels, weight, length, width, height, metadata, images,
--          discountable, is_giftcard, external_id
-- ============================================================================

CREATE FUNCTION shop.p05_product_update(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
    product_key text;
    variant_entry jsonb;
    option_rank integer;
    declared_options jsonb := '{}'::jsonb;
    metadata_patch jsonb;
    image_entry jsonb;
    image_key text;
    kept_images text[] := '{}';
    tag_entry jsonb;
    tag_ids text[] := '{}';
BEGIN
    IF body = '{}'::jsonb OR body ? 'id' THEN PERFORM shop.reject(400); END IF;

    -- Validate top-level fields
    IF body - ARRAY['title','description','status','tags','type_id','collection_id','categories',
                    'variants','option_ids','shipping_profile_id','sales_channels','weight','length',
                    'width','height','metadata','images','discountable','is_giftcard','external_id',
                    'handle'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Lock product for update
    product_key := shop.pid(t, rid);
    SELECT * INTO parent FROM public.product p
    WHERE p.id = product_key AND p.metadata->>'tenant' = t
      AND p.metadata->>'external_id' = rid AND p.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- Handle metadata with field deletion semantics
    IF body ? 'metadata' THEN
        IF jsonb_typeof(body->'metadata') <> 'object'
           OR body->'metadata' ?| ARRAY['tenant','external_id'] THEN
            PERFORM shop.reject(400);
        END IF;
        metadata_patch := shop.p05_metadata_merge(parent.metadata - ARRAY['tenant','external_id'], body->'metadata');
    END IF;

    -- Validate fields before update
    IF body ? 'status' AND body->>'status' NOT IN ('draft','proposed','published','rejected') THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'handle' AND body->>'handle' COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,127}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'discountable' AND jsonb_typeof(body->'discountable') <> 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'is_giftcard' AND jsonb_typeof(body->'is_giftcard') <> 'boolean' THEN
        PERFORM shop.reject(400);
    END IF;

    -- Update scalar fields
    UPDATE public.product
    SET title = coalesce(body->>'title', title),
        description = CASE WHEN body ? 'description' THEN body->>'description' ELSE description END,
        status = CASE WHEN body ? 'status' THEN body->>'status' ELSE status END,
        handle = CASE WHEN body ? 'handle' THEN shop.pid(t, body->>'handle') ELSE handle END,
        external_id = CASE WHEN body ? 'external_id' THEN body->>'external_id' ELSE external_id END,
        weight = CASE WHEN body ? 'weight' THEN shop.catalog_dimension(body->'weight') ELSE weight END,
        length = CASE WHEN body ? 'length' THEN shop.catalog_dimension(body->'length') ELSE length END,
        width = CASE WHEN body ? 'width' THEN shop.catalog_dimension(body->'width') ELSE width END,
        height = CASE WHEN body ? 'height' THEN shop.catalog_dimension(body->'height') ELSE height END,
        discountable = CASE WHEN body ? 'discountable' THEN (body->>'discountable')::boolean ELSE discountable END,
        is_giftcard = CASE WHEN body ? 'is_giftcard' THEN (body->>'is_giftcard')::boolean ELSE is_giftcard END,
        metadata = coalesce(metadata_patch, metadata) || jsonb_build_object('tenant', t, 'external_id', rid),
        thumbnail = CASE WHEN body ? 'images' AND jsonb_array_length(body->'images') > 0
                         THEN body#>>'{images,0,url}' ELSE thumbnail END,
        updated_at = now()
    WHERE id = product_key;

    -- Handle images (replace-all semantics)
    IF body ? 'images' THEN
        IF jsonb_typeof(body->'images') IS DISTINCT FROM 'array'
           OR jsonb_array_length(body->'images') > 64 THEN PERFORM shop.reject(400); END IF;

        -- Empty array removes all images
        IF jsonb_array_length(body->'images') = 0 THEN
            DELETE FROM public.image WHERE product_id = product_key AND deleted_at IS NULL;
        ELSE
            FOR image_entry IN SELECT value FROM jsonb_array_elements(body->'images') LOOP
                IF jsonb_typeof(image_entry) <> 'object'
                   OR image_entry - ARRAY['id','url'] <> '{}'::jsonb
                   OR jsonb_typeof(image_entry->'url') IS DISTINCT FROM 'string'
                   OR btrim(image_entry->>'url') = '' THEN
                    PERFORM shop.reject(400);
                END IF;
                image_key := coalesce(image_entry->>'id', shop.uid('img_'));
                IF image_key COLLATE "C" !~ '^[a-zA-Z0-9_-]{1,80}$' THEN PERFORM shop.reject(400); END IF;
                image_key := shop.pid(t, image_key);
                IF image_key = ANY(kept_images) THEN PERFORM shop.reject(400); END IF;

                INSERT INTO public.image AS i (id, product_id, url, rank)
                VALUES (image_key, product_key, image_entry->>'url', cardinality(kept_images))
                ON CONFLICT (id) DO UPDATE SET url = excluded.url, rank = excluded.rank,
                    updated_at = now(), deleted_at = NULL
                WHERE i.product_id = excluded.product_id;
                IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
                kept_images := array_append(kept_images, image_key);
            END LOOP;

            -- Remove images not in the new set
            DELETE FROM public.image
            WHERE product_id = product_key AND deleted_at IS NULL AND NOT id = ANY(kept_images);
        END IF;
    END IF;

    -- Handle tags (replace-all semantics)
    IF body ? 'tags' THEN
        IF jsonb_typeof(body->'tags') IS DISTINCT FROM 'array'
           OR jsonb_array_length(body->'tags') > 128 THEN PERFORM shop.reject(400); END IF;

        FOR tag_entry IN SELECT value FROM jsonb_array_elements(body->'tags') LOOP
            IF jsonb_typeof(tag_entry) <> 'object'
               OR tag_entry - 'id' <> '{}'::jsonb
               OR jsonb_typeof(tag_entry->'id') IS DISTINCT FROM 'string' THEN
                PERFORM shop.reject(400);
            END IF;
            tag_ids := array_append(tag_ids, tag_entry->>'id');
        END LOOP;

        -- Replace taxonomy links for tags
        PERFORM shop.api_post_products_one_taxonomy(t, who, rid, '', '', jsonb_build_object(
            'tags', coalesce((SELECT jsonb_agg(id) FROM unnest(tag_ids) AS ids(id)), '[]'::jsonb),
            'categories', coalesce((SELECT jsonb_agg(c.id) FROM public.product_category_product link
                JOIN public.product_category c ON c.id = link.product_category_id
                WHERE link.product_id = product_key AND c.deleted_at IS NULL), '[]'::jsonb),
            'collections', CASE WHEN body ? 'collection_id' THEN jsonb_build_array(body->'collection_id')
                ELSE coalesce((SELECT jsonb_build_array(collection_id) FROM public.product
                    WHERE id = product_key), '[]'::jsonb) END,
            'types', CASE WHEN body ? 'type_id' THEN jsonb_build_array(body->'type_id')
                ELSE coalesce((SELECT jsonb_build_array(type_id) FROM public.product
                    WHERE id = product_key), '[]'::jsonb) END));
    END IF;

    -- Handle type_id and collection_id if provided separately
    IF body ? 'type_id' OR body ? 'collection_id' THEN
        PERFORM shop.api_post_products_one_taxonomy(t, who, rid, '', '', jsonb_build_object(
            'tags', coalesce((SELECT jsonb_agg(g.id) FROM public.product_tags link
                JOIN public.product_tag g ON g.id = link.product_tag_id
                WHERE link.product_id = product_key AND g.deleted_at IS NULL), '[]'::jsonb),
            'categories', coalesce((SELECT jsonb_agg(c.id) FROM public.product_category_product link
                JOIN public.product_category c ON c.id = link.product_category_id
                WHERE link.product_id = product_key AND c.deleted_at IS NULL), '[]'::jsonb),
            'collections', CASE WHEN body ? 'collection_id' THEN jsonb_build_array(body->'collection_id')
                ELSE coalesce((SELECT jsonb_build_array(collection_id) FROM public.product
                    WHERE id = product_key), '[]'::jsonb) END,
            'types', CASE WHEN body ? 'type_id' THEN jsonb_build_array(body->'type_id')
                ELSE coalesce((SELECT jsonb_build_array(type_id) FROM public.product
                    WHERE id = product_key), '[]'::jsonb) END));
    END IF;

    -- Handle sales_channels (replace semantics)
    IF body ? 'sales_channels' THEN
        PERFORM shop.p05_product_channels_replace(t, who, rid, body->'sales_channels');
    END IF;

    -- Handle shipping_profile_id
    IF body ? 'shipping_profile_id' THEN
        DELETE FROM public.product_shipping_profile WHERE product_id = product_key;
        PERFORM shop.catalog_product_create_links(t, product_key,
            jsonb_build_object('shipping_profile_id', body->'shipping_profile_id'));
    END IF;

    -- Handle variants (create/update within product update)
    IF body ? 'variants' THEN
        IF jsonb_typeof(body->'variants') IS DISTINCT FROM 'array'
           OR jsonb_array_length(body->'variants') > 64 THEN PERFORM shop.reject(400); END IF;

        FOR variant_entry IN SELECT value FROM jsonb_array_elements(body->'variants') LOOP
            IF jsonb_typeof(variant_entry) <> 'object' THEN PERFORM shop.reject(400); END IF;

            IF variant_entry ? 'id' THEN
                -- Update existing variant
                PERFORM shop.catalog_variant_validate(variant_entry - 'id', false, false, true);
                PERFORM shop.catalog_variant_write(t, parent, variant_entry->>'id', variant_entry - 'id', false, false);
            ELSE
                -- Create new variant
                PERFORM shop.api_variants_create(t, who, rid, '', '', variant_entry);
            END IF;
        END LOOP;
    END IF;

    -- Handle option_ids (reorder)
    IF body ? 'option_ids' THEN
        PERFORM pg_advisory_xact_lock(hashtextextended('catalog-options:' || t, 0));
        PERFORM shop.catalog_set_option_ids(t, who, rid, body->'option_ids');
    END IF;

    RETURN shop.admin_product_get(t, rid, '+categories.id');
END;
$$;

-- ============================================================================
-- Variant Update with Price Preservation
-- Medusa: updating variant fields without prices field preserves existing prices
-- ============================================================================

CREATE FUNCTION shop.p05_variant_update_preserve_prices(t text, who text, rid text, variant_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    parent public.product;
    variant_key text;
    result jsonb;
BEGIN
    IF body = '{}'::jsonb OR body ? 'id' THEN PERFORM shop.reject(400); END IF;

    -- Validate variant update fields (no prices in this path)
    IF body - ARRAY['title','sku','ean','upc','barcode','options','manage_inventory','allow_backorder'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    parent := shop.catalog_variant_parent(t, rid, true);
    variant_key := shop.pid(t, variant_id);

    -- Verify variant exists on this product
    IF NOT EXISTS (SELECT FROM public.product_variant v
        WHERE v.id = variant_key AND v.product_id = parent.id
          AND v.metadata->>'external_id' = variant_id AND v.deleted_at IS NULL) THEN
        PERFORM shop.reject(404);
    END IF;

    -- Update variant without touching prices
    PERFORM shop.catalog_variant_write(t, parent, variant_id, body, false, false);

    -- Return variant document with preserved prices
    SELECT shop.catalog_variant_document(v, rid) INTO result
    FROM public.product_variant v
    WHERE v.id = variant_key AND v.deleted_at IS NULL;

    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('variant', result);
END;
$$;

-- ============================================================================
-- Option Batch Operations (Add/Remove by IDs, Inline Creation, Ranking)
-- Medusa: POST /admin/products/:id/options/batch
-- ============================================================================

CREATE FUNCTION shop.p05_option_batch_add_by_ids(t text, who text, product_key text, option_ids jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    option_id text;
    link_key text;
    next_rank integer;
BEGIN
    IF jsonb_typeof(option_ids) IS DISTINCT FROM 'array'
       OR jsonb_array_length(option_ids) > 16 THEN PERFORM shop.reject(400); END IF;

    -- Get current max rank
    SELECT coalesce(max(link.rank), -1) + 1 INTO next_rank
    FROM public.product_product_option link
    WHERE link.product_id = shop.pid(t, product_key) AND link.deleted_at IS NULL;

    FOR option_id IN SELECT value FROM jsonb_array_elements_text(option_ids) ORDER BY value COLLATE "C" LOOP
        IF NOT shop.catalog_variant_key(option_id) THEN PERFORM shop.reject(400); END IF;

        -- Check if option already linked to this product
        IF EXISTS (SELECT FROM public.product_product_option link
            WHERE link.product_id = shop.pid(t, product_key)
              AND link.product_option_id = shop.pid(t, option_id)
              AND link.deleted_at IS NULL) THEN
            CONTINUE;
        END IF;

        -- Check if option exists and is accessible
        IF NOT EXISTS (SELECT FROM public.product_option o
            WHERE o.id = shop.pid(t, option_id) AND o.deleted_at IS NULL
              AND (o.metadata->>'tenant' = t OR o.metadata->>'tenant' IS NULL)) THEN
            PERFORM shop.reject(404);
        END IF;

        link_key := shop.uid('po_');
        INSERT INTO public.product_product_option (id, product_id, product_option_id, rank)
        VALUES (link_key, shop.pid(t, product_key), shop.pid(t, option_id), next_rank);
        next_rank := next_rank + 1;
    END LOOP;
END;
$$;

CREATE FUNCTION shop.p05_option_batch_remove_by_ids(t text, who text, product_key text, option_ids jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    option_id text;
BEGIN
    IF jsonb_typeof(option_ids) IS DISTINCT FROM 'array'
       OR jsonb_array_length(option_ids) > 16 THEN PERFORM shop.reject(400); END IF;

    FOR option_id IN SELECT value FROM jsonb_array_elements_text(option_ids) ORDER BY value COLLATE "C" LOOP
        IF NOT shop.catalog_variant_key(option_id) THEN PERFORM shop.reject(400); END IF;

        -- Soft delete the product-option link
        UPDATE public.product_product_option link
        SET deleted_at = now(), updated_at = now()
        WHERE link.product_id = shop.pid(t, product_key)
          AND link.product_option_id = shop.pid(t, option_id)
          AND link.deleted_at IS NULL;
    END LOOP;
END;
$$;

CREATE FUNCTION shop.p05_option_batch_add_inline(t text, who text, product_key text, options jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    option_entry jsonb;
    next_rank integer;
BEGIN
    IF jsonb_typeof(options) IS DISTINCT FROM 'array'
       OR jsonb_array_length(options) > 16 THEN PERFORM shop.reject(400); END IF;

    SELECT coalesce(max(link.rank), -1) + 1 INTO next_rank
    FROM public.product_product_option link
    WHERE link.product_id = shop.pid(t, product_key) AND link.deleted_at IS NULL;

    FOR option_entry IN SELECT value FROM jsonb_array_elements(options) LOOP
        PERFORM shop.catalog_exclusive_option(shop.pid(t, product_key), option_entry, next_rank);
        next_rank := next_rank + 1;
    END LOOP;
END;
$$;

CREATE FUNCTION shop.p05_option_batch_update_values_with_ranks(t text, who text, product_key text, updates jsonb)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    update_entry jsonb;
    option_link public.product_product_option;
    value_entry jsonb;
    value_key text;
    next_rank integer;
    exclusive boolean;
BEGIN
    IF jsonb_typeof(updates) IS DISTINCT FROM 'array'
       OR jsonb_array_length(updates) > 16 THEN PERFORM shop.reject(400); END IF;

    FOR update_entry IN SELECT value FROM jsonb_array_elements(updates) LOOP
        IF jsonb_typeof(update_entry) <> 'object'
           OR update_entry - ARRAY['product_option_id','add','remove','ranks'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;

        -- Get the product-option link
        SELECT link.* INTO option_link
        FROM public.product_product_option link
        WHERE link.product_id = shop.pid(t, product_key)
          AND link.product_option_id = shop.pid(t, update_entry->>'product_option_id')
          AND link.deleted_at IS NULL;

        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

        -- Check if option is exclusive (product-scoped) or global
        SELECT o.is_exclusive INTO exclusive
        FROM public.product_option o
        WHERE o.id = option_link.product_option_id;

        -- For global options, ranks can only be changed by updating the option itself
        IF NOT exclusive AND update_entry ? 'ranks' THEN
            PERFORM shop.api_error(400, 'invalid_data',
                format('The values of global product options can only be ranked by updating the option itself: [%s]',
                    update_entry->>'product_option_id'));
        END IF;

        -- Handle value additions
        IF update_entry ? 'add' AND jsonb_typeof(update_entry->'add') = 'array' THEN
            next_rank := coalesce((SELECT max(v.rank) FROM public.product_option_value v
                WHERE v.option_id = option_link.product_option_id AND v.deleted_at IS NULL), -1) + 1;

            FOR value_entry IN SELECT value FROM jsonb_array_elements(update_entry->'add') LOOP
                IF jsonb_typeof(value_entry) <> 'object'
                   OR value_entry - ARRAY['value','rank'] <> '{}'::jsonb
                   OR jsonb_typeof(value_entry->'value') IS DISTINCT FROM 'string'
                   OR NOT shop.catalog_option_choice(value_entry->>'value') THEN
                    PERFORM shop.reject(400);
                END IF;

                value_key := shop.uid('optval_');
                INSERT INTO public.product_option_value (id, option_id, value, rank)
                VALUES (value_key, option_link.product_option_id, value_entry->>'value',
                    COALESCE((value_entry->>'rank')::integer, next_rank));

                -- Link to product if exclusive
                IF exclusive THEN
                    INSERT INTO public.product_product_option_value (id, product_product_option_id, product_option_value_id)
                    VALUES (shop.uid('pov_'), option_link.id, value_key);
                END IF;

                next_rank := next_rank + 1;
            END LOOP;
        END IF;

        -- Handle value removals
        IF update_entry ? 'remove' AND jsonb_typeof(update_entry->'remove') = 'array' THEN
            FOR value_entry IN SELECT value FROM jsonb_array_elements(update_entry->'remove') LOOP
                IF jsonb_typeof(value_entry) <> 'string' THEN PERFORM shop.reject(400); END IF;

                UPDATE public.product_option_value v
                SET deleted_at = now()
                WHERE v.option_id = option_link.product_option_id
                  AND v.value = value_entry #>> '{}'
                  AND v.deleted_at IS NULL;

                IF exclusive THEN
                    UPDATE public.product_product_option_value pov
                    SET deleted_at = now()
                    FROM public.product_option_value v
                    WHERE pov.product_product_option_id = option_link.id
                      AND pov.product_option_value_id = v.id
                      AND v.value = value_entry #>> '{}'
                      AND pov.deleted_at IS NULL;
                END IF;
            END LOOP;
        END IF;

        -- Handle ranks for exclusive options
        IF exclusive AND update_entry ? 'ranks' THEN
            PERFORM shop.catalog_option_validate_ranks(update_entry->'ranks',
                (SELECT jsonb_agg(v.value) FROM public.product_option_value v
                 WHERE v.option_id = option_link.product_option_id AND v.deleted_at IS NULL));

            FOR value_entry IN SELECT * FROM jsonb_each_text(update_entry->'ranks') LOOP
                UPDATE public.product_option_value v
                SET rank = (value_entry.value)::integer
                WHERE v.option_id = option_link.product_option_id
                  AND v.value = value_entry.key
                  AND v.deleted_at IS NULL;
            END LOOP;
        END IF;
    END LOOP;
END;
$$;

-- ============================================================================
-- Inventory Item Batch Operations
-- Medusa: POST /admin/products/:id/variants/inventory-items/batch
-- ============================================================================

CREATE FUNCTION shop.p05_inventory_item_batch(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    product_key text;
    lane text;
    entry jsonb;
    variant_key text;
    item_handle text;
    amount numeric;
    created jsonb := '[]'::jsonb;
    updated jsonb := '[]'::jsonb;
    deleted jsonb := '[]'::jsonb;
    seen_keys text[] := '{}';
    key_pair text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['create','update','delete'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    product_key := shop.catalog_link_product(t, rid);

    -- Validate all entries first
    FOREACH lane IN ARRAY ARRAY['create','update','delete'] LOOP
        IF NOT body ? lane THEN CONTINUE; END IF;
        IF jsonb_typeof(body->lane) IS DISTINCT FROM 'array'
           OR jsonb_array_length(body->lane) > 32 THEN PERFORM shop.reject(400); END IF;

        FOR entry IN SELECT value FROM jsonb_array_elements(body->lane) LOOP
            IF jsonb_typeof(entry) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
            IF jsonb_typeof(entry->'variant_id') IS DISTINCT FROM 'string'
               OR jsonb_typeof(entry->'inventory_item_id') IS DISTINCT FROM 'string'
               OR NOT shop.catalog_link_handle(entry->>'variant_id')
               OR NOT shop.catalog_link_handle(entry->>'inventory_item_id') THEN
                PERFORM shop.reject(400);
            END IF;

            IF lane = 'delete' THEN
                IF entry - ARRAY['variant_id','inventory_item_id'] <> '{}'::jsonb THEN
                    PERFORM shop.reject(400);
                END IF;
            ELSE
                IF entry - ARRAY['variant_id','inventory_item_id','required_quantity'] <> '{}'::jsonb THEN
                    PERFORM shop.reject(400);
                END IF;
                amount := shop.catalog_link_quantity(entry->'required_quantity');
            END IF;

            key_pair := entry->>'variant_id' || ':' || entry->>'inventory_item_id';
            IF key_pair = ANY(seen_keys) THEN PERFORM shop.reject(400); END IF;
            seen_keys := array_append(seen_keys, key_pair);
        END LOOP;
    END LOOP;

    -- Lock inventory items in order
    PERFORM FROM public.inventory_item i
    WHERE i.id IN (SELECT shop.catalog_inventory_id(t, value->>'inventory_item_id')
        FROM jsonb_array_elements(coalesce(body->'create','[]'::jsonb)
            || coalesce(body->'update','[]'::jsonb)
            || coalesce(body->'delete','[]'::jsonb)))
      AND i.deleted_at IS NULL
    ORDER BY i.id COLLATE "C" FOR UPDATE;

    -- Execute operations
    FOREACH lane IN ARRAY ARRAY['create','update','delete'] LOOP
        FOR entry IN SELECT value FROM jsonb_array_elements(coalesce(body->lane, '[]'::jsonb))
            ORDER BY (value->>'variant_id') COLLATE "C", (value->>'inventory_item_id') COLLATE "C"
        LOOP
            variant_key := (shop.catalog_link_variant(product_key, entry->>'variant_id')).id;
            item_handle := entry->>'inventory_item_id';
            amount := CASE WHEN lane = 'delete' THEN NULL
                          ELSE shop.catalog_link_quantity(entry->'required_quantity') END;

            IF shop.catalog_inventory_link_change(t, variant_key, item_handle, amount, lane) THEN
                IF lane = 'delete' THEN
                    deleted := deleted || jsonb_build_array(entry);
                ELSE
                    updated := updated || jsonb_build_array(entry || jsonb_build_object('required_quantity', amount));
                END IF;
            END IF;
        END LOOP;
    END LOOP;

    RETURN jsonb_build_object('created', created, 'updated', updated, 'deleted', deleted);
END;
$$;

-- ============================================================================
-- Product Batch with Full Medusa Shape
-- Medusa: POST /admin/products/batch with create[], update[], delete[]
-- Supports full product shape including variants, options, images, etc.
-- ============================================================================

CREATE FUNCTION shop.p05_product_batch_full(t text, who text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    lane text;
    entry jsonb;
    product_key text;
    created jsonb := '[]'::jsonb;
    updated jsonb := '[]'::jsonb;
    deleted jsonb := '[]'::jsonb;
    seen_ids text[] := '{}';
    doc jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['create','update','delete'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate all entries first to catch duplicates early
    FOREACH lane IN ARRAY ARRAY['create','update','delete'] LOOP
        IF NOT body ? lane THEN CONTINUE; END IF;
        IF jsonb_typeof(body->lane) IS DISTINCT FROM 'array'
           OR jsonb_array_length(body->lane) > 32 THEN PERFORM shop.reject(400); END IF;

        FOR entry IN SELECT value FROM jsonb_array_elements(body->lane) LOOP
            IF lane = 'delete' THEN
                IF jsonb_typeof(entry) IS DISTINCT FROM 'string' THEN PERFORM shop.reject(400); END IF;
                product_key := entry #>> '{}';
            ELSE
                IF jsonb_typeof(entry) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
                IF lane = 'create' AND NOT entry ? 'title' THEN PERFORM shop.reject(400); END IF;
                product_key := coalesce(entry->>'id', shop.uid('prod_'));
            END IF;

            IF product_key COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' OR product_key = ANY(seen_ids) THEN
                PERFORM shop.reject(400);
            END IF;
            seen_ids := array_append(seen_ids, product_key);
        END LOOP;
    END LOOP;

    -- Execute operations
    FOREACH lane IN ARRAY ARRAY['create','update','delete'] LOOP
        FOR entry IN SELECT value FROM jsonb_array_elements(coalesce(body->lane, '[]'::jsonb))
            ORDER BY CASE WHEN jsonb_typeof(entry) = 'string' THEN entry #>> '{}'
                          ELSE entry->>'id' END COLLATE "C"
        LOOP
            IF lane = 'delete' THEN
                product_key := entry #>> '{}';
                PERFORM shop.api_catalog_delete(t, who, product_key, '', '', '{}');
                deleted := deleted || jsonb_build_array(entry);
            ELSIF lane = 'create' THEN
                -- Use full product create if complex, otherwise compact publish
                IF entry ?| ARRAY['options','variants','categories','shipping_profile_id','sales_channels',
                                  'tags','type_id','collection_id','external_id','discountable','is_giftcard'] THEN
                    doc := shop.catalog_product_create(t, who, entry->>'id', entry);
                ELSE
                    PERFORM shop.publish(t, who, entry->>'id', entry);
                    doc := shop.admin_product_get(t, coalesce(entry->>'id', ''), NULL)->'product';
                END IF;
                created := created || jsonb_build_array(doc);
            ELSE
                -- Update
                product_key := entry->>'id';
                IF entry - 'id' = '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
                doc := shop.p05_product_update(t, who, product_key, entry - 'id');
                updated := updated || jsonb_build_array(doc->'product');
            END IF;
        END LOOP;
    END LOOP;

    RETURN jsonb_build_object('created', created, 'updated', updated, 'deleted', deleted);
END;
$$;

-- ============================================================================
-- Collection Product Batch (Add/Remove Products)
-- Medusa: POST /admin/collections/:id/products with add[], remove[]
-- ============================================================================

CREATE FUNCTION shop.p05_collection_products_batch(t text, who text, collection_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    collection_key text;
    additions jsonb;
    removals jsonb;
    product_ids text[];
    product_count integer;
    added jsonb := '[]'::jsonb;
    removed jsonb := '[]'::jsonb;
    entry text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['add','remove'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    additions := coalesce(body->'add', '[]'::jsonb);
    removals := coalesce(body->'remove', '[]'::jsonb);

    IF jsonb_typeof(additions) IS DISTINCT FROM 'array'
       OR jsonb_typeof(removals) IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;

    IF jsonb_array_length(additions) > 32 OR jsonb_array_length(removals) > 32
       OR jsonb_array_length(additions || removals) = 0 THEN
        PERFORM shop.reject(400);
    END IF;

    -- Validate product IDs
    IF EXISTS (SELECT FROM jsonb_array_elements(additions || removals) AS input(value)
        WHERE jsonb_typeof(value) <> 'string'
           OR (value #>> '{}') COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$') THEN
        PERFORM shop.reject(400);
    END IF;

    collection_key := shop.pid(t, collection_id);

    -- Verify collection exists
    IF NOT EXISTS (SELECT FROM public.product_collection c
        WHERE c.id = collection_key AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL) THEN
        PERFORM shop.reject(404);
    END IF;

    -- Collect and lock product IDs
    SELECT array_agg(DISTINCT shop.pid(t, external_id)) INTO product_ids
    FROM jsonb_array_elements_text(additions || removals) AS input(external_id);

    IF cardinality(product_ids) <> jsonb_array_length(additions || removals) THEN
        PERFORM shop.reject(400);
    END IF;

    PERFORM FROM public.product p
    WHERE p.id = ANY(product_ids) AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    ORDER BY p.id FOR UPDATE;
    GET DIAGNOSTICS product_count = ROW_COUNT;

    IF product_count <> cardinality(product_ids) THEN PERFORM shop.reject(404); END IF;

    -- Remove products
    FOR entry IN SELECT value FROM jsonb_array_elements_text(removals) ORDER BY value COLLATE "C" LOOP
        UPDATE public.product_collection_product link
        SET deleted_at = now(), updated_at = now()
        WHERE link.product_collection_id = collection_key
          AND link.product_id = shop.pid(t, entry)
          AND link.deleted_at IS NULL;
        IF FOUND THEN removed := removed || jsonb_build_array(entry); END IF;
    END LOOP;

    -- Add products
    FOR entry IN SELECT value FROM jsonb_array_elements_text(additions) ORDER BY value COLLATE "C" LOOP
        INSERT INTO public.product_collection_product (id, product_collection_id, product_id)
        SELECT shop.uid('pcp_'), collection_key, shop.pid(t, entry)
        WHERE NOT EXISTS (
            SELECT FROM public.product_collection_product link
            WHERE link.product_collection_id = collection_key
              AND link.product_id = shop.pid(t, entry)
              AND link.deleted_at IS NULL
        );
        IF FOUND THEN added := added || jsonb_build_array(entry); END IF;
    END LOOP;

    RETURN jsonb_build_object('added', added, 'removed', removed);
END;
$$;

-- Grant execute permissions
REVOKE EXECUTE ON FUNCTION
    shop.p05_metadata_merge(jsonb, jsonb),
    shop.p05_product_channels_replace(text, text, text, jsonb),
    shop.p05_product_update(text, text, text, jsonb),
    shop.p05_variant_update_preserve_prices(text, text, text, text, jsonb),
    shop.p05_option_batch_add_by_ids(text, text, text, jsonb),
    shop.p05_option_batch_remove_by_ids(text, text, text, jsonb),
    shop.p05_option_batch_add_inline(text, text, text, jsonb),
    shop.p05_option_batch_update_values_with_ranks(text, text, text, jsonb),
    shop.p05_inventory_item_batch(text, text, text, jsonb),
    shop.p05_product_batch_full(text, text, jsonb),
    shop.p05_collection_products_batch(text, text, text, jsonb)
FROM PUBLIC;
