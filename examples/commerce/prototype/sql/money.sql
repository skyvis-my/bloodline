-- Run after the capture and refund trial on the freshly seeded database.
DO $$
BEGIN
    IF (SELECT last_value FROM market.prototype_payment_attempts) <> 2 THEN
        RAISE EXCEPTION 'Expected one failed capture insert and one committed insert';
    END IF;

    IF (SELECT count(*) FROM market.payment_captures) <> 1
       OR (SELECT count(*) FROM market.refunds) <> 1 THEN
        RAISE EXCEPTION 'Expected exactly one capture and one refund in the database';
    END IF;

    IF NOT EXISTS (
        SELECT FROM critical.commands c
        JOIN market.orders o ON (o.tenant, o.id, o.subject) = (c.tenant, c.resource, c.subject)
        JOIN market.payment_collections p ON (p.tenant, p.cart_id, p.version) = (o.tenant, o.id, c.expected)
        JOIN market.current_sessions s ON (s.tenant, s.collection_id) = (p.tenant, p.id)
        JOIN market.payment_captures k ON (k.tenant, k.session_id, k.collection_id) = (s.tenant, s.id, p.id)
        JOIN market.refunds r ON (r.tenant, r.session_id, r.order_id) = (k.tenant, k.session_id, o.id)
        WHERE (c.tenant, c.subject, c.operation, c.request_key) = ('demo', 'alice', 'checkout', 'place-tea')
          AND o.currency = 'usd' AND o.quote->>'total' = '2568'
          AND p.currency = o.currency AND p.amount = 2568
          AND s.provider = 'offline'
          AND k.amount = p.amount AND k.currency = p.currency AND k.created_by = 'admin'
          AND r.amount = 568 AND r.currency = k.currency AND r.reason = 'partial'
    ) THEN
        RAISE EXCEPTION 'Expected the tea order to link to an admin capture of 2568 and a refund of 568 USD minor units';
    END IF;

    RAISE NOTICE 'Verified one attributed offline capture and one partial refund for the tea order';
END $$;
