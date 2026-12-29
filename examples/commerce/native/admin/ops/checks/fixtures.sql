BEGIN;
DO $$
DECLARE failed_count integer;
BEGIN
    PERFORM shop.event('demo', 'admin', 'ops-event-delivered', 'order.placed');
    PERFORM shop.event('demo', 'admin', 'ops-event-read-failed', 'order.placed');
    PERFORM shop.event('demo', 'admin', 'ops-event-discard', 'order.placed');
    PERFORM shop.event('demo', 'admin', 'ops-event-retry', 'inventory.restocked');

    UPDATE critical.tasks
    SET state = 'done', attempts = 1, available_at = clock_timestamp(), result = '{}'
    WHERE tenant = 'demo' AND stream = 'event:order-email'
        AND payload->>'order_id' = 'ops-event-delivered';
    IF NOT FOUND THEN RAISE EXCEPTION 'Missing delivered event fixture'; END IF;

    UPDATE critical.tasks
    SET state = 'quarantined', attempts = 8, available_at = clock_timestamp(),
        failure_code = 'retry_exhausted'
    WHERE tenant = 'demo' AND stream IN ('event:order-email', 'event:inventory-webhook')
        AND payload->>'order_id' IN ('ops-event-read-failed', 'ops-event-discard', 'ops-event-retry');
    GET DIAGNOSTICS failed_count = ROW_COUNT;
    IF failed_count <> 3 THEN RAISE EXCEPTION 'Expected three failed event fixtures'; END IF;
END $$;
COMMIT;
