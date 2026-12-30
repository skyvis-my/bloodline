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
    RAISE NOTICE 'Verified draft reservations, order edit, cancellation, split shipments and warehouse selection';
END $$;
ROLLBACK;
