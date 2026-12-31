DO $$
BEGIN
    IF (SELECT count(*) FROM public.notification n JOIN critical.notification_delivery d ON d.notice_id=n.id
        WHERE n.data->>'tenant'='provider-proof' AND n.resource_id IN ('provider-email','ok')
            AND n.status='success' AND d.attempts=1 AND d.last_http_status=200 AND d.last_outcome='response'
            AND d.available_at IS NULL AND d.token IS NULL)<>2
       OR NOT EXISTS (
        SELECT FROM public.notification n JOIN critical.notification_delivery d ON d.notice_id=n.id
        WHERE n.data->>'tenant'='provider-proof' AND n.resource_id='decline' AND n.status='failure'
            AND d.attempts=1 AND d.last_http_status=422 AND d.last_outcome='response' AND d.available_at IS NULL AND d.token IS NULL
       ) OR NOT EXISTS (
        SELECT FROM public.notification n JOIN critical.notification_delivery d ON d.notice_id=n.id
        WHERE n.data->>'tenant'='provider-proof' AND n.resource_id='retry' AND n.status='pending'
            AND d.attempts=1 AND d.last_http_status=503 AND d.last_outcome='response' AND d.available_at IS NOT NULL AND d.token IS NULL
       ) THEN RAISE EXCEPTION 'Provider wire checks must cover email, webhook, permanent error and retry'; END IF;
END $$;

UPDATE critical.notification_delivery d SET available_at=clock_timestamp()-interval '1 second'
FROM public.notification n WHERE n.id=d.notice_id AND n.data->>'tenant'='provider-proof' AND n.resource_id='retry';
