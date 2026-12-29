BEGIN;

-- The task and the originating Medusa outbox entry commit together.
CREATE FUNCTION critical.enqueue_notification(owner_tenant text, notice_id text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    INSERT INTO critical.tasks(tenant, stream, run_id, position, action, payload)
    SELECT n."to", 'event:' || s.id, n.data->>'seq', 1, n.trigger_type,
           jsonb_build_object('seq', n.data->'seq', 'order_id', n.resource_id, 'kind', n.trigger_type)
    FROM public.notification n
    JOIN shop.event_subscriber_registry() s ON NOT s.in_process
        AND (s.events ? n.trigger_type OR s.events ? '*')
    WHERE n.id=notice_id AND n."to"=owner_tenant AND n.channel='shop.outbox' AND n.deleted_at IS NULL
    ON CONFLICT (tenant, stream, run_id, position) DO NOTHING
$$;
REVOKE ALL ON FUNCTION critical.enqueue_notification(text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION critical.enqueue_notification(text,text) TO shop;

-- Poll only runnable streams. take_task locks the actual row and fences competing workers.
CREATE FUNCTION critical.next_notification()
RETURNS TABLE(tenant text, stream text) LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT q.tenant, q.stream FROM critical.tasks q
    WHERE q.state IN ('ready','leased') AND q.stream IN ('event:order-email','event:inventory-webhook')
        AND q.available_at<=statement_timestamp()
    ORDER BY q.available_at, q.task_id LIMIT 1
$$;
CREATE INDEX notification_due ON critical.tasks(available_at, task_id)
    WHERE state IN ('ready','leased') AND stream IN ('event:order-email','event:inventory-webhook');

REVOKE ALL ON FUNCTION critical.next_notification() FROM PUBLIC;
GRANT USAGE ON SCHEMA critical TO shop_worker;
GRANT EXECUTE ON FUNCTION critical.next_notification(),
    critical.take_task(text,text,integer), critical.renew_task(text,uuid,uuid,integer),
    critical.settle_task(text,uuid,uuid,text,jsonb), critical.consume_leased(text,text,uuid,uuid,jsonb)
    TO shop_worker;
COMMIT;
