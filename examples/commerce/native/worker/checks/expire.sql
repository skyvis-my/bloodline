DO $$
DECLARE held critical.tasks;
BEGIN
    SELECT * INTO STRICT held FROM critical.tasks
    WHERE tenant='worker-demo' AND stream='event:order-email' AND state='leased' AND attempts=1;
    IF NOT EXISTS (SELECT FROM critical.inbox WHERE tenant=held.tenant AND event_id=held.task_id::text
        AND consumer='order-email')
        OR NOT EXISTS (SELECT FROM public.notification WHERE id='delivery_'||held.task_id
            AND "to"='buyer@example.invalid' AND channel='email' AND status='pending')
        OR EXISTS (SELECT FROM critical.take_task(held.tenant,held.stream,30))
        THEN RAISE EXCEPTION 'Handoff must commit before ack and keep its lease'; END IF;
    UPDATE critical.tasks SET available_at=clock_timestamp()-interval '1 second' WHERE task_id=held.task_id;
    IF EXISTS (SELECT FROM critical.dispatch_notification(held.tenant,held.task_id,held.token))
        THEN RAISE EXCEPTION 'Expired token authorized a handoff'; END IF;
END $$;
