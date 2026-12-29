-- Run after the order dispatch trial on the freshly seeded database.
DO $$
DECLARE
    expected record;
    dispatch_order_id text;
BEGIN
    FOR expected IN
        SELECT * FROM (VALUES
            ('place-tea', NULL, 'delivered',
                ARRAY['order.delivered:admin', 'order.placed:alice', 'order.shipped:admin'],
                ARRAY['order.placed', 'order.shipped', 'order.delivered']),
            ('recover-tea', NULL, 'placed',
                ARRAY['order.placed:alice'], ARRAY['order.placed']),
            ('last-a', 'last-b', 'cancelled',
                ARRAY['order.cancelled:admin', 'order.placed:alice'],
                ARRAY['order.placed', 'order.cancelled'])
        ) AS cases(request_key, alternate_key, status, audit_entries, outbox_entries)
    LOOP
        -- The last mug can go to either contender.
        SELECT r.cart_id INTO STRICT dispatch_order_id FROM market.receipts r
        WHERE r.tenant = 'demo' AND r.subject = 'alice'
          AND r.request_key IN (expected.request_key, expected.alternate_key);

        IF NOT EXISTS (
            SELECT FROM market.orders o
            WHERE o.tenant = 'demo' AND o.id = dispatch_order_id AND o.subject = 'alice'
              AND o.status = expected.status
        ) THEN
            RAISE EXCEPTION 'Order % did not reach status %', dispatch_order_id, expected.status;
        END IF;

        IF (SELECT array_agg(a.action || ':' || a.subject ORDER BY a.action)
            FROM market.audit a WHERE a.tenant = 'demo' AND a.order_id = dispatch_order_id)
           IS DISTINCT FROM expected.audit_entries
           OR (SELECT array_agg(o.kind ORDER BY o.seq)
               FROM market.outbox o WHERE o.tenant = 'demo' AND o.order_id = dispatch_order_id)
           IS DISTINCT FROM expected.outbox_entries
        THEN
            RAISE EXCEPTION 'Unexpected audit or outbox entries for order %', dispatch_order_id;
        END IF;
    END LOOP;

    IF (SELECT count(*) FROM market.audit) <> 6 OR (SELECT count(*) FROM market.outbox) <> 6 THEN
        RAISE EXCEPTION 'Expected 3 placement and 3 dispatch entries in each ledger';
    END IF;
    IF (SELECT stock FROM market.products WHERE tenant = 'demo' AND id = 'mug') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Cancelling the winning order did not restore exactly one mug';
    END IF;

    RAISE NOTICE 'Verified tea delivery, mug cancellation and matching audit and outbox records';
END $$;
