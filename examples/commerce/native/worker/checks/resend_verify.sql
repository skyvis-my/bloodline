DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM critical.notification_delivery d JOIN public.notification n ON n.id=d.notice_id
        WHERE d.notice_id='resend-expired' AND d.attempts=2 AND d.last_http_status=410 AND d.last_outcome='unsent'
          AND n.status='failure' AND d.available_at IS NULL)
    THEN RAISE EXCEPTION 'Expired provider keys must never be sent again'; END IF;
    IF (SELECT count(*) FROM public.notification n JOIN critical.notification_delivery d ON d.notice_id=n.id
        WHERE n.data->>'tenant'='resend-proof' AND d.attempts=1 AND d.available_at IS NULL AND d.token IS NULL
          AND ((n.resource_id='resend-order' AND n.status='success' AND d.last_http_status=200 AND d.last_outcome='response')
            OR (n.resource_id='resend-handle' AND n.status='failure' AND d.last_http_status=422 AND d.last_outcome='unsent'))) <> 2
    THEN RAISE EXCEPTION 'Resend must accept one order and reject an account handle locally'; END IF;
END $$;
