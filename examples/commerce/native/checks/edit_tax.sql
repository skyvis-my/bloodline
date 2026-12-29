-- Run against the seeded native schema after removing checkout fault injection.
\set ON_ERROR_STOP on
BEGIN;
SET LOCAL ROLE shop;

DO $$
DECLARE
    fixture_order_id text;
    cart_version bigint;
    applied_quote jsonb;
    summary_total numeric;
    line_taxes jsonb;
BEGIN
    PERFORM shop.api_post_tax_rates('demo', 'admin', '', '', '',
        '{"id":"edit-tax-standard","name":"Edit standard tax","code":"standard","country":"us","rate":825}');
    PERFORM shop.api_post_tax_rates('demo', 'admin', '', '', '',
        '{"id":"edit-tax-tea","name":"Edit tea tax","code":"tea","country":"us","rate":1250}');
    PERFORM shop.api_taxrules_post_tax_rates_id_rules('demo', 'admin', 'edit-tax-tea', '', '',
        '{"reference":"product","reference_id":"tea"}');

    fixture_order_id := shop.cart_create('demo', 'alice', '', '{}') #>> '{cart,id}';
    PERFORM shop.add_line('demo', 'alice', fixture_order_id, '{"product_id":"tea","quantity":2}');
    PERFORM shop.add_line('demo', 'alice', fixture_order_id, '{"product_id":"mug","quantity":1}');
    cart_version := (shop.quote('demo', 'alice', fixture_order_id,
        '{"email":"alice@example.test","country":"us","address":"1 Main St","coupon":""}')
        #>> '{cart,version}')::bigint;
    PERFORM shop.checkout('demo', 'alice', fixture_order_id, jsonb_build_object('version', cart_version));

    PERFORM shop.api_post_order_edits('demo', 'admin', '', '', '',
        jsonb_build_object('id', 'edit-tax-regression', 'order_id', fixture_order_id,
            'requested', 'placed', 'note', 'Change tea quantity'));
    PERFORM set_config('shop.expected', '1', true);
    PERFORM shop.api_order_actions_items_item('demo', 'admin', 'edit-tax-regression', 'tea', '', '{"quantity":3}');
    PERFORM set_config('shop.expected', '2', true);
    PERFORM shop.api_order_actions_request('demo', 'admin', 'edit-tax-regression', '', '', '{}');
    PERFORM set_config('shop.expected', '3', true);
    PERFORM shop.api_order_actions_apply('demo', 'admin', 'edit-tax-regression', '', '', '{}');

    SELECT o.metadata->'quote', (s.totals->>'current_order_total')::numeric
    INTO STRICT applied_quote, summary_total
    FROM public."order" o
    JOIN public.order_summary s ON s.order_id = o.id AND s.version = o.version AND s.deleted_at IS NULL
    WHERE o.id = fixture_order_id AND o.version = 2;

    -- Three $12 teas at 12.5%, one $8 mug at 8.25%, and free shipping.
    IF (applied_quote @> '{"subtotal":4400,"discount":0,"tax":516,"shipping":0,"total":4916}'::jsonb
        AND summary_total = 49.16) IS NOT TRUE THEN
        RAISE EXCEPTION 'Unexpected edited order quote % or summary total %', applied_quote, summary_total;
    END IF;

    -- The runtime role writes tax lines. The database owner inspects them.
    RESET ROLE;
    SELECT jsonb_agg(jsonb_build_object('product', l.product_id, 'rate', tax.rate, 'data', tax.data)
                     ORDER BY l.product_id COLLATE "C")
    INTO line_taxes
    FROM public.order_item i
    JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
    LEFT JOIN public.order_line_item_tax_line tax ON tax.item_id = l.id AND tax.deleted_at IS NULL
    WHERE i.order_id = fixture_order_id AND i.version = 2 AND i.deleted_at IS NULL;

    IF line_taxes IS DISTINCT FROM '[
        {"product":"mug","rate":8.25,"data":{"id":"edit-tax-standard","rate":825,"amount":66}},
        {"product":"tea","rate":12.5,"data":{"id":"edit-tax-tea","rate":1250,"amount":450}}
    ]'::jsonb THEN
        RAISE EXCEPTION 'Unexpected edited order line taxes %', line_taxes;
    END IF;
END $$;

ROLLBACK;
