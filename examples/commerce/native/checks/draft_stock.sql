-- Exercise the stock consequences of conversion through the application role.
BEGIN;
SET LOCAL ROLE shop;
DO $$
DECLARE
    start_level public.inventory_level;
    oid text;
    line_key text;
    hold_id text;
    outcome text;
    dispatch text;
    site text;
    third_site text;
BEGIN
    FOREACH outcome IN ARRAY ARRAY['cancelled','shipped','split'] LOOP
        SELECT * INTO STRICT start_level FROM public.inventory_level WHERE id = 'ilevel_tea';
        PERFORM set_config('shop.expected', '0', true);
        oid := shop.api_drafts_create('demo','admin','','','',
            '{"region_id":"reg_us","shipping_address":{"country_code":"US","address_1":"1 Main St"},"items":[{"variant_id":"variant_tea","quantity":2}]}')
            #>> '{draft_order,id}';
        PERFORM shop.api_draft_convert('demo','admin',oid,'','','{}');
        SELECT line_item_id, external_id INTO STRICT line_key, hold_id FROM public.reservation_item
        WHERE metadata->>'order' = oid AND deleted_at IS NULL AND quantity = 2;
        IF NOT EXISTS (SELECT FROM public.inventory_level WHERE id = start_level.id
            AND stocked_quantity = start_level.stocked_quantity
            AND reserved_quantity = start_level.reserved_quantity + 2) THEN
            RAISE EXCEPTION 'Draft conversion must reserve two units without consuming them';
        END IF;
        BEGIN
            PERFORM shop.catalog_reservation_lock('demo', hold_id);
            RAISE EXCEPTION 'An order reservation cannot be edited independently';
        EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
        END;
        IF outcome = 'cancelled' THEN
            PERFORM shop.api_post_order_edits('demo','admin','','','',
                jsonb_build_object('id','draft-stock-edit','order_id',oid,'requested','placed','note',''));
            PERFORM set_config('shop.expected','1',true);
            PERFORM shop.api_order_actions_items_item('demo','admin','draft-stock-edit',line_key,'','{"quantity":3}');
            PERFORM set_config('shop.expected','2',true);
            PERFORM shop.api_order_actions_request('demo','admin','draft-stock-edit','','','{}');
            PERFORM set_config('shop.expected','3',true);
            PERFORM shop.api_order_actions_apply('demo','admin','draft-stock-edit','','','{}');
            IF NOT EXISTS (SELECT FROM public.inventory_level WHERE id = start_level.id
                AND stocked_quantity = start_level.stocked_quantity
                AND reserved_quantity = start_level.reserved_quantity + 3) THEN
                RAISE EXCEPTION 'Order edit must replace the reservation with three units';
            END IF;
        END IF;
        IF outcome = 'split' THEN
            FOR part IN 1..2 LOOP
                dispatch := shop.fulfilladmin_create('demo','admin','',jsonb_build_object(
                    'order_id',oid,'location_id','loc_demo','provider_id','manual_manual',
                    'items',jsonb_build_array(jsonb_build_object('id',line_key,'quantity',1))))
                    #>> '{fulfillment,id}';
                PERFORM shop.fulfilladmin_transition('demo','admin',oid,dispatch,'ship','{"labels":[]}');
                -- Another label on the same fulfillment must not consume its units again.
                PERFORM shop.fulfilladmin_transition('demo','admin',oid,dispatch,'ship','{"labels":[]}');
                IF NOT EXISTS (SELECT FROM public.inventory_level WHERE id = start_level.id
                    AND reserved_quantity = start_level.reserved_quantity + 2 - part
                    AND stocked_quantity = start_level.stocked_quantity - part) THEN
                    RAISE EXCEPTION 'Incorrect reservation after shipment %', part;
                END IF;
            END LOOP;
        ELSE
            PERFORM shop.fulfill('demo','admin',oid,jsonb_build_object('status',outcome));
        END IF;
        IF EXISTS (SELECT FROM public.reservation_item WHERE metadata->>'order' = oid AND deleted_at IS NULL)
            OR NOT EXISTS (SELECT FROM public.inventory_level WHERE id = start_level.id
                AND reserved_quantity = start_level.reserved_quantity
                AND stocked_quantity = start_level.stocked_quantity - CASE WHEN outcome = 'cancelled' THEN 0 ELSE 2 END)
        THEN RAISE EXCEPTION 'Incorrect stock after %', outcome; END IF;
    END LOOP;
    PERFORM shop.publish('demo','admin','',
        '{"id":"draft-local","title":"Local item","unit_price":100,"stock":0}');
    site := shop.api_locations_create('demo','admin','','','','{"name":"Draft warehouse"}')
        #>> '{stock_location,id}';
    PERFORM shop.api_post_inventory_items_id_location_levels('demo','admin','draft-local','','',
        jsonb_build_object('location_id',site,'stocked_quantity',1));
    -- A fulfillment ships whole line units from one site, including every component.
    PERFORM shop.catalog_inventory_link_change('demo','variant_mug','draft-local',1,'create');
    oid := shop.api_drafts_create('demo','admin','','','',
        '{"region_id":"reg_us","items":[{"variant_id":"variant_mug","quantity":1}]}')
        #>> '{draft_order,id}';
    BEGIN
        PERFORM shop.api_draft_convert('demo','admin',oid,'','','{}');
        RAISE EXCEPTION 'Converted an unshippable bundle with components in different warehouses';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
    END;
    IF EXISTS (SELECT FROM public.reservation_item WHERE metadata->>'order' = oid)
       OR NOT EXISTS (SELECT FROM public."order" WHERE id = oid AND is_draft_order)
    THEN RAISE EXCEPTION 'Rejected bundle conversion must leave the draft and stock unchanged'; END IF;

    oid := shop.api_drafts_create('demo','admin','','','',
        '{"region_id":"reg_us","items":[{"variant_id":"variant_draft-local","quantity":1}]}')
        #>> '{draft_order,id}';
    PERFORM shop.api_draft_convert('demo','admin',oid,'','','{}');
    -- A dispatch from the default warehouse cannot spend the other site's hold.
    SELECT line_item_id INTO STRICT line_key FROM public.reservation_item
    WHERE metadata->>'order' = oid AND deleted_at IS NULL;
    BEGIN
        dispatch := shop.fulfilladmin_create('demo','admin','',jsonb_build_object(
            'order_id',oid,'location_id','loc_demo','provider_id','manual_manual',
            'items',jsonb_build_array(jsonb_build_object('id',line_key,'quantity',1))))
            #>> '{fulfillment,id}';
        PERFORM shop.fulfilladmin_transition('demo','admin',oid,dispatch,'ship','{"labels":[]}');
        RAISE EXCEPTION 'Shipment spent a reservation at another warehouse';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN NULL;
    END;
    PERFORM shop.fulfill('demo','admin',oid,'{"status":"shipped"}');
    IF NOT EXISTS (SELECT FROM public.fulfillment WHERE id = 'ful_' || oid
        AND location_id = shop.catalog_inventory_location('demo',site)) THEN
        RAISE EXCEPTION 'Dispatch must record the warehouse that supplied the reserved stock';
    END IF;

    -- The default site has a mug but no second component. The other site
    -- can supply both. Reserve the complete unit there and ship it.
    PERFORM shop.api_post_inventory_items_id_location_levels('demo','admin','mug','','',
        jsonb_build_object('location_id',site,'stocked_quantity',1));
    PERFORM shop.api_post_inventory_items_id_location_levels_location('demo','admin','draft-local',site,'','{"stocked_quantity":1}');
    oid := shop.api_drafts_create('demo','admin','','','',
        '{"region_id":"reg_us","items":[{"variant_id":"variant_mug","quantity":1}]}')
        #>> '{draft_order,id}';
    PERFORM shop.api_draft_convert('demo','admin',oid,'','','{}');
    IF (SELECT count(*) FROM public.reservation_item WHERE metadata->>'order' = oid
        AND location_id = shop.catalog_inventory_location('demo', site) AND quantity = 1) <> 2
    THEN RAISE EXCEPTION 'Expected both components at the alternative warehouse'; END IF;
    PERFORM shop.fulfill('demo','admin',oid,'{"status":"shipped"}');
    IF EXISTS (SELECT FROM public.reservation_item WHERE metadata->>'order' = oid AND deleted_at IS NULL)
        OR EXISTS (SELECT FROM public.inventory_level WHERE location_id = shop.catalog_inventory_location('demo', site)
            AND (stocked_quantity <> 0 OR reserved_quantity <> 0))
    THEN RAISE EXCEPTION 'Alternative shipment must consume both components'; END IF;

    -- Splitting two complete units across the same sites is valid.
    PERFORM shop.api_fulfillmentcfg_location_providers('demo','admin',site,'','','{"add":["manual_manual"]}');
    PERFORM shop.api_post_inventory_items_id_location_levels_location('demo','admin','mug',site,'','{"stocked_quantity":1}');
    PERFORM shop.api_post_inventory_items_id_location_levels_location('demo','admin','draft-local',site,'','{"stocked_quantity":1}');
    PERFORM shop.api_post_inventory_items_id_location_levels_location('demo','admin','draft-local','main','','{"stocked_quantity":1}');
    oid := shop.api_drafts_create('demo','admin','','','',
        '{"region_id":"reg_us","items":[{"variant_id":"variant_mug","quantity":2}]}')
        #>> '{draft_order,id}';
    PERFORM shop.api_draft_convert('demo','admin',oid,'','','{}');
    IF (SELECT count(*) FROM public.reservation_item WHERE metadata->>'order' = oid AND quantity = 1) <> 4
    THEN RAISE EXCEPTION 'Expected two complete bundles at two sites'; END IF;
    SELECT min(line_item_id) INTO line_key FROM public.reservation_item WHERE metadata->>'order' = oid;
    FOREACH outcome IN ARRAY ARRAY['loc_demo',site] LOOP
        dispatch := shop.fulfilladmin_create('demo','admin','',jsonb_build_object(
            'order_id',oid,'location_id',outcome,'provider_id','manual_manual',
            'items',jsonb_build_array(jsonb_build_object('id',line_key,'quantity',1))))
            #>> '{fulfillment,id}';
        PERFORM shop.fulfilladmin_transition('demo','admin',oid,dispatch,'ship','{"labels":[]}');
    END LOOP;
    IF EXISTS (SELECT FROM public.reservation_item WHERE metadata->>'order' = oid AND deleted_at IS NULL)
    THEN RAISE EXCEPTION 'Split shipment left active reservations'; END IF;

    -- Two mug bundles can use only the first two sites. Three tea bundles
    -- each need two mugs, one bundle per site. Taking both mug bundles at
    -- the first site leaves room for only two tea bundles, so undo that choice.
    third_site := shop.api_locations_create('demo','admin','','','','{"name":"Tea warehouse"}')
        #>> '{stock_location,id}';
    PERFORM shop.catalog_inventory_link_change('demo','variant_tea','mug',2,'create');
    FOREACH outcome IN ARRAY ARRAY['main',site] LOOP
        PERFORM shop.api_post_inventory_items_id_location_levels_location('demo','admin','mug',outcome,'','{"stocked_quantity":3}');
        PERFORM shop.api_post_inventory_items_id_location_levels_location('demo','admin','draft-local',outcome,'','{"stocked_quantity":2}');
    END LOOP;
    PERFORM shop.api_post_inventory_items_id_location_levels('demo','admin','mug','','',
        jsonb_build_object('location_id',third_site,'stocked_quantity',2));
    FOREACH outcome IN ARRAY ARRAY[site,third_site] LOOP
        PERFORM shop.api_post_inventory_items_id_location_levels('demo','admin','tea','','',
            jsonb_build_object('location_id',outcome,'stocked_quantity',1));
    END LOOP;
    oid := shop.api_drafts_create('demo','admin','','','',
        '{"region_id":"reg_us","items":[{"variant_id":"variant_mug","quantity":2},
        {"variant_id":"variant_tea","quantity":3},{"variant_id":"variant_draft-local","quantity":3,"allow_backorder":true}]}')
        #>> '{draft_order,id}';
    PERFORM shop.api_draft_convert('demo','admin',oid,'','','{}');
    IF (SELECT count(*) FROM public.reservation_item WHERE metadata->>'order' = oid
        AND inventory_item_id = 'iitem_mug' AND quantity = 2) <> 3
        OR EXISTS (SELECT FROM public.inventory_level WHERE inventory_item_id IN ('iitem_mug','iitem_draft-local')
            AND reserved_quantity <> stocked_quantity)
        OR (SELECT count(*) FROM public."order" o, jsonb_array_elements(o.metadata->'checkout_inventory') a
            WHERE o.id = oid AND a @> '{"required":1,"consumed":0,"item_id":"iitem_draft-local"}') <> 1
    THEN RAISE EXCEPTION 'Shared stock must cover all strict bundles and backorder only the last loose item'; END IF;
    PERFORM shop.fulfill('demo','admin',oid,'{"status":"cancelled"}');
    IF EXISTS (SELECT FROM public.reservation_item WHERE metadata->>'order' = oid AND deleted_at IS NULL)
    THEN RAISE EXCEPTION 'Shared stock cancellation left active reservations'; END IF;
    RAISE NOTICE 'Verified draft reservations, order edit, cancellation, split shipments and warehouse selection';
END $$;
ROLLBACK;
