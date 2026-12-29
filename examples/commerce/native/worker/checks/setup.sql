BEGIN;
SET LOCAL ROLE shop;
SELECT shop.event('worker-demo','admin','rollback-proof','order.placed');
ROLLBACK;
DO $$
BEGIN
    IF EXISTS (SELECT FROM critical.tasks WHERE tenant='worker-demo')
       OR has_any_column_privilege('shop_worker','critical.tasks','SELECT,UPDATE,INSERT')
       OR has_any_column_privilege('shop_worker','public.notification','SELECT,UPDATE,INSERT')
       OR has_function_privilege('shop','critical.take_task(text,text,integer)','EXECUTE')
       OR has_function_privilege('shop','critical.dispatch_notification(text,uuid,uuid)','EXECUTE')
       OR has_function_privilege('shop_worker','critical.consume_once(text,text,text,jsonb)','EXECUTE')
       THEN RAISE EXCEPTION 'Worker ownership or transactional dispatch failed'; END IF;
END $$;
BEGIN;
INSERT INTO public."order" (id,email,currency_code,metadata)
VALUES ('worker-proof','buyer@example.invalid','usd','{"tenant":"worker-demo","subject":"buyer"}');
SET LOCAL ROLE shop;
SELECT shop.event('worker-demo','buyer','worker-proof','order.placed');
SELECT shop.event('worker-demo','admin','tea','inventory.restocked');
COMMIT;
