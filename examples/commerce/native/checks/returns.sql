BEGIN;

-- Restart transactionally so the fixture rolls back sequence changes too.
ALTER SEQUENCE public.return_display_id_seq RESTART;
ALTER SEQUENCE public.order_change_action_ordering_seq RESTART;
ALTER SEQUENCE shop.event_seq RESTART;

INSERT INTO public.stock_location (id, name, metadata)
SELECT 'returns-proof-' || place, place, '{"tenant":"returns-proof"}'
FROM unnest(ARRAY['a', 'b', 'destination']) place;

INSERT INTO public.inventory_item (id) VALUES ('returns-proof-component');
INSERT INTO public.inventory_level (id, inventory_item_id, location_id, raw_stocked_quantity)
SELECT id, 'returns-proof-component', id, shop.raw(0)
FROM public.stock_location WHERE metadata->>'tenant' = 'returns-proof';

INSERT INTO public."order" (id, currency_code, metadata)
SELECT 'returns-proof-' || scenario, 'usd', jsonb_build_object(
    'tenant', 'returns-proof', 'status', 'delivered', 'checkout_inventory',
    jsonb_build_array(
        jsonb_build_object('line_id', 'returns-proof-line-' || scenario, 'item_id', 'returns-proof-component',
            'level_id', 'returns-proof-a', 'required', 0.5, 'consumed', 0.5),
        jsonb_build_object('line_id', 'returns-proof-line-' || scenario, 'item_id', 'returns-proof-component',
            'level_id', 'returns-proof-b', 'required', 1, 'consumed', 1)))
FROM unnest(ARRAY['original', 'mixed']) scenario;

INSERT INTO public.order_line_item (id, title, unit_price, raw_unit_price)
SELECT 'returns-proof-line-' || scenario, 'Split component', 1, shop.raw(1)
FROM unnest(ARRAY['original', 'mixed']) scenario;

INSERT INTO public.order_item (id, order_id, version, item_id, quantity, raw_quantity,
    fulfilled_quantity, shipped_quantity, delivered_quantity, return_requested_quantity,
    return_received_quantity, return_dismissed_quantity, written_off_quantity)
SELECT 'returns-proof-item-' || scenario, 'returns-proof-' || scenario, 1,
    'returns-proof-line-' || scenario, 3, shop.raw(3), 3, 3, 3, 0, 0, 0, 0
FROM unnest(ARRAY['original', 'mixed']) scenario;

SET LOCAL ROLE shop;
DO $$
DECLARE
    tenant constant text := 'returns-proof';
    scenario text;
    item jsonb;
    options jsonb;
    rid text;
    before_a numeric;
    before_b numeric;
    before_destination numeric;
    stock_a numeric;
    stock_b numeric;
    stock_destination numeric;
BEGIN
    FOREACH scenario IN ARRAY ARRAY['original', 'mixed'] LOOP
        item := jsonb_build_object('items', jsonb_build_array(
            jsonb_build_object('id', 'returns-proof-line-' || scenario, 'quantity', 1)));
        FOR step IN 1..3 LOOP
            options := jsonb_build_object('order_id', 'returns-proof-' || scenario);
            IF scenario = 'mixed' AND step = 2 THEN
                options := options || '{"location_id":"returns-proof-destination"}';
            END IF;
            SELECT stocked_quantity INTO STRICT before_a FROM public.inventory_level WHERE id = 'returns-proof-a';
            SELECT stocked_quantity INTO STRICT before_b FROM public.inventory_level WHERE id = 'returns-proof-b';
            SELECT stocked_quantity INTO STRICT before_destination
                FROM public.inventory_level WHERE id = 'returns-proof-destination';

            rid := shop.api_return_begin(tenant, 'admin', '', '', '', options)->'return'->>'id';
            PERFORM set_config('shop.expected', '1', true);
            PERFORM shop.api_return_request_items_add(tenant, 'admin', rid, '', '', item);
            PERFORM set_config('shop.expected', '2', true);
            PERFORM shop.api_return_request(tenant, 'admin', rid, '', '', '{}');
            PERFORM set_config('shop.expected', '3', true);
            PERFORM shop.api_return_receive(tenant, 'admin', rid, '', '', '{}');
            PERFORM set_config('shop.expected', '4', true);
            PERFORM shop.api_return_receive_items_add(tenant, 'admin', rid, '', '', item);
            PERFORM set_config('shop.expected', '5', true);
            PERFORM shop.api_return_confirm(tenant, 'admin', rid, '', '', '{}');

            SELECT stocked_quantity INTO STRICT stock_a FROM public.inventory_level WHERE id = 'returns-proof-a';
            SELECT stocked_quantity INTO STRICT stock_b FROM public.inventory_level WHERE id = 'returns-proof-b';
            SELECT stocked_quantity INTO STRICT stock_destination
                FROM public.inventory_level WHERE id = 'returns-proof-destination';
            IF (stock_a + stock_b + stock_destination) -
                (before_a + before_b + before_destination) <> 0.5 THEN
                RAISE EXCEPTION '% receipt % failed to conserve the component quantity', scenario, step;
            END IF;
            IF options ? 'location_id' THEN
                IF (stock_a, stock_b, stock_destination) IS DISTINCT FROM
                    (before_a, before_b, before_destination + 0.5) THEN
                    RAISE EXCEPTION 'Explicit receipt credited the wrong levels';
                END IF;
            ELSIF stock_a <= before_a OR stock_b <= before_b OR stock_destination <> before_destination THEN
                RAISE EXCEPTION 'Receipt did not credit both original levels';
            END IF;
        END LOOP;
        IF scenario = 'original' AND (stock_a, stock_b) IS DISTINCT FROM (0.5, 1::numeric) THEN
            RAISE EXCEPTION 'Original levels did not recover their exact allocations: %, %', stock_a, stock_b;
        END IF;
    END LOOP;
END $$;
ROLLBACK;
