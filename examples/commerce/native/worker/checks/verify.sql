DO $$
BEGIN
    IF (SELECT count(*) FROM critical.tasks WHERE tenant='worker-demo' AND state='done'
        AND token IS NULL AND leased_at IS NULL AND attempts=CASE stream WHEN 'event:order-email' THEN 2 ELSE 1 END)<>2
        OR (SELECT count(*) FROM critical.inbox WHERE tenant='worker-demo')<>2
        OR (SELECT count(*) FROM public.notification WHERE data->>'tenant'='worker-demo'
            AND channel IN ('email','webhook') AND idempotency_key LIKE 'dispatch:%')<>2
        OR (SELECT count(*) FROM critical.tasks q JOIN public.notification n ON n.id='delivery_'||q.task_id
            WHERE q.tenant='demo' AND q.stream='event:inventory-webhook' AND q.state='done'
              AND n.resource_type='product' AND n.resource_id='tea' AND n.channel='webhook')<>2
        OR NOT EXISTS (SELECT FROM critical.tasks q JOIN public.notification n ON n.id='delivery_'||q.task_id
            JOIN public."order" o ON o.id=n.resource_id AND o.metadata->>'tenant'=q.tenant
            WHERE q.tenant='demo' AND q.stream='event:order-email' AND q.state='done'
            AND n."to"=coalesce(nullif(o.email,''),o.metadata->>'subject'))
        THEN RAISE EXCEPTION 'Missing HTTP order dispatch, duplicate effect or incomplete recovery'; END IF;
END $$;

-- Retirement reopens the inbox. Reuse an identical durable effect, refuse drift.
BEGIN;
DO $$
DECLARE held critical.tasks;
BEGIN
    UPDATE critical.inbox SET applied_at=now()-interval '40 days'
        WHERE tenant='worker-demo' AND consumer='order-email';
    IF critical.retire_inbox('worker-demo','order-email',now()-interval '30 days',1)<>1
        THEN RAISE EXCEPTION 'Expected one retired worker receipt'; END IF;
    UPDATE critical.tasks SET state='ready', available_at=clock_timestamp(), result=NULL
        WHERE tenant='worker-demo' AND stream='event:order-email';
    SELECT * INTO STRICT held FROM critical.take_task('worker-demo','event:order-email',30);
    IF critical.consume_leased(held.tenant,'order-email',held.task_id,held.token,held.payload)<>'applied'
        THEN RAISE EXCEPTION 'Inbox retirement did not re-admit the task'; END IF;
    IF NOT EXISTS (SELECT FROM critical.dispatch_notification(held.tenant,held.task_id,held.token))
        THEN RAISE EXCEPTION 'Identical delivery must be reusable'; END IF;
    UPDATE public.notification SET "to"='changed@example.invalid' WHERE id='delivery_'||held.task_id;
    IF EXISTS (SELECT FROM critical.dispatch_notification(held.tenant,held.task_id,held.token))
        THEN RAISE EXCEPTION 'Retired receipt silently overwrote a changed recipient'; END IF;
END $$;
ROLLBACK;
