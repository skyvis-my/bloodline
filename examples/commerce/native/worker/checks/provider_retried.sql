DO $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.notification n JOIN critical.notification_delivery d ON d.notice_id=n.id
        JOIN critical.tasks q ON n.id='delivery_'||q.task_id
        WHERE n.data->>'tenant'='provider-proof' AND n.resource_id='retry' AND n.status='pending'
            AND d.attempts=2 AND d.last_http_status=503 AND d.last_outcome='response' AND d.available_at IS NOT NULL AND d.token IS NULL
            AND n.idempotency_key='dispatch:'||q.task_id AND q.state='done'
    ) OR (SELECT count(*) FROM public.notification n JOIN critical.notification_delivery d ON d.notice_id=n.id
        WHERE n.data->>'tenant'='provider-proof' AND d.attempts=1 AND n.status IN ('success','failure'))<>3
        THEN RAISE EXCEPTION 'Only the pending delivery should retry, with the original idempotency key'; END IF;
END $$;
\echo Verified local provider opt-in, successful delivery, permanent failure and retry
