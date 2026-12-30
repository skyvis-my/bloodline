-- Only the upstream module fixture can choose a line ID. Keep it outside HTTP.
DO $$
BEGIN
    PERFORM shop.publish('demo','admin','','{"id":"prod_test","title":"Test item","unit_price":2000,"stock":1}');
END $$;
SELECT shop.cart_create('demo','alice','',
    '{"currency_code":"usd","items":[{"variant_id":"variant_prod_test","quantity":1}]}')#>>'{cart,id}' AS cart_key \gset
UPDATE public.cart_line_item SET id = 'item-concurrent'
WHERE cart_id = :'cart_key' AND product_id = 'prod_test' RETURNING cart_id;
