BEGIN;
-- Put earlier synthetic deliveries beyond the duration of this wire check.
UPDATE critical.notification_delivery SET available_at=clock_timestamp()+interval '1 day'
    WHERE available_at IS NOT NULL;
INSERT INTO public."order" (id,email,currency_code,metadata)
VALUES ('provider-email','buyer@example.invalid','usd','{"tenant":"provider-proof","subject":"buyer"}');
SET LOCAL ROLE shop;
SELECT shop.event('provider-proof','buyer','provider-email','order.placed');
SELECT shop.event('provider-proof','admin','ok','inventory.restocked');
SELECT shop.event('provider-proof','admin','decline','inventory.restocked');
SELECT shop.event('provider-proof','admin','retry','inventory.restocked');
RESET ROLE;
-- Submit the retry last so normal polling can drain the queue before its backoff ends.
UPDATE critical.tasks SET available_at=clock_timestamp()-interval '1 minute'
    WHERE tenant='provider-proof' AND payload->>'order_id'<>'retry';
COMMIT;
