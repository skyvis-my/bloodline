-- Run after the paired checkout and admin command trial on a fresh seed.
DO $$
DECLARE
    tea_order text;
    mug_order text;
    tea_session text;
    command record;
BEGIN
    SELECT resource INTO STRICT tea_order FROM critical.commands
    WHERE tenant = 'demo' AND subject = 'alice' AND operation = 'checkout'
      AND request_key = 'place-tea';

    SELECT resource INTO STRICT mug_order FROM critical.commands
    WHERE tenant = 'demo' AND subject = 'alice' AND operation = 'checkout'
      AND request_key IN ('last-a', 'last-b');

    SELECT s.id INTO STRICT tea_session FROM market.payment_sessions s
    JOIN market.payment_collections p ON (p.tenant, p.id) = (s.tenant, s.collection_id)
    WHERE p.tenant = 'demo' AND p.cart_id = tea_order;

    IF (SELECT count(*) FROM critical.commands WHERE request_key LIKE 'trial-%') <> 5 THEN
        RAISE EXCEPTION 'Expected exactly five committed admin trial receipts';
    END IF;

    FOR command IN
        SELECT * FROM (VALUES
            ('trial-capture', '/admin/payments/' || tea_session || '/capture'),
            ('trial-refund', '/admin/payments/' || tea_session || '/refund'),
            ('trial-ship', '/admin/orders/' || tea_order || '/fulfillment'),
            ('trial-deliver', '/admin/orders/' || tea_order || '/fulfillment'),
            ('trial-cancel', '/admin/orders/' || mug_order || '/fulfillment')
        ) AS expected(request_key, resource)
    LOOP
        IF (SELECT count(*) FROM critical.commands c
            JOIN critical.journal j USING (command_id, tenant, subject, operation, resource)
            WHERE c.tenant = 'demo' AND c.subject = 'admin' AND c.operation = 'POST'
              AND c.expected = 0 AND (c.request_key, c.resource) = (command.request_key, command.resource)) <> 1
        THEN
            RAISE EXCEPTION 'Expected one demo admin receipt and matching journal row for % at %',
                command.request_key, command.resource;
        END IF;
    END LOOP;

    IF (SELECT count(*) FROM critical.journal WHERE resource IN (
        SELECT resource FROM critical.commands WHERE request_key LIKE 'trial-%'
    )) <> 5 THEN
        RAISE EXCEPTION 'Expected exactly five journal rows across the trial command resources';
    END IF;
END $$;
