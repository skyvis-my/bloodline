CREATE SEQUENCE shop.event_seq;
GRANT USAGE ON SEQUENCE shop.event_seq TO shop;

CREATE FUNCTION shop.event(t text, who text, rid text, kind text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE notice text := shop.uid('noti_');
BEGIN
    INSERT INTO public.notification (id, "to", channel, trigger_type, resource_id, resource_type, data)
    VALUES (notice, t, 'shop.outbox', kind, rid, CASE WHEN kind='inventory.restocked' THEN 'product' ELSE 'order' END,
            jsonb_build_object('seq', nextval('shop.event_seq'), 'actor', who));
    PERFORM critical.enqueue_notification(owner_tenant => t, notice_id => notice);
END;
$$;

CREATE FUNCTION shop.events(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN (
        SELECT jsonb_build_object('events', coalesce(jsonb_agg(to_jsonb(event) ORDER BY event.seq DESC), '[]'::jsonb))
        FROM (
            SELECT (n.data->>'seq')::bigint AS seq, n.resource_id AS order_id, n.resource_id, n.resource_type,
                   n.trigger_type AS kind, n.created_at
            FROM public.notification n
            WHERE n."to" = t AND n.channel = 'shop.outbox' AND n.resource_type IN ('order','product') AND n.deleted_at IS NULL
            ORDER BY seq DESC
            LIMIT 100
        ) event
    );
END;
$$;
