-- Run after the paired checkout trials on the freshly seeded database.
-- Order and quote amounts are stored in minor units.
DO $$
DECLARE
    order_count bigint;
    tea_count bigint;
    mug_count bigint;
BEGIN
    SELECT count(*),
           count(*) FILTER (WHERE o.items =
               '[{"product_id":"tea","title":"Tea","quantity":2,"unit_price":1200}]'::jsonb
               AND o.quote = '{"subtotal":2400,"discount":240,"tax":108,"shipping":300,"total":2568,"currency":"usd","delivery":"ground"}'::jsonb
               AND o.details = '{"email":"alice@example.test","country":"us","address":"1 Main St","coupon":"SAVE10"}'::jsonb),
           count(*) FILTER (WHERE o.items =
               '[{"product_id":"mug","title":"Mug","quantity":1,"unit_price":800}]'::jsonb
               AND o.quote = '{"subtotal":800,"discount":0,"tax":40,"shipping":300,"total":1140,"currency":"usd","delivery":"ground"}'::jsonb
               AND o.details = '{"email":"alice@example.test","country":"us","address":"1 Main St","coupon":""}'::jsonb)
    INTO order_count, tea_count, mug_count
    FROM market.orders o
    WHERE o.tenant = 'demo' AND o.subject = 'alice'
      AND o.payment = 'pending' AND o.currency = 'usd';

    IF order_count <> 3 OR tea_count <> 2 OR mug_count <> 1
       OR (SELECT count(*) FROM market.orders) <> 3 THEN
        RAISE EXCEPTION 'Expected 3 USD orders (2 Tea, 1 Mug), found % matching orders (% Tea, % Mug)',
            order_count, tea_count, mug_count;
    END IF;
END;
$$;
