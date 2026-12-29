-- Run on the native checkout fixture with one mug in stock.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE shop;

DO $$
DECLARE
    initial_stock public.inventory_level;
    component_stock public.inventory_level;
    edited_component_stock public.inventory_level;
    mug_stock public.inventory_level;
    placed public."order";
    edited public."order";
    checkout_line text;
    edited_line text;
    requested_edit jsonb;
    order_key text;
    cart_version integer;
BEGIN
    SELECT * INTO STRICT initial_stock FROM public.inventory_level WHERE id = 'ilevel_tea';
    SELECT * INTO STRICT mug_stock FROM public.inventory_level WHERE id = 'ilevel_mug';
    IF mug_stock.stocked_quantity - mug_stock.reserved_quantity <> 1 THEN
        RAISE EXCEPTION 'Expected one mug available for the insufficient stock edit';
    END IF;

    order_key := shop.cart_create('demo', 'alice', '', '{}') #>> '{cart,id}';
    PERFORM shop.add_line('demo', 'alice', order_key, '{"product_id":"tea","quantity":2}');
    cart_version := (shop.quote('demo', 'alice', order_key,
        '{"email":"alice@example.test","country":"us","address":"1 Main St","coupon":""}') #>> '{cart,version}')::integer;
    PERFORM shop.checkout('demo', 'alice', order_key, jsonb_build_object('version', cart_version));
    SELECT * INTO STRICT placed FROM public."order" WHERE id = order_key;
    SELECT i.item_id INTO STRICT checkout_line FROM public.order_item i
    WHERE i.order_id = order_key AND i.version = placed.version AND i.deleted_at IS NULL;

    IF (SELECT stocked_quantity FROM public.inventory_level WHERE id = initial_stock.id)
       IS DISTINCT FROM initial_stock.stocked_quantity - 2 THEN
        RAISE EXCEPTION 'Checkout must consume two tea units';
    END IF;

    -- Use different inventory for the edited order so the old allocation must be restored by ID.
    PERFORM shop.publish('demo', 'admin', '',
        '{"id":"edit-stock-component","title":"Tea component","unit_price":100,"stock":10}');
    PERFORM shop.catalog_inventory_link_change('demo', 'variant_tea', 'edit-stock-component', 2, 'create');
    PERFORM shop.catalog_inventory_link_change('demo', 'variant_tea', 'tea', NULL, 'delete');
    SELECT * INTO STRICT component_stock FROM public.inventory_level WHERE id = 'ilevel_edit-stock-component';

    PERFORM shop.api_post_order_edits('demo', 'admin', '', '', '',
        jsonb_build_object('id', 'stock-edit', 'order_id', order_key, 'requested', 'placed', 'note', ''));
    PERFORM set_config('shop.expected', '1', true);
    PERFORM shop.api_order_actions_items_item('demo', 'admin', 'stock-edit', checkout_line, '', '{"quantity":3}');
    PERFORM set_config('shop.expected', '2', true);
    PERFORM shop.api_order_actions_request('demo', 'admin', 'stock-edit', '', '', '{}');
    PERFORM set_config('shop.expected', '3', true);
    IF shop.api_order_actions_apply('demo', 'admin', 'stock-edit', '', '', '{}') #>> '{edit,status}'
       IS DISTINCT FROM 'applied' THEN
        RAISE EXCEPTION 'Expected the quantity edit to apply';
    END IF;

    SELECT * INTO STRICT edited FROM public."order" WHERE id = order_key;
    SELECT i.item_id INTO STRICT edited_line
    FROM public.order_item i
    JOIN public.order_line_item l ON l.id = i.item_id AND l.totals_id = i.id
    WHERE i.order_id = order_key AND i.version = edited.version AND i.deleted_at IS NULL
      AND l.variant_id = 'variant_tea' AND l.deleted_at IS NULL
      AND i.quantity = 3 AND i.raw_quantity = shop.raw(3);
    IF edited.version <> placed.version + 1 OR edited_line = checkout_line
       OR edited.metadata->'checkout_inventory' IS DISTINCT FROM jsonb_build_array(jsonb_build_object(
           'line_id', edited_line, 'item_id', component_stock.inventory_item_id,
           'level_id', component_stock.id, 'location_id', component_stock.location_id,
           'required', 6, 'consumed', 6)) THEN
        RAISE EXCEPTION 'Applied edit must record the new order line and its six-component allocation';
    END IF;
    SELECT * INTO STRICT edited_component_stock FROM public.inventory_level WHERE id = component_stock.id;
    IF edited_component_stock.stocked_quantity <> component_stock.stocked_quantity - 6
       OR edited_component_stock.raw_stocked_quantity IS DISTINCT FROM shop.raw(component_stock.stocked_quantity - 6)
       OR edited_component_stock.reserved_quantity <> component_stock.reserved_quantity
       OR NOT EXISTS (
           SELECT FROM public.inventory_level l WHERE l.id = initial_stock.id
             AND l.stocked_quantity = initial_stock.stocked_quantity
             AND l.raw_stocked_quantity = initial_stock.raw_stocked_quantity
             AND l.reserved_quantity = initial_stock.reserved_quantity
       ) THEN
        RAISE EXCEPTION 'Applied edit must restore the original stock and consume six of the new component';
    END IF;

    PERFORM shop.api_post_order_edits('demo', 'admin', '', '', '',
        jsonb_build_object('id', 'stock-shortage', 'order_id', order_key, 'requested', 'placed', 'note', ''));
    PERFORM set_config('shop.expected', '1', true);
    PERFORM shop.api_order_actions_items_add('demo', 'admin', 'stock-shortage', '', '',
        '{"items":[{"product_id":"mug","quantity":2}]}');
    PERFORM set_config('shop.expected', '2', true);
    requested_edit := shop.api_order_actions_request('demo', 'admin', 'stock-shortage', '', '', '{}');
    PERFORM set_config('shop.expected', '3', true);
    BEGIN
        PERFORM shop.api_order_actions_apply('demo', 'admin', 'stock-shortage', '', '', '{}');
        RAISE EXCEPTION 'Expected the edit to fail for insufficient mug stock';
    EXCEPTION WHEN SQLSTATE 'BC409' THEN
        NULL;
    END;

    IF (SELECT o FROM public."order" o WHERE id = order_key) IS DISTINCT FROM edited
       OR shop.api_get_order_edits_one('demo', 'admin', 'stock-shortage', '', '', '{}')
          IS DISTINCT FROM requested_edit
       OR EXISTS (SELECT FROM public.order_item WHERE order_id = order_key AND version > edited.version)
       OR (SELECT l FROM public.inventory_level l WHERE l.id = mug_stock.id) IS DISTINCT FROM mug_stock
       OR (SELECT l FROM public.inventory_level l WHERE l.id = component_stock.id)
          IS DISTINCT FROM edited_component_stock THEN
        RAISE EXCEPTION 'Refused edit must preserve the order, edit request, and stock levels';
    END IF;

    IF shop.fulfill('demo', 'admin', order_key, '{"status":"cancelled"}') #>> '{order,status}'
       IS DISTINCT FROM 'cancelled' THEN
        RAISE EXCEPTION 'Expected the edited order to cancel';
    END IF;
    IF NOT EXISTS (
        SELECT FROM public.inventory_level l WHERE l.id = component_stock.id
          AND l.stocked_quantity = component_stock.stocked_quantity
          AND l.raw_stocked_quantity = component_stock.raw_stocked_quantity
          AND l.reserved_quantity = component_stock.reserved_quantity
    ) OR NOT EXISTS (
        SELECT FROM public.inventory_level l WHERE l.id = initial_stock.id
          AND l.stocked_quantity = initial_stock.stocked_quantity
          AND l.raw_stocked_quantity = initial_stock.raw_stocked_quantity
          AND l.reserved_quantity = initial_stock.reserved_quantity
    ) THEN
        RAISE EXCEPTION 'Cancellation must restore the component without increasing original tea stock';
    END IF;

    RAISE NOTICE 'Verified order edit allocation, insufficient stock rollback, and cancellation';
END $$;

ROLLBACK;
