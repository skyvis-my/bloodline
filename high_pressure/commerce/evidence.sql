-- Each completed cart joins exactly once to all four durable records.
DO $$
DECLARE
    n bigint;
BEGIN
    SELECT count(*) INTO n FROM hp.orders;
    IF n = 0 OR n <> (SELECT count(*) FROM hp.carts WHERE completed)
       OR n <> (SELECT count(*) FROM hp.receipts)
       OR n <> (SELECT count(*) FROM hp.audit)
       OR n <> (SELECT count(*) FROM hp.outbox)
       OR n <> (
           SELECT count(DISTINCT (c.tenant, c.id))
           FROM hp.receipts r
           JOIN hp.audit USING (tenant, subject, operation, request_key, resource, expected, semantic)
           JOIN hp.outbox x USING (tenant, subject, operation, request_key, resource, expected, semantic)
           JOIN hp.carts c ON c.tenant = r.tenant AND c.id = r.resource
           JOIN hp.orders o ON o.tenant = c.tenant AND o.cart_id = c.id
           WHERE r.operation = 'cart.complete' AND c.completed AND c.version = r.expected + 1
             AND x.event_id IS NOT NULL
       ) THEN
        RAISE EXCEPTION 'orders, completed carts and checkout evidence disagree';
    END IF;
    IF EXISTS (
        SELECT FROM hp.products p
        WHERE p.stock + COALESCE((
            SELECT sum(l.quantity) FROM hp.lines l
            JOIN hp.orders o USING (tenant, cart_id)
            WHERE l.product_id = p.id
        ), 0) <> CASE p.id WHEN 'mug' THEN 1 WHEN 'tea' THEN 1000 END
    ) THEN
        RAISE EXCEPTION 'inventory does not reconcile with orders';
    END IF;
    RAISE NOTICE '% orders reconciled with stock, receipts, audit and outbox', n;
END $$;
