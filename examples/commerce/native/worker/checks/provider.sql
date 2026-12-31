BEGIN;

UPDATE critical.notification_delivery SET available_at=clock_timestamp()+interval '1 day'
    WHERE available_at IS NOT NULL;

DO $$
DECLARE
    first_claim record;
    retry_claim record;
    local_claim record;
    attempt integer;
BEGIN
    IF has_table_privilege('shop_worker','critical.notification_delivery','SELECT,UPDATE,INSERT')
       OR has_any_column_privilege('shop_worker','public.notification','SELECT,UPDATE,INSERT')
       OR has_function_privilege('shop','critical.claim_notification_delivery(text)','EXECUTE')
       OR has_function_privilege('shop','critical.finish_notification_delivery(text,uuid,integer,text)','EXECUTE')
       THEN RAISE EXCEPTION 'Provider delivery requires worker-only routines'; END IF;

    INSERT INTO public.notification (id, "to", channel, template, idempotency_key, data)
    VALUES ('provider-lease', 'buyer@example.invalid', 'email', 'order-email', 'dispatch:lease-proof', '{"tenant":"provider-proof"}'),
           ('provider-exhausted', 'receiver', 'webhook', 'inventory-webhook', 'dispatch:exhaustion-proof', '{}');
    INSERT INTO critical.notification_delivery(notice_id, channel, available_at)
    VALUES ('provider-lease', 'email', statement_timestamp()-interval '2 minutes'),
           ('provider-exhausted', 'webhook', statement_timestamp()-interval '2 minutes');

    SELECT * INTO STRICT first_claim FROM critical.claim_notification_delivery('email');
    IF first_claim.notice_id <> 'provider-lease' OR first_claim.provider_key <> 'dispatch:lease-proof'
       OR first_claim.payload::jsonb->>'to' <> 'buyer@example.invalid'
       OR EXISTS (SELECT FROM critical.claim_notification_delivery('email') WHERE notice_id='provider-lease')
       OR critical.finish_notification_delivery(first_claim.notice_id, gen_random_uuid(), 200, 'response')
       THEN RAISE EXCEPTION 'Provider claim must be scoped to its channel and current token'; END IF;

    UPDATE critical.notification_delivery SET available_at=statement_timestamp()-interval '1 second'
        WHERE notice_id=first_claim.notice_id;
    IF critical.finish_notification_delivery(first_claim.notice_id, first_claim.lease, 200, 'response') THEN
        RAISE EXCEPTION 'An expired provider claim must be fenced';
    END IF;
    SELECT * INTO STRICT retry_claim FROM critical.claim_notification_delivery('email');
    IF retry_claim.notice_id <> first_claim.notice_id OR retry_claim.lease = first_claim.lease
       OR retry_claim.provider_key <> first_claim.provider_key OR retry_claim.payload <> first_claim.payload
       OR critical.finish_notification_delivery(first_claim.notice_id, first_claim.lease, 200, 'response')
       THEN RAISE EXCEPTION 'Takeover must preserve provider key and body and replace the lease'; END IF;
    IF NOT critical.finish_notification_delivery(retry_claim.notice_id, retry_claim.lease, 429, 'response')
       OR critical.finish_notification_delivery(retry_claim.notice_id, retry_claim.lease, 200, 'response')
       THEN RAISE EXCEPTION 'A provider lease must settle at most once'; END IF;
    IF NOT EXISTS (
        SELECT FROM critical.notification_delivery d JOIN public.notification n ON n.id=d.notice_id
        WHERE d.notice_id=retry_claim.notice_id AND d.token IS NULL AND d.attempts=2
          AND d.available_at>statement_timestamp()+interval '1 second'
          AND d.last_http_status=429 AND n.status='pending'
    ) THEN RAISE EXCEPTION 'A rate-limited provider response must retain pending delivery with backoff'; END IF;

    FOR attempt IN 1..8 LOOP
        UPDATE critical.notification_delivery SET available_at=statement_timestamp()-interval '10 seconds'
            WHERE notice_id='provider-exhausted';
        SELECT * INTO STRICT retry_claim FROM critical.claim_notification_delivery('webhook');
        IF retry_claim.notice_id <> 'provider-exhausted'
           OR NOT critical.finish_notification_delivery(retry_claim.notice_id, retry_claim.lease, 503, 'response')
           THEN RAISE EXCEPTION 'A provider 503 must settle against the current lease'; END IF;
    END LOOP;
    IF NOT EXISTS (
        SELECT FROM critical.notification_delivery d JOIN public.notification n ON n.id=d.notice_id
        WHERE d.notice_id='provider-exhausted' AND d.token IS NULL AND d.attempts=8
          AND d.available_at IS NULL AND d.last_http_status=503 AND n.status='failure'
    ) THEN RAISE EXCEPTION 'The eighth retryable response must end provider delivery'; END IF;

    UPDATE critical.notification_delivery SET attempts=8, token=gen_random_uuid(),
        available_at=statement_timestamp()-interval '1 second' WHERE notice_id='provider-lease';
    IF EXISTS (SELECT FROM critical.claim_notification_delivery('email')) THEN
        RAISE EXCEPTION 'An expired final provider lease must never reclaim the delivery';
    END IF;
    IF NOT EXISTS (
        SELECT FROM critical.notification_delivery d JOIN public.notification n ON n.id=d.notice_id
        WHERE d.notice_id='provider-lease' AND n.status='failure'
            AND d.attempts=8 AND d.token IS NULL AND d.available_at IS NULL
    ) THEN RAISE EXCEPTION 'An expired final provider lease must become terminal'; END IF;

    -- A provider answer is a decision; a cause of ours is not, and ends the attempt at once.
    INSERT INTO public.notification (id, "to", channel, template, idempotency_key, data)
    VALUES ('provider-cause', 'receiver', 'webhook', 'inventory-webhook', 'dispatch:cause-proof', '{}');
    INSERT INTO critical.notification_delivery(notice_id, channel, available_at)
    VALUES ('provider-cause', 'webhook', statement_timestamp()-interval '2 minutes');
    SELECT * INTO STRICT local_claim FROM critical.claim_notification_delivery('webhook');
    IF local_claim.notice_id <> 'provider-cause' OR local_claim.provider_key <> 'dispatch:cause-proof'
       OR NOT critical.finish_notification_delivery(local_claim.notice_id, local_claim.lease, 0, 'unanswered')
       THEN RAISE EXCEPTION 'An unanswered attempt must settle against the current lease'; END IF;
    IF NOT EXISTS (
        SELECT FROM critical.notification_delivery d JOIN public.notification n ON n.id=d.notice_id
        WHERE d.notice_id='provider-cause' AND d.attempts=1 AND d.last_outcome='unanswered'
          AND d.last_http_status IS NULL AND d.available_at>statement_timestamp()
          AND d.token IS NULL AND n.status='pending'
    ) THEN RAISE EXCEPTION 'An unanswered attempt must retry with the same provider key and no status'; END IF;

    UPDATE critical.notification_delivery SET available_at=statement_timestamp()-interval '1 second'
        WHERE notice_id='provider-cause';
    SELECT * INTO STRICT local_claim FROM critical.claim_notification_delivery('webhook');
    IF NOT critical.finish_notification_delivery(local_claim.notice_id, local_claim.lease, 200, 'unreadable')
       OR critical.finish_notification_delivery(local_claim.notice_id, local_claim.lease, 200, 'response')
       THEN RAISE EXCEPTION 'An unreadable provider response must settle at most once'; END IF;
    IF NOT EXISTS (
        SELECT FROM critical.notification_delivery d JOIN public.notification n ON n.id=d.notice_id
        WHERE d.notice_id='provider-cause' AND d.attempts=2 AND d.last_outcome='unreadable'
          AND d.last_http_status=200 AND d.available_at IS NULL AND d.token IS NULL AND n.status='failure'
    ) THEN RAISE EXCEPTION 'An unreadable 200 must never confirm or retry delivery'; END IF;
END $$;

ROLLBACK;
\echo Verified provider queue permissions, token fencing, retry backoff, exhausted attempts and cause classes
