BEGIN;
INSERT INTO public."order" (id,email,currency_code,metadata)
VALUES ('resend-order','buyer@example.invalid','usd','{"tenant":"resend-proof","subject":"buyer"}'),
       ('resend-handle',NULL,'usd','{"tenant":"resend-proof","subject":"buyer"}');
INSERT INTO public.notification (id,"to",channel,template,trigger_type,resource_id,idempotency_key,data)
VALUES ('resend-expired','buyer@example.invalid','email','order-email','order.placed','resend-order','dispatch:expired','{"tenant":"resend-proof"}');
INSERT INTO critical.notification_delivery(notice_id,channel,attempts,first_attempt_at)
VALUES ('resend-expired','email',1,clock_timestamp()-interval '25 hours');
SET LOCAL ROLE shop;
SELECT shop.event('resend-proof','buyer','resend-order','order.placed');
SELECT shop.event('resend-proof','buyer','resend-handle','order.placed');
COMMIT;
