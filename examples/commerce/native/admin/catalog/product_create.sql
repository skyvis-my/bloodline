CREATE FUNCTION shop.catalog_exclusive_option(product_key text, option_entry jsonb, position_index integer)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    option_title text;
    option_key text;
    link_key text;
BEGIN
    option_title := option_entry->>'title';
    IF jsonb_typeof(option_entry) <> 'object' OR option_entry - ARRAY['title','values'] <> '{}'::jsonb
       OR jsonb_typeof(option_entry->'title') IS DISTINCT FROM 'string'
       OR NOT shop.catalog_option_choice(option_title)
       OR jsonb_typeof(option_entry->'values') IS DISTINCT FROM 'array' THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(option_entry->'values') NOT BETWEEN 1 AND 32 OR EXISTS (
        SELECT FROM jsonb_array_elements(option_entry->'values') choice
        WHERE jsonb_typeof(choice) <> 'string' OR NOT shop.catalog_option_choice(choice #>> '{}')
    ) OR (
        SELECT count(DISTINCT choice) FROM jsonb_array_elements(option_entry->'values') choice
    ) <> jsonb_array_length(option_entry->'values') THEN PERFORM shop.reject(400); END IF;

    option_key := shop.uid('opt_');
    link_key := shop.uid('po_');
    INSERT INTO public.product_option (id,title,is_exclusive)
    VALUES (option_key, option_title, true);
    INSERT INTO public.product_product_option (id,product_id,product_option_id,rank)
    VALUES (link_key,product_key,option_key,position_index);
    WITH choices AS (
        INSERT INTO public.product_option_value (id,option_id,value,rank)
        SELECT shop.uid('optval_'), option_key, choice.value, choice.position - 1
        FROM jsonb_array_elements_text(option_entry->'values') WITH ORDINALITY choice(value,position)
        RETURNING id
    )
    INSERT INTO public.product_product_option_value (id,product_product_option_id,product_option_value_id)
    SELECT shop.uid('pov_'),link_key,choices.id FROM choices;
END;
$$;

CREATE FUNCTION shop.catalog_dimension(value jsonb) RETURNS real
LANGUAGE plpgsql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
BEGIN
    IF value = 'null'::jsonb THEN RETURN NULL; END IF;
    IF jsonb_typeof(value) <> 'number' OR (value::text)::numeric NOT BETWEEN 0 AND 1000000000
        THEN PERFORM shop.reject(400); END IF;
    RETURN (value::text)::real;
END;
$$;

CREATE FUNCTION shop.catalog_set_channels(t text, who text, product_key text, body jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    channel jsonb;
    channels text[] := '{}';
BEGIN
    IF jsonb_typeof(body->'sales_channels') IS DISTINCT FROM 'array'
       OR jsonb_array_length(body->'sales_channels') > 32 THEN PERFORM shop.reject(400); END IF;
    -- Use the membership route's tenant checks and acquire channel locks in ID order.
    FOR channel IN SELECT value FROM jsonb_array_elements(body->'sales_channels') ORDER BY value->>'id' LOOP
        IF jsonb_typeof(channel) <> 'object' OR channel - 'id' <> '{}'::jsonb
           OR jsonb_typeof(channel->'id') IS DISTINCT FROM 'string'
           OR octet_length(channel->>'id') NOT BETWEEN 1 AND 96 OR channel->>'id' = ANY(channels)
        THEN PERFORM shop.reject(400); END IF;
        channels := array_append(channels, channel->>'id');
        PERFORM shop.api_post_sales_channels_one_products(t, who, channel->>'id', '', '',
            jsonb_build_object('add',jsonb_build_array(product_key)));
    END LOOP;

    UPDATE public.product_sales_channel link SET deleted_at = now(), updated_at = now()
    WHERE link.product_id = shop.pid(t,product_key) AND link.deleted_at IS NULL
        AND NOT EXISTS (SELECT FROM unnest(channels) c(id) WHERE shop.pid(t,c.id) = link.sales_channel_id);
END;
$$;

CREATE FUNCTION shop.catalog_product_create(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    product_key text := 'prod_' || replace(uuidv7()::text, '-', '');
    parent public.product;
    product_handle text := body->>'handle';
    option_entry jsonb;
    variant_entry jsonb;
    variant_body jsonb;
    written public.product_variant;
    option_title text;
    option_rank integer := 0;
    declared_options jsonb := '{}'::jsonb;
    base_price jsonb;
    input_position integer := 0;
    channel jsonb;
    inventory_entry jsonb;
    choices jsonb;
BEGIN
    -- The compact publish request still creates the example's default SKU and stock.
    IF NOT body ?| ARRAY['options','variants','categories','shipping_profile_id','sales_channels','tags','type_id',
                        'collection_id','external_id','discountable','is_giftcard'] THEN
        RETURN shop.publish(t, who, rid, body);
    END IF;

    IF body - ARRAY['title','status','options','variants','categories','shipping_profile_id','sales_channels',
                    'tags','type_id','description','handle','images','collection_id','external_id','discountable','is_giftcard','metadata','weight','length','width','height'] <> '{}'::jsonb
       OR (body ? 'metadata' AND (jsonb_typeof(body->'metadata') <> 'object'
           OR body->'metadata' ?| ARRAY['tenant','external_id']))
       OR (body ? 'is_giftcard' AND jsonb_typeof(body->'is_giftcard') <> 'boolean')
       OR (body ? 'discountable' AND jsonb_typeof(body->'discountable') <> 'boolean')
       OR jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
       OR body->>'title' !~ '[^[:space:]]' OR octet_length(body->>'title') > 512
       OR (body ? 'status' AND (jsonb_typeof(body->'status') <> 'string'
           OR body->>'status' NOT IN ('draft','proposed','published','rejected')))
       OR (body ? 'sales_channels' AND jsonb_typeof(body->'sales_channels') <> 'array')
       OR (body ? 'tags' AND jsonb_typeof(body->'tags') <> 'array')
       OR (body ? 'type_id' AND jsonb_typeof(body->'type_id') <> 'string')
       OR (body ? 'collection_id' AND jsonb_typeof(body->'collection_id') <> 'string')
       OR (body ? 'external_id' AND (jsonb_typeof(body->'external_id') NOT IN ('string','null')
           OR octet_length(body->>'external_id') NOT BETWEEN 1 AND 512 OR body->>'external_id' ~ '[[:cntrl:]]'))
       OR (body ? 'description' AND (jsonb_typeof(body->'description') NOT IN ('string','null')
           OR octet_length(body->>'description') > 8192))
       OR (body ? 'handle' AND (jsonb_typeof(body->'handle') <> 'string'
           OR body->>'handle' COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,127}$'))
       OR (body ? 'images' AND jsonb_typeof(body->'images') <> 'array')
       OR (body ? 'options' AND jsonb_typeof(body->'options') <> 'array')
       OR (body ? 'variants' AND jsonb_typeof(body->'variants') <> 'array') THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_array_length(body->'options') > 16 OR jsonb_array_length(body->'variants') > 64
       OR jsonb_array_length(body->'sales_channels') > 32 OR jsonb_array_length(body->'images') > 64 THEN
        PERFORM shop.reject(400);
    END IF;

    IF product_handle IS NULL THEN
        product_handle := trim(both '-' FROM left(regexp_replace(lower(body->>'title' COLLATE "C"),
            '[^a-z0-9]+','-','g'),128));
        IF product_handle = '' THEN product_handle := product_key; END IF;
    END IF;
    -- Let the live-handle index arbitrate simultaneous titles. A caller's
    -- explicit handle is never silently replaced.
    LOOP
        INSERT INTO public.product (id, handle, title, description, thumbnail, status, external_id,
            weight, length, width, height, is_giftcard, discountable, metadata)
        VALUES (shop.pid(t, product_key), shop.pid(t,product_handle), body->>'title', body->>'description',
            body#>>'{images,0,url}', coalesce(body->>'status','draft'), body->>'external_id',
            shop.catalog_dimension(body->'weight'),shop.catalog_dimension(body->'length'),
            shop.catalog_dimension(body->'width'),shop.catalog_dimension(body->'height'),
            coalesce((body->>'is_giftcard')::boolean, false),
            NOT coalesce((body->>'is_giftcard')::boolean,false) AND coalesce((body->>'discountable')::boolean,true),
            coalesce(body->'metadata','{}'::jsonb) || jsonb_build_object('tenant',t,'external_id',product_key))
        ON CONFLICT (handle) WHERE deleted_at IS NULL DO NOTHING
        RETURNING * INTO parent;
        EXIT WHEN FOUND;
        IF body ? 'handle' THEN
            PERFORM shop.api_error(409,'duplicate_error',format('Product with handle: %s, already exists.',product_handle));
        END IF;
        IF product_handle = product_key THEN PERFORM shop.reject(409); END IF;
        product_handle := product_key;
    END LOOP;
    IF body ? 'images' THEN PERFORM shop.catalog_images(t, parent.id, body->'images'); END IF;

    IF body ?| ARRAY['tags','type_id','collection_id'] THEN
        IF jsonb_array_length(body->'tags') > 128 OR EXISTS (
            SELECT FROM jsonb_array_elements(body->'tags') tag
            WHERE jsonb_typeof(tag) <> 'object' OR tag - 'id' <> '{}'::jsonb
                OR jsonb_typeof(tag->'id') IS DISTINCT FROM 'string'
        ) THEN PERFORM shop.reject(400); END IF;
        PERFORM shop.api_post_products_one_taxonomy(t, who, product_key, '', '', jsonb_build_object(
            'categories','[]'::jsonb,
            'collections',CASE WHEN body ? 'collection_id' THEN jsonb_build_array(body->'collection_id') ELSE '[]'::jsonb END,
            'tags',coalesce((SELECT jsonb_agg(tag->'id') FROM jsonb_array_elements(body->'tags') tag),'[]'::jsonb),
            'types',CASE WHEN body ? 'type_id' THEN jsonb_build_array(body->'type_id') ELSE '[]'::jsonb END));
        SELECT * INTO STRICT parent FROM public.product WHERE id = parent.id;
    END IF;

    -- An explicit empty list opts out of the tenant's default channel.
    IF NOT body ? 'sales_channels' THEN
        SELECT jsonb_build_object('id', coalesce(c.metadata->>'external_id', shop.pricing_rules_external(t, c.id)))
        INTO channel
        FROM public.store s JOIN public.sales_channel c ON c.id = s.default_sales_channel_id
        WHERE s.id = 'store_' || t AND shop.pricing_stores_owned(t, s)
            AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND NOT c.is_disabled;
        IF FOUND THEN body := body || jsonb_build_object('sales_channels', jsonb_build_array(channel)); END IF;
    END IF;

    IF body ? 'sales_channels' THEN PERFORM shop.catalog_set_channels(t,who,product_key,body); END IF;

    IF body ?| ARRAY['categories','shipping_profile_id'] THEN
        PERFORM shop.catalog_product_create_links(t, parent.id, body);
    END IF;

    FOR option_entry IN SELECT value FROM jsonb_array_elements(body->'options') LOOP
        option_title := option_entry->>'title';
        IF declared_options ? option_title THEN PERFORM shop.reject(400); END IF;
        PERFORM shop.catalog_exclusive_option(parent.id, option_entry, option_rank);
        option_rank := option_rank + 1;
        declared_options := declared_options || jsonb_build_object(option_title,option_entry->'values');
    END LOOP;

    FOR variant_entry IN SELECT value FROM jsonb_array_elements(body->'variants') LOOP
        IF jsonb_typeof(variant_entry) <> 'object'
           OR variant_entry - ARRAY['title','sku','options','prices','manage_inventory','allow_backorder','inventory_items',
                'ean','upc','barcode'] <> '{}'::jsonb
           OR (variant_entry ? 'options' AND jsonb_typeof(variant_entry->'options') <> 'object')
           OR (variant_entry ? 'inventory_items' AND jsonb_typeof(variant_entry->'inventory_items') <> 'array')
           OR (variant_entry ? 'prices' AND jsonb_typeof(variant_entry->'prices') <> 'array')
           OR (variant_entry ? 'manage_inventory' AND jsonb_typeof(variant_entry->'manage_inventory') <> 'boolean')
           OR (variant_entry ? 'allow_backorder' AND jsonb_typeof(variant_entry->'allow_backorder') <> 'boolean') THEN
            PERFORM shop.reject(400);
        END IF;
        choices := coalesce(variant_entry->'options', '{}'::jsonb);
        IF (variant_entry ? 'options' AND (SELECT count(*) FROM jsonb_object_keys(choices))
                <> coalesce(jsonb_array_length(body->'options'),0))
           OR EXISTS (
               SELECT FROM jsonb_each(variant_entry->'options') choice
               WHERE jsonb_typeof(choice.value) <> 'string' OR NOT declared_options ? choice.key
                  OR NOT (declared_options->choice.key) ? (choice.value #>> '{}')
           ) THEN PERFORM shop.reject(400); END IF;

        SELECT price->'amount' INTO base_price FROM jsonb_array_elements(variant_entry->'prices') price
        WHERE price->>'currency_code' = 'usd' LIMIT 1;
        variant_body := (variant_entry - ARRAY['manage_inventory','allow_backorder','inventory_items']) || jsonb_build_object(
            'id',shop.uid('variant_'),'unit_price',coalesce(base_price,'0'::jsonb),'options',choices,
            'prices',coalesce(variant_entry->'prices','[]'::jsonb));
        IF NOT variant_entry ? 'options' THEN variant_body := variant_body - 'options'; END IF;
        -- Nested Medusa variants may omit the SKU. Keep explicit invalid values invalid.
        IF NOT variant_body ? 'sku' THEN
            variant_body := variant_body || jsonb_build_object('sku', variant_body->>'id');
        END IF;
        PERFORM shop.catalog_variant_validate(variant_body, true, true, true);
        written := shop.catalog_variant_write(t, parent, variant_body->>'id', variant_body, true, true,
            generated_id => true);
        UPDATE public.product_variant
        SET manage_inventory = coalesce((variant_entry->>'manage_inventory')::boolean, true),
            allow_backorder = coalesce((variant_entry->>'allow_backorder')::boolean, false),
            metadata = metadata || jsonb_build_object('price_list_minor_units', true,'input_position',input_position)
        WHERE id = written.id RETURNING * INTO written;
        IF jsonb_array_length(variant_entry->'inventory_items') > 32
           OR (variant_entry ? 'inventory_items' AND NOT written.manage_inventory) THEN PERFORM shop.reject(400); END IF;
        IF EXISTS (SELECT FROM jsonb_array_elements(variant_entry->'inventory_items') item
            GROUP BY item->>'inventory_item_id' HAVING count(*) > 1) THEN
            PERFORM shop.api_error(400,'invalid_data',
                format('Cannot associate duplicate inventory items to variant(s) %s',written.id));
        END IF;
        FOR inventory_entry IN SELECT value FROM jsonb_array_elements(variant_entry->'inventory_items')
            ORDER BY value->>'inventory_item_id'
        LOOP
            IF jsonb_typeof(inventory_entry) <> 'object'
               OR inventory_entry - ARRAY['inventory_item_id','required_quantity'] <> '{}'::jsonb
               OR jsonb_typeof(inventory_entry->'inventory_item_id') IS DISTINCT FROM 'string'
               OR NOT shop.catalog_inventory_sku(inventory_entry->>'inventory_item_id') THEN PERFORM shop.reject(400); END IF;
            IF shop.catalog_inventory_id(t,inventory_entry->>'inventory_item_id') IS NULL THEN
                PERFORM shop.api_error(400,'invalid_data',format('Inventory Items with ids: %s was not found',
                    inventory_entry->>'inventory_item_id'));
            END IF;
            PERFORM shop.catalog_inventory_link_change(t, written.id, inventory_entry->>'inventory_item_id',
                shop.catalog_link_quantity(inventory_entry->'required_quantity'), 'create');
        END LOOP;
        PERFORM shop.catalog_variant_inventory(t, written);

        input_position := input_position + 1;
    END LOOP;

    RETURN jsonb_build_object('product', shop.catalog_product_document(t, parent,
        '{}'::jsonb, shop.catalog_product_fields(NULL)));
END;
$$;

GRANT INSERT ON public.product_variant_option TO shop;
GRANT UPDATE (variant_rank) ON public.product_variant TO shop;
