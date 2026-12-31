BEGIN;

CREATE TABLE critical.notification_delivery (
    notice_id text PRIMARY KEY REFERENCES public.notification(id) ON DELETE CASCADE,
    channel text NOT NULL CHECK (channel IN ('email','webhook')),
    available_at timestamptz DEFAULT clock_timestamp(),
    token uuid,
    first_attempt_at timestamptz,
    attempts integer NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND 8),
    last_http_status integer CHECK (last_http_status IS NULL OR last_http_status BETWEEN 100 AND 599),
    last_outcome text CHECK (last_outcome IN ('response','unreadable','unanswered','unsent')),
    CHECK (available_at IS NOT NULL OR token IS NULL)
);
CREATE INDEX notification_delivery_due ON critical.notification_delivery(channel, available_at, notice_id)
    WHERE available_at IS NOT NULL;

-- Queue previous local handoffs during installation. The replacement below queues future handoffs.
LOCK TABLE public.notification IN SHARE ROW EXCLUSIVE MODE;
INSERT INTO critical.notification_delivery(notice_id, channel)
SELECT n.id, n.channel FROM public.notification n
WHERE n.status='pending' AND n.deleted_at IS NULL AND n.original_notification_id IS NOT NULL
    AND n.idempotency_key LIKE 'dispatch:%'
    AND ((n.channel='email' AND n.template='order-email')
         OR (n.channel='webhook' AND n.template='inventory-webhook'));

-- Delivery is a durable local handoff. Only a downstream provider can claim external success.
-- A retired inbox claim must still match the original destination and payload exactly.
CREATE OR REPLACE FUNCTION critical.dispatch_notification(t text, task uuid, lease uuid)
RETURNS SETOF integer LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog AS $$
    WITH delivered AS (
        INSERT INTO public.notification AS saved
            (id, "to", channel, template, trigger_type, resource_id, resource_type,
             original_notification_id, idempotency_key, data)
        SELECT 'delivery_' || q.task_id, CASE WHEN q.stream='event:order-email'
                THEN coalesce(nullif(o.email,''),o.metadata->>'subject') ELSE 'inventory-webhook' END,
            CASE WHEN q.stream='event:order-email' THEN 'email' ELSE 'webhook' END,
            substr(q.stream,7), q.action, n.resource_id, n.resource_type,
            n.id, 'dispatch:' || q.task_id, q.payload || jsonb_build_object('tenant', t)
        FROM critical.tasks q
        JOIN public.notification n ON n.channel='shop.outbox' AND n."to"=q.tenant
            AND n.deleted_at IS NULL AND n.data->>'seq'=q.run_id AND n.trigger_type=q.action
            AND n.resource_id=q.payload->>'order_id'
        LEFT JOIN public."order" o ON o.id=n.resource_id AND o.metadata->>'tenant'=q.tenant AND o.deleted_at IS NULL
        WHERE q.tenant=t AND q.task_id=task AND q.token=lease AND q.state='leased'
            AND q.available_at>clock_timestamp()
            AND ((q.stream='event:order-email' AND q.action='order.placed'
                  AND coalesce(nullif(o.email,''),o.metadata->>'subject') IS NOT NULL)
                 OR (q.stream='event:inventory-webhook' AND q.action='inventory.restocked'))
            AND EXISTS (SELECT FROM critical.inbox i WHERE i.tenant=t AND i.event_id=q.task_id::text
                AND i.consumer=substr(q.stream,7) AND i.digest=sha256(convert_to(q.payload::text,'UTF8')))
        ON CONFLICT (id) DO UPDATE SET id=EXCLUDED.id
        WHERE saved.deleted_at IS NULL AND saved."to"=EXCLUDED."to" AND saved.channel=EXCLUDED.channel
            AND saved.template=EXCLUDED.template AND saved.trigger_type=EXCLUDED.trigger_type
            AND saved.resource_id=EXCLUDED.resource_id AND saved.resource_type=EXCLUDED.resource_type
            AND saved.original_notification_id=EXCLUDED.original_notification_id
            AND saved.idempotency_key=EXCLUDED.idempotency_key AND saved.data=EXCLUDED.data
        RETURNING id, channel, status
    ), queued AS (
        INSERT INTO critical.notification_delivery(notice_id, channel)
        SELECT d.id, d.channel FROM delivered d WHERE d.status='pending'
            AND NOT EXISTS (SELECT FROM critical.notification_delivery p WHERE p.notice_id=d.id)
        ON CONFLICT (notice_id) DO NOTHING
    )
    SELECT 1 FROM delivered
$$;

-- Only a current guest transfer can enqueue a message to the locked order's original address.
CREATE FUNCTION critical.queue_guest_approval(t text, rid text, code text)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    notice text := shop.uid('noti_');
BEGIN
    INSERT INTO public.notification (id,"to",channel,template,trigger_type,resource_id,resource_type,idempotency_key,data)
    SELECT notice,o.email,'email','guest-approval','order.transfer_requested',rid,'order',
        'dispatch:' || notice,jsonb_build_object('token',code,'change_id',o.metadata->>'transfer_change_id')
    FROM public."order" o WHERE o.id = rid AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
        AND o.metadata#>>'{transfer,status}' = 'pending'
        AND o.metadata->>'guest_approval' = encode(sha256(convert_to(code,'UTF8')),'hex');
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    INSERT INTO critical.notification_delivery(notice_id,channel) VALUES (notice,'email');
END $$;
REVOKE ALL ON FUNCTION critical.queue_guest_approval(text,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION critical.queue_guest_approval(text,text,text) TO shop;

-- Claim only the selected channel. A deadline recovers a lost worker without a new provider key.
CREATE FUNCTION critical.claim_notification_delivery(wanted_channel text)
RETURNS TABLE(notice_id text, lease uuid, provider_key text, payload text, within_retry_window boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    queued critical.notification_delivery%ROWTYPE;
BEGIN
    SELECT d.* INTO queued FROM critical.notification_delivery d
    JOIN public.notification n ON n.id=d.notice_id
    WHERE d.channel=wanted_channel AND d.available_at<=statement_timestamp()
        AND n.status='pending' AND n.deleted_at IS NULL
        AND (n.template IS DISTINCT FROM 'guest-approval' OR EXISTS (
            SELECT FROM public."order" o WHERE o.id = n.resource_id AND o.deleted_at IS NULL
              AND o.metadata->>'transfer_change_id' = n.data->>'change_id'
              AND o.metadata ? 'guest_approval' AND o.email = n."to"
              AND n.created_at > clock_timestamp() - interval '24 hours'))
    ORDER BY d.available_at, d.notice_id LIMIT 1
    FOR UPDATE OF d SKIP LOCKED;
    IF NOT FOUND THEN RETURN; END IF;

    IF queued.attempts=8 THEN
        -- An eighth expired lease is terminal even if the worker never reported a result.
        UPDATE critical.notification_delivery p SET token=NULL, available_at=NULL
            WHERE p.notice_id=queued.notice_id;
        UPDATE public.notification n SET status='failure', updated_at=clock_timestamp()
            WHERE n.id=queued.notice_id;
        RETURN;
    END IF;

    UPDATE critical.notification_delivery p
        SET token=gen_random_uuid(), attempts=p.attempts+1,
            first_attempt_at=coalesce(p.first_attempt_at,clock_timestamp()),
            available_at=clock_timestamp()+interval '60 seconds'
        WHERE p.notice_id=queued.notice_id RETURNING p.token INTO queued.token;

    RETURN QUERY
    SELECT n.id, queued.token, n.idempotency_key, jsonb_build_object(
        'channel', n.channel, 'to', n."to", 'template', n.template,
        'kind', n.trigger_type, 'resource_id', n.resource_id, 'data', n.data)::text,
        queued.first_attempt_at IS NULL OR queued.first_attempt_at > clock_timestamp()-interval '23 hours'
    FROM public.notification n WHERE n.id=queued.notice_id;
END $$;

-- Keep the cause class and the status the worker actually saw. A zero status means no
-- status reached us, so it is stored as a gap rather than as a provider decision, and
-- only a provider 2xx confirms delivery.
CREATE FUNCTION critical.finish_notification_delivery(delivered_id text, lease uuid, response_status integer, outcome text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    success boolean := outcome = 'response' AND response_status BETWEEN 200 AND 299;
    retryable boolean := outcome = 'unanswered'
        OR (outcome = 'response' AND (response_status IN (408, 429) OR response_status BETWEEN 500 AND 599));
    remaining integer;
BEGIN
    IF outcome IS NULL OR outcome NOT IN ('response','unreadable','unanswered','unsent')
        OR response_status IS NULL
        OR response_status <> 0 AND response_status NOT BETWEEN 100 AND 599
        OR outcome IN ('response','unreadable') AND response_status = 0
        OR outcome = 'unanswered' AND response_status <> 0 THEN
        RETURN false;
    END IF;
    UPDATE critical.notification_delivery d
        SET last_http_status=NULLIF(response_status,0), last_outcome=outcome, token=NULL,
            available_at=CASE WHEN retryable AND d.attempts<8
                THEN clock_timestamp()+make_interval(secs => 1 << (d.attempts-1)) END
        WHERE d.notice_id=delivered_id AND d.token=lease AND d.available_at>clock_timestamp()
        RETURNING 8-d.attempts INTO remaining;
    IF NOT FOUND THEN RETURN false; END IF;

    IF success OR NOT retryable OR remaining=0 THEN
        UPDATE public.notification n
        SET status=CASE WHEN success THEN 'success' ELSE 'failure' END, updated_at=clock_timestamp(),
            data=CASE WHEN n.template='guest-approval' THEN n.data - 'token' ELSE n.data END
        WHERE n.id=delivered_id;
    END IF;
    RETURN true;
END $$;
REVOKE ALL ON FUNCTION critical.dispatch_notification(text,uuid,uuid),
    critical.claim_notification_delivery(text),
    critical.finish_notification_delivery(text,uuid,integer,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION critical.dispatch_notification(text,uuid,uuid),
    critical.claim_notification_delivery(text),
    critical.finish_notification_delivery(text,uuid,integer,text) TO shop_worker;
COMMIT;
