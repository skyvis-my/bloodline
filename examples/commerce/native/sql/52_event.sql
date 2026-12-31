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

-- Shipping and fulfilment emissions. Medusa files these against the fulfillment and
-- shipment aggregates rather than the order, so they carry their own resource_type and stay
-- out of the order feed shop.events() reads. The parent order rides in the payload because a
-- fulfillment id is not tenant-scoped on its own.
CREATE FUNCTION shop.ship_event(t text, who text, order_id text, subject_id text, subject text, kind text)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    notice text := shop.uid('noti_');
BEGIN
    IF subject NOT IN ('fulfillment', 'shipment')
       OR kind IS NULL OR kind !~ '^[a-z][a-z0-9._-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Resolve the tenant from the order, so a caller cannot name another tenant's aggregate.
    IF NOT EXISTS (SELECT 1 FROM public."order" o
        WHERE o.id = order_id AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL) THEN
        PERFORM shop.reject(404);
    END IF;
    INSERT INTO public.notification (id, "to", channel, trigger_type, resource_id, resource_type, data)
    VALUES (notice, t, 'shop.outbox', kind, subject_id, subject,
            jsonb_build_object('seq', nextval('shop.event_seq'), 'actor', who, 'order_id', order_id));
    PERFORM critical.enqueue_notification(owner_tenant => t, notice_id => notice);
    RETURN jsonb_build_object('id', notice, 'kind', kind, 'resource_id', subject_id,
        'resource_type', subject, 'order_id', order_id);
END;
$$;

-- One order's shipping feed, newest first, optionally replayed from a sequence cursor.
CREATE FUNCTION shop.shipping_events(t text, who text, rid text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE since bigint := 0;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - 'after' <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'after' THEN
        IF jsonb_typeof(body->'after') NOT IN ('string', 'number')
           OR coalesce(body->>'after', '') !~ '^[0-9]{1,19}$' THEN PERFORM shop.reject(400); END IF;
        since := (body->>'after')::bigint;
    END IF;
    -- Fail closed before reading: the caller must hold the order this feed describes.
    IF NOT EXISTS (SELECT 1 FROM public."order" o
        WHERE o.id = rid AND o.metadata->>'tenant' = t AND o.metadata->>'subject' = who
          AND o.deleted_at IS NULL) THEN PERFORM shop.reject(404); END IF;
    RETURN (
        SELECT jsonb_build_object('events', coalesce(jsonb_agg(to_jsonb(event) ORDER BY event.seq DESC), '[]'::jsonb))
        FROM (
            SELECT (n.data->>'seq')::bigint AS seq, n.resource_id, n.resource_type,
                   n.trigger_type AS kind, n.created_at
            FROM public.notification n
            WHERE n."to" = t AND n.channel = 'shop.outbox' AND n.deleted_at IS NULL
              AND n.resource_type IN ('fulfillment', 'shipment')
              AND n.data->>'order_id' = rid AND (n.data->>'seq')::bigint > since
            ORDER BY seq DESC
            LIMIT 100
        ) event
    );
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
