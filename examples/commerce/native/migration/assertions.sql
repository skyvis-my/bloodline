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
          AND i.quantity=2 AND i.title='Historical miso'
    ) OR NOT EXISTS (
        SELECT FROM public.order_line_item l
        JOIN public.order_line_item_adjustment a ON a.item_id=l.id
        JOIN public.order_line_item_tax_line t ON t.item_id=l.id
        WHERE l.title='Historical miso' AND a.amount=2.4 AND t.rate=5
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
        WHERE source_tables->'outbox'->>'rows'='3'
          AND reconciliation->'net settlement cents'->'target'='2000'::jsonb
    ) THEN
        RAISE EXCEPTION 'Audit does not include source history and reconciled settlement';
    END IF;
END $$;

SET ROLE shop;
DO $$
DECLARE
    ordered text;
    open_cart text;
    customer text;
    session_response text;
    order_id constant text := 'cart_11111111111111111111111111111111';
    cart_id constant text := 'cart_22222222222222222222222222222222';
BEGIN
    ordered := shop.request('demo','legacybuyer',order_id,'order_get','{}','',false);
    IF ordered::jsonb#>>'{order,items,0,title}' IS DISTINCT FROM 'Historical miso'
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
       OR shop.request('second','legacybuyer',cart_id,'checkout','{"version":3}','','false')<>'412' THEN
        RAISE EXCEPTION 'Open cart quote was not invalidated or tenant catalog mapping differs';
    END IF;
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
