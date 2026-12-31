DO $$
DECLARE
    totals jsonb;
BEGIN
    SELECT s.totals INTO STRICT totals FROM public.order_summary s
    WHERE s.order_id='cart_11111111111111111111111111111111';
    IF (totals->>'current_order_total')::numeric IS DISTINCT FROM 25.68
       OR (totals->>'transaction_total')::numeric IS DISTINCT FROM 20
       OR (totals->>'pending_difference')::numeric IS DISTINCT FROM 5.68 THEN
        RAISE EXCEPTION 'Order settlement totals differ';
    END IF;

    IF NOT EXISTS (
        SELECT FROM public.order_fulfillment l
        JOIN public.fulfillment f ON f.id=l.fulfillment_id
        JOIN public.fulfillment_item i ON i.fulfillment_id=f.id
        WHERE l.order_id='cart_11111111111111111111111111111111'
          AND f.shipped_at='2026-10-04T00:00:00Z' AND f.delivered_at='2026-10-05T00:00:00Z'
          AND i.quantity=1.5 AND i.title='Historical miso' AND i.inventory_item_id='iitem_miso'
    ) OR NOT EXISTS (
        SELECT FROM public.fulfillment_item i
        WHERE i.fulfillment_id='ful_cart_11111111111111111111111111111111'
          AND i.title='Historical standard miso' AND i.inventory_item_id='iitem_miso'
          AND i.quantity=1
    ) OR NOT EXISTS (
        SELECT FROM public.order_line_item l
        JOIN public.order_line_item_adjustment a ON a.item_id=l.id
        JOIN public.order_line_item_tax_line t ON t.item_id=l.id
        WHERE l.title='Historical miso' AND a.amount=1.67 AND t.rate=5
    ) OR NOT EXISTS (
        SELECT FROM public.order_line_item l
        JOIN public.order_line_item_adjustment a ON a.item_id=l.id
        WHERE l.title='Historical standard miso' AND a.amount=0.73
    ) OR NOT EXISTS (
        SELECT FROM public.product_category child
        JOIN public.product_category parent ON child.parent_category_id=parent.id
        JOIN public.product_category_product link ON link.product_category_id=child.id
        WHERE parent.id='pantry-shelf' AND child.id='fermented' AND link.product_id='miso'
          AND child.mpath='pantry-shelf.fermented'
    ) THEN
        RAISE EXCEPTION 'Imported fulfillment, charges or taxonomy links differ';
    END IF;

    IF EXISTS (SELECT FROM critical.tasks) OR EXISTS (SELECT FROM public.notification)
       OR EXISTS (SELECT FROM critical.commands) THEN
        RAISE EXCEPTION 'Import created runtime work or synthetic receipts';
    END IF;
    IF has_schema_privilege('shop','commerce_import','USAGE')
       OR has_schema_privilege('shop_worker','commerce_import','USAGE') THEN
        RAISE EXCEPTION 'A runtime role can access migration audit tables';
    END IF;
    IF NOT EXISTS (
        SELECT FROM commerce_import.run
        WHERE source_tables->'outbox'->>'rows'='4'
          AND source_tables->'checkout_holds'->>'rows'='1'
          AND reconciliation->'net settlement cents'->'target'='2000'::jsonb
          AND reconciliation->'warehouse available units'->'target'='14.125'::jsonb
          AND reconciliation->'historical warehouse units'->'target'='3'::jsonb
          AND reconciliation->'order discount cents'->'target'='240'::jsonb
          AND reconciliation->'order recorded line savings cents'->'target'='100'::jsonb
          AND reconciliation->'coupon rules'->'target'='2'::jsonb
          AND reconciliation->'variant supplemental cents'->'target'='2760'::jsonb
          AND reconciliation->'sale price cents'->'target'='900'::jsonb
    ) THEN
        RAISE EXCEPTION 'Audit does not include source history and reconciled settlement';
    END IF;
    IF (SELECT count(*) FROM commerce_import.warehouse_allocations) <> 3 OR NOT EXISTS (
        SELECT FROM commerce_import.warehouse_allocations
        WHERE tenant='demo' AND line_id='item_order' AND stock_level_id='shelf-miso'
          AND quantity=1 AND source='operator evidence' AND evidence_ref='warehouse-ledger:demo-east'
    ) OR NOT EXISTS (
        SELECT FROM commerce_import.warehouse_allocations
        WHERE tenant='demo' AND line_id='item_order' AND stock_level_id='west-miso'
          AND quantity=0.5 AND source='operator evidence' AND evidence_ref='warehouse-ledger:demo-west'
    ) OR NOT EXISTS (
        SELECT FROM commerce_import.warehouse_allocations
        WHERE tenant='second' AND line_id='item_held' AND quantity=1.5
          AND source='checkout_holds' AND evidence_ref='res_held'
    ) THEN
        RAISE EXCEPTION 'Historical allocation evidence differs from the source records';
    END IF;
    IF (SELECT count(*) FROM commerce_import.inventory_requirements) <> 1 OR NOT EXISTS (
        SELECT FROM commerce_import.inventory_requirements
        WHERE tenant='demo' AND line_id='item_order' AND inventory_source='warehouse'
          AND inventory_item_id='miso' AND units_per_item=1.5 AND evidence_ref='checkout-assembly:demo'
    ) THEN
        RAISE EXCEPTION 'Purchase-time requirement evidence differs from the reviewed records';
    END IF;
    IF NOT EXISTS (
        SELECT FROM commerce_import.id_map m
        JOIN public.product_variant_inventory_item i ON i.variant_id=m.target_id
        WHERE m.source_table='variants' AND m.tenant='demo' AND m.source_id='miso-small'
          AND i.inventory_item_id='iitem_miso' AND i.required_quantity=1
    ) OR EXISTS (
        SELECT FROM commerce_import.warehouse_allocations a
        JOIN commerce_import.id_map m ON m.source_table='stock_levels' AND m.tenant=a.tenant AND m.source_id=a.stock_level_id
        JOIN public."order" o ON o.id=a.order_id
        LEFT JOIN LATERAL shop.order_stock(o) s
          ON s.line_id='line_' || shop.pid(a.tenant,a.line_id) AND s.level_id=m.target_id
        WHERE a.tenant='demo' AND s.consumed IS DISTINCT FROM a.quantity
    ) OR EXISTS (
        SELECT FROM public."order" o CROSS JOIN LATERAL shop.order_stock(o) s
        WHERE o.id='cart_11111111111111111111111111111111'
          AND s.line_id='line_' || shop.pid('demo','item_order') AND s.level_id='ilevel_miso'
    ) THEN
        RAISE EXCEPTION 'The current catalog fallback changed the historical warehouse allocation';
    END IF;
    IF NOT EXISTS (
        SELECT FROM commerce_import.id_map m
        JOIN public.order_line_item i ON i.variant_id=m.target_id
        WHERE m.source_table='variants' AND m.tenant='demo' AND m.source_id='miso-small'
          AND i.variant_title='Historical small jar' AND i.variant_sku='MISO-S'
          AND i.unit_price=12 AND i.metadata='{"note":"wrapped"}'
    ) THEN
        RAISE EXCEPTION 'Historical variant line differs from the source snapshot';
    END IF;
END $$;

SET ROLE shop;
DO $$
DECLARE
    ordered text;
    open_cart text;
    customer text;
    session_response text;
    level_response jsonb;
    variant_response jsonb;
    quoted jsonb;
    checkout_variant text;
    inventory jsonb;
    order_id constant text := 'cart_11111111111111111111111111111111';
    cart_id constant text := 'cart_22222222222222222222222222222222';
    held_id constant text := 'cart_33333333333333333333333333333333';
BEGIN
    ordered := shop.request('demo','legacybuyer',order_id,'order_get','{}','',false);
    IF ordered::jsonb @> '{"order":{"items":[
            {"title":"Historical miso","variant_title":"Historical small jar"},
            {"title":"Historical standard miso"}]}}' IS NOT TRUE
       OR ordered::jsonb#>>'{order,status}' IS DISTINCT FROM 'delivered'
       OR shop.request('second','legacybuyer',order_id,'order_get','{}','',false) <> '404'
       OR shop.request('demo','other',order_id,'order_get','{}','',false) <> '404' THEN
        RAISE EXCEPTION 'Order read or tenant and actor isolation differs';
    END IF;
    IF shop.enter_scope('second','legacybuyer','',cart_id)<>'ok' THEN
        RAISE EXCEPTION 'Imported open cart is inaccessible';
    END IF;
    open_cart := shop.request('second','legacybuyer',cart_id,'cart_get','{}','',false);
    IF open_cart::jsonb#>'{cart,version}' IS DISTINCT FROM '4'::jsonb
       OR open_cart::jsonb#>'{cart,quote}' IS DISTINCT FROM 'null'::jsonb
       OR open_cart::jsonb#>>'{cart,items,0,title}' IS DISTINCT FROM 'White miso'
       OR open_cart::jsonb#>>'{cart,items,0,variant_title}' IS DISTINCT FROM 'White miso small jar'
       OR open_cart::jsonb#>'{cart,items,0,unit_price}' IS DISTINCT FROM '1100'::jsonb
       OR shop.request('second','legacybuyer',cart_id,'checkout','{"version":3}','','false')<>'412' THEN
        RAISE EXCEPTION 'Open cart quote was not invalidated or tenant catalog mapping differs';
    END IF;
    checkout_variant := open_cart::jsonb#>>'{cart,items,0,variant_id}';
    variant_response := shop.request('second','legacybuyer',checkout_variant,'variant_get','{}','',false)::jsonb;
    IF variant_response#>>'{variant,title}' IS DISTINCT FROM 'White miso small jar'
       OR variant_response#>'{variant,inventory_quantity}' IS DISTINCT FROM '10'::jsonb
       OR shop.request('second','legacybuyer','miso','variants','{}','',false)::jsonb
            @> '{"variants":[{"options":{"size":"small"}}]}' IS NOT TRUE
       OR shop.request('demo','legacybuyer',checkout_variant,'variant_get','{}','',false) <> '404' THEN
        RAISE EXCEPTION 'Imported variant is inaccessible or crosses tenant scope';
    END IF;

    BEGIN
        quoted := shop.request('second','legacybuyer',cart_id,'quote',
        '{"email":"legacybuyer@example.test","country":"us","address":"2 Example Street","coupon":"SPRING"}','',false)::jsonb;
        IF quoted#>'{cart,quote,subtotal}' IS DISTINCT FROM '1800'::jsonb
           OR quoted#>'{cart,quote,discount}' IS DISTINCT FROM '120'::jsonb
           OR shop.api_pricerules_get('demo','admin','SPRING','','','{}')#>'{price_rule,active}'
                IS DISTINCT FROM 'false'::jsonb THEN
            RAISE EXCEPTION 'Imported sale tier or tenant coupon differs from the source';
        END IF;
        inventory := shop.allocate_cart_stock('second',cart_id,NULL);
        IF inventory @> '[{"item_id":"iitem_second:miso","level_id":"ilevel_second:miso",
            "required":3,"consumed":3}]' IS NOT TRUE THEN
            RAISE EXCEPTION 'Imported component links or checkout stock allocation differ: %', inventory;
        END IF;
        RAISE SQLSTATE 'BM001';
    EXCEPTION WHEN SQLSTATE 'BM001' THEN
        NULL;
    END;

    level_response := shop.admin_request('demo','admin',301,'shelf-miso','','','','[]','','')::jsonb;
    IF level_response#>'{stock_level,available}' IS DISTINCT FROM '4.125'::jsonb
       OR level_response#>'{stock_level,location}' IS DISTINCT FROM '"east"'::jsonb THEN
        RAISE EXCEPTION 'Imported fractional warehouse stock differs: %', level_response;
    END IF;

    BEGIN
        PERFORM shop.fulfill('second','admin',held_id,'{"status":"cancelled"}');
        level_response := shop.admin_request('second','admin',301,'shelf-miso','','','','[]','','')::jsonb;
        IF level_response#>'{stock_level,available}' IS DISTINCT FROM '8.5'::jsonb
           OR level_response#>'{stock_level,reserved}' IS DISTINCT FROM '0'::jsonb THEN
            RAISE EXCEPTION 'Cancellation did not restore the original warehouse allocation: %', level_response;
        END IF;
        RAISE SQLSTATE 'BM001';
    EXCEPTION WHEN SQLSTATE 'BM001' THEN
        NULL;
    END;

    customer := shop.request('demo','legacybuyer','','customer_get','{}','',false);
    IF customer::jsonb#>>'{customer,addresses,0,name}' IS DISTINCT FROM 'Legacy Buyer'
       OR customer::jsonb#>>'{customer,metadata,tier}' IS DISTINCT FROM 'one' THEN
        RAISE EXCEPTION 'Imported customer or address differs';
    END IF;
    session_response := shop.request('demo','legacybuyer',
        'paysess_11111111111111111111111111111111','capture','{}','',true);
    IF session_response::jsonb#>'{payment_session,captures,0,amount}' IS DISTINCT FROM '2568'::jsonb
       OR session_response::jsonb#>'{payment_session,refunds,0,amount}' IS DISTINCT FROM '568'::jsonb THEN
        RAISE EXCEPTION 'Retry would repeat historical capture or lost its refund';
    END IF;
END $$;
RESET ROLE;
