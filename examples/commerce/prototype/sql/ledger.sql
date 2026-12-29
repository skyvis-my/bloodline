-- Run after the checkout study against its freshly seeded database.
DO $$
DECLARE
    checkout record;
BEGIN
    IF (SELECT last_value FROM market.prototype_checkout_attempts) <> 4 THEN
        RAISE EXCEPTION 'Expected one failed outbox insert and three committed inserts';
    END IF;
    IF (SELECT count(*) FROM critical.commands WHERE operation = 'checkout') <> 3
       OR NOT EXISTS (
           SELECT FROM critical.commands
           WHERE operation = 'checkout' AND tenant = 'demo' AND subject = 'alice' AND expected = 3
           HAVING count(DISTINCT resource) = 3
              AND count(*) FILTER (WHERE request_key = 'recover-tea') = 1
              AND count(*) FILTER (WHERE request_key = 'place-tea') = 1
              AND count(*) FILTER (WHERE request_key IN ('last-a', 'last-b')) = 1
       )
    THEN
        RAISE EXCEPTION 'Expected three checkout commands for distinct demo/alice carts at version 3';
    END IF;

    IF (SELECT count(*) FROM market.orders) <> 3
       OR (SELECT count(*) FROM market.carts WHERE completed) <> 3
       OR (SELECT count(*) FROM market.receipts) <> 3
       OR (SELECT count(*) FROM critical.journal WHERE operation = 'checkout') <> 3
       OR (SELECT count(*) FROM critical.evidence e
           JOIN critical.commands c USING (command_id) WHERE c.operation = 'checkout') <> 3
    THEN
        RAISE EXCEPTION 'Unexpected checkout or fulfillment ledger counts';
    END IF;

    FOR checkout IN
        SELECT command_id, tenant, subject, operation, request_key, resource, expected
        FROM critical.commands WHERE operation = 'checkout'
    LOOP
        IF NOT EXISTS (
            SELECT FROM market.orders o
            JOIN market.carts c ON (c.tenant, c.id, c.subject) = (o.tenant, o.id, o.subject)
            WHERE (o.tenant, o.id, o.subject) = (checkout.tenant, checkout.resource, checkout.subject)
              AND c.completed AND c.version = checkout.expected + 1
              AND o.quote = c.quote AND o.details = c.details
              AND o.currency = c.quote->>'currency'
        ) OR NOT EXISTS (
            SELECT FROM market.receipts r
            WHERE (r.tenant, r.subject, r.request_key, r.cart_id, r.expected) =
                (checkout.tenant, checkout.subject, checkout.request_key, checkout.resource, checkout.expected)
        )
        THEN
            RAISE EXCEPTION 'Order, completed cart or receipt mismatch for checkout %', checkout.request_key;
        END IF;

        IF NOT EXISTS (
            SELECT FROM critical.journal j
            WHERE (j.command_id, j.tenant, j.subject, j.operation, j.resource) =
                (checkout.command_id, checkout.tenant, checkout.subject, checkout.operation, checkout.resource)
        ) OR NOT EXISTS (
            SELECT FROM critical.evidence e
            WHERE (e.command_id, e.tenant, e.actor) = (checkout.command_id, checkout.tenant, checkout.subject)
              AND e.field = 'completed' AND e.before_value = 'false'::jsonb AND e.after_value = 'true'::jsonb
              AND e.reason = 'checkout' AND e.correlation = 'command-' || checkout.command_id
        )
        THEN
            RAISE EXCEPTION 'Journal or completion evidence mismatch for checkout %', checkout.request_key;
        END IF;

    END LOOP;

    RAISE NOTICE 'Verified 3 placed orders and matching checkout ledger records';
END $$;
