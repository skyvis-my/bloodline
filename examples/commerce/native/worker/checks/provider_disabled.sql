DO $$
BEGIN
    IF (SELECT count(*) FROM critical.tasks WHERE tenant='provider-proof' AND state='done')<>4
       OR (SELECT count(*) FROM public.notification n JOIN critical.notification_delivery d ON d.notice_id=n.id
           WHERE n.data->>'tenant'='provider-proof' AND n.status='pending' AND d.attempts=0
             AND d.last_http_status IS NULL AND d.token IS NULL)<>4
        THEN RAISE EXCEPTION 'Disabled external providers must leave all local handoffs available and untouched'; END IF;
END $$;
