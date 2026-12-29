-- A partial delivery must not complete PlaceOrder. Repeated shipment updates
-- for a single parcel must not count as additional dispatches.
BEGIN;
SET LOCAL ROLE shop;
DO $$
DECLARE
    oid text;
    version jsonb;
    dispatch text;
BEGIN
    oid := shop.cart_create('demo', 'dispatch-test', '', '{}') #>> '{cart,id}';
    PERFORM set_config('shop.dispatch_test_order', oid, true);
    PERFORM shop.add_line('demo', 'dispatch-test', oid, '{"product_id":"tea","quantity":2}');
    version := shop.quote('demo', 'dispatch-test', oid,
        '{"email":"dispatch@example.test","country":"us","address":"1 Main St","coupon":""}') #> '{cart,version}';
    PERFORM shop.checkout('demo', 'dispatch-test', oid, jsonb_build_object('version', version));
    FOR parcel IN 1..2 LOOP
        dispatch := shop.fulfilladmin_create('demo', 'admin', '',
            jsonb_build_object('order_id', oid, 'location_id', 'loc_demo', 'provider_id', 'manual_manual',
                'items', '[{"id":"tea","quantity":1}]'::jsonb)) #>> '{fulfillment,id}';
        PERFORM shop.fulfilladmin_transition('demo', 'admin', oid, dispatch, 'ship', '{"labels":[]}');
        PERFORM shop.fulfilladmin_transition('demo', 'admin', oid, dispatch, 'ship', '{"labels":[]}');
        PERFORM shop.fulfilladmin_transition('demo', 'admin', oid, dispatch, 'deliver', '{}');
    END LOOP;
END $$;
RESET ROLE;

DO $$
DECLARE
    run place_order.execution;
    outcomes text[];
BEGIN
    SELECT * INTO STRICT run FROM place_order.execution
    WHERE tenant = 'demo' AND cart_id = current_setting('shop.dispatch_test_order');
    SELECT array_agg(outcome ORDER BY revision) INTO outcomes
    FROM place_order.transition WHERE execution_id = run.id AND step = 'fulfillment';
    IF run.state <> 'completed' OR outcomes IS DISTINCT FROM ARRAY['created','created','confirmed'] THEN
        RAISE EXCEPTION 'Unexpected split delivery state % with outcomes %', run.state, outcomes;
    END IF;
END $$;
ROLLBACK;
