DO $$
BEGIN
    IF EXISTS (SELECT FROM critical.commands c LEFT JOIN critical.journal j
        USING (command_id,tenant,subject,operation,resource) WHERE j.seq IS NULL)
    THEN RAISE EXCEPTION 'Missing or mismatched command journal'; END IF;

    IF EXISTS (
        SELECT FROM (VALUES ('public.order_credit_line'), ('critical.commands'),
            ('critical.journal'), ('critical.evidence')) AS protected(relation)
        WHERE has_table_privilege('shop', relation, 'DELETE,TRUNCATE')
           OR has_any_column_privilege('shop', relation, 'UPDATE')
    )
    THEN RAISE EXCEPTION 'Mutable command or credit evidence'; END IF;

    IF (SELECT count(*) FROM critical.commands) <> 231
       OR (SELECT count(*) FROM critical.journal) <> 231
       OR (SELECT count(*) FROM critical.commands WHERE operation = 'checkout') <> 33
    THEN RAISE EXCEPTION 'Critical evidence mismatch'; END IF;

    IF (SELECT count(*) FROM public."order") <> 33
       OR (SELECT count(*) FROM public.payment_session) <> 33
       OR (SELECT count(*) FROM critical.evidence) <> 33
       OR (SELECT count(*) FROM public.notification
           WHERE channel = 'shop.outbox' AND trigger_type = 'order.placed') <> 33
       OR (SELECT count(*) FROM critical.tasks
           WHERE stream = 'event:order-email' AND action = 'order.placed') <> 33
       OR (SELECT stocked_quantity FROM public.inventory_level WHERE id = 'ilevel_tea') IS DISTINCT FROM 67
    THEN RAISE EXCEPTION 'Native checkout evidence mismatch'; END IF;

    IF EXISTS (
        SELECT FROM public."order" o
        WHERE (o.email = 'guest@example.test' AND o.currency_code = 'usd' AND o.deleted_at IS NULL
            AND o.metadata->'quote' @> '{"total":1200,"tax":0,"shipping":0}'
            AND shop.order_payment(o) = 'pending') IS NOT TRUE
          OR 1 <> (SELECT count(*)
            FROM public.order_payment_collection link
            JOIN public.payment_session s ON s.payment_collection_id = link.payment_collection_id
            WHERE link.order_id = o.id AND link.deleted_at IS NULL AND s.deleted_at IS NULL
              AND s.status = 'pending' AND s.provider_id = 'pp_system_default'
              AND s.currency_code = 'usd' AND s.amount = 12)
          OR NOT EXISTS (
            SELECT FROM critical.commands c
            JOIN critical.evidence e USING (tenant,command_id)
            WHERE c.resource = o.id AND c.operation = 'checkout' AND c.tenant = 'demo' AND c.subject = 'alice'
              AND e.field = 'completed' AND e.before_value = 'false' AND e.after_value = 'true'
              AND e.reason = 'checkout' AND e.actor = c.subject)
          OR 1 <> (SELECT count(*)
            FROM public.notification n
            JOIN critical.tasks t ON t.tenant = n."to" AND t.run_id = n.data->>'seq'
            WHERE n.resource_id = o.id AND n."to" = 'demo' AND n.channel = 'shop.outbox'
              AND n.trigger_type = 'order.placed' AND n.resource_type = 'order' AND n.deleted_at IS NULL
              AND t.stream = 'event:order-email' AND t.action = 'order.placed'
              AND t.payload->>'order_id' = o.id)
    ) THEN RAISE EXCEPTION 'An order lacks its quote, offline session, audit evidence or outbox task'; END IF;

    RAISE NOTICE 'Verified 33 native orders, pending sessions, checkout evidence rows, outbox tasks and units sold';
END $$;
