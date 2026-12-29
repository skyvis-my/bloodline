-- Run as the database owner after installing the Critical task and inbox routines.
\set ON_ERROR_STOP on
BEGIN;

DO $$
DECLARE
    tenant_id constant text := 'lease-proof-' || gen_random_uuid();
    stream_id constant text := 'checkout';
    run_plan constant jsonb := '[{"action":"pay","payload":{"amount":10}},{"action":"ship","payload":{}}]';
    original critical.tasks%ROWTYPE;
    current_lease critical.tasks%ROWTYPE;
    next_task critical.tasks%ROWTYPE;
BEGIN
    IF critical.schedule_run(tenant_id, stream_id, 'ordered', run_plan) IS DISTINCT FROM 'applied' THEN
        RAISE EXCEPTION 'Could not schedule the ordered run';
    END IF;

    -- Make the successor eligible by time first so only the predecessor rule can hold it back.
    UPDATE critical.tasks SET available_at = clock_timestamp() - interval '1 hour'
    WHERE tenant = tenant_id AND stream = stream_id AND run_id = 'ordered' AND position = 2;

    SELECT * INTO STRICT original FROM critical.take_task(tenant_id, stream_id, 30);
    IF original.position <> 1 OR original.action <> 'pay' OR original.attempts <> 1
       OR EXISTS (SELECT FROM critical.take_task(tenant_id, stream_id, 30)) THEN
        RAISE EXCEPTION 'A live predecessor must hold back its successor';
    END IF;

    IF critical.renew_task(tenant_id || '-other', original.task_id, original.token, 60) IS DISTINCT FROM false
       OR critical.settle_task(tenant_id || '-other', original.task_id, original.token, 'done', '{}') IS DISTINCT FROM false
       OR critical.consume_leased(tenant_id || '-other', 'orders', original.task_id, original.token, original.payload)
           IS DISTINCT FROM 'stale' THEN
        RAISE EXCEPTION 'A lease must be scoped to its tenant';
    END IF;

    IF critical.consume_leased(tenant_id, 'orders', original.task_id, original.token, '{}') IS DISTINCT FROM 'stale' THEN
        RAISE EXCEPTION 'A leased delivery must match the task payload';
    END IF;
    IF critical.consume_leased(tenant_id, 'orders', original.task_id, original.token, original.payload)
        IS DISTINCT FROM 'applied' THEN
        RAISE EXCEPTION 'The active lease must admit its first delivery';
    END IF;

    IF critical.renew_task(tenant_id, original.task_id, original.token, 60) IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'The active lease must renew';
    END IF;
    IF NOT EXISTS (
        SELECT FROM critical.tasks
        WHERE task_id = original.task_id AND state = 'leased' AND token = original.token
          AND leased_at = original.leased_at AND attempts = 1 AND available_at > original.available_at
    ) THEN
        RAISE EXCEPTION 'Renewal must extend the existing lease';
    END IF;

    -- Move the deadline instead of waiting for a real timeout.
    UPDATE critical.tasks SET available_at = clock_timestamp() - interval '1 second' WHERE task_id = original.task_id;
    IF critical.renew_task(tenant_id, original.task_id, original.token, 60) IS DISTINCT FROM false
       OR critical.settle_task(tenant_id, original.task_id, original.token, 'done', '{}') IS DISTINCT FROM false
       OR critical.consume_leased(tenant_id, 'orders', original.task_id, original.token, original.payload)
           IS DISTINCT FROM 'stale' THEN
        RAISE EXCEPTION 'An expired lease must be fenced before takeover';
    END IF;

    SELECT * INTO STRICT current_lease FROM critical.take_task(tenant_id, stream_id, 30);
    IF current_lease.task_id IS DISTINCT FROM original.task_id OR current_lease.token IS NOT DISTINCT FROM original.token
       OR current_lease.attempts <> 2 THEN
        RAISE EXCEPTION 'Takeover must replace the expired lease on the same task';
    END IF;
    IF critical.renew_task(tenant_id, original.task_id, original.token, 60) IS DISTINCT FROM false
       OR critical.settle_task(tenant_id, original.task_id, original.token, 'done', '{}') IS DISTINCT FROM false
       OR critical.consume_leased(tenant_id, 'orders', original.task_id, original.token, original.payload)
           IS DISTINCT FROM 'stale' THEN
        RAISE EXCEPTION 'A replaced lease must be fenced while its successor token is live';
    END IF;
    IF critical.consume_leased(tenant_id, 'orders', current_lease.task_id, current_lease.token, current_lease.payload)
        IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'A takeover must replay an already claimed delivery';
    END IF;
    IF critical.settle_task(tenant_id, current_lease.task_id, current_lease.token, 'done', '{"paid":true}') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'The current lease must settle';
    END IF;
    IF critical.renew_task(tenant_id, current_lease.task_id, current_lease.token, 60) IS DISTINCT FROM false
       OR critical.settle_task(tenant_id, current_lease.task_id, current_lease.token, 'done', '{}') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'A settled lease must reject renewal and a second settlement';
    END IF;
    IF NOT EXISTS (
        SELECT FROM critical.tasks
        WHERE task_id = current_lease.task_id AND state = 'done' AND result = '{"paid":true}'
          AND token IS NULL AND leased_at IS NULL
    ) THEN
        RAISE EXCEPTION 'Settlement must retain the result and clear the lease';
    END IF;

    SELECT * INTO STRICT next_task FROM critical.take_task(tenant_id, stream_id, 30);
    IF next_task.position <> 2 OR next_task.action <> 'ship' OR next_task.attempts <> 1 THEN
        RAISE EXCEPTION 'Completing the predecessor must release the next step';
    END IF;
END $$;

DO $$
DECLARE
    tenant_id constant text := 'lease-proof-' || gen_random_uuid();
    run_plan constant jsonb := '[{"action":"send","payload":{}},{"action":"finish","payload":{}}]';
    scenario record;
    active_lease critical.tasks%ROWTYPE;
    previous_token uuid;
    attempt integer;
    retry_started timestamptz;
    delay interval;
BEGIN
    FOR scenario IN SELECT * FROM (VALUES
        ('retry', 'retry_exhausted', 8),
        ('expire', 'lease_exhausted', 8),
        ('quarantine', 'quarantine', 1)
    ) AS cases(stream_id, failure_code, max_attempts)
    LOOP
        IF critical.schedule_run(tenant_id, scenario.stream_id, 'blocked', run_plan) IS DISTINCT FROM 'applied' THEN
            RAISE EXCEPTION 'Could not schedule the % run', scenario.stream_id;
        END IF;

        previous_token := NULL;
        FOR attempt IN 1..scenario.max_attempts LOOP
            SELECT * INTO STRICT active_lease FROM critical.take_task(tenant_id, scenario.stream_id, 30);
            IF active_lease.position <> 1 OR active_lease.attempts <> attempt OR active_lease.token IS NOT DISTINCT FROM previous_token THEN
                RAISE EXCEPTION 'Unexpected task or lease for % attempt %', scenario.stream_id, attempt;
            END IF;
            previous_token := active_lease.token;

            CASE scenario.stream_id
                WHEN 'retry' THEN
                    retry_started := clock_timestamp();
                    IF critical.settle_task(tenant_id, active_lease.task_id, active_lease.token, 'retry', NULL) IS DISTINCT FROM true THEN
                        RAISE EXCEPTION 'Retry settlement failed on attempt %', attempt;
                    END IF;
                    IF attempt < scenario.max_attempts THEN
                        delay := make_interval(secs => 1 << (attempt - 1));
                        IF NOT EXISTS (
                            SELECT FROM critical.tasks
                            WHERE task_id = active_lease.task_id AND state = 'ready'
                              AND token IS NULL AND leased_at IS NULL
                              AND available_at BETWEEN retry_started + delay AND clock_timestamp() + delay
                        ) THEN
                            RAISE EXCEPTION 'Unexpected retry delay on attempt %', attempt;
                        END IF;
                        IF EXISTS (SELECT FROM critical.take_task(tenant_id, scenario.stream_id, 30)) THEN
                            RAISE EXCEPTION 'Retry backoff must hold the task and its successor';
                        END IF;
                    END IF;
                WHEN 'quarantine' THEN
                    IF critical.settle_task(tenant_id, active_lease.task_id, active_lease.token, 'quarantine', NULL) IS DISTINCT FROM true THEN
                        RAISE EXCEPTION 'Explicit quarantine failed';
                    END IF;
                WHEN 'expire' THEN
                    NULL;
            END CASE;

            UPDATE critical.tasks SET available_at = clock_timestamp() - interval '1 second'
            WHERE task_id = active_lease.task_id AND state IN ('ready', 'leased');
        END LOOP;

        -- For the expired eighth lease, the next claim attempt performs quarantine.
        IF EXISTS (SELECT FROM critical.take_task(tenant_id, scenario.stream_id, 30)) THEN
            RAISE EXCEPTION 'A quarantined predecessor must block its successor in the % run', scenario.stream_id;
        END IF;
        IF NOT EXISTS (
            SELECT FROM critical.tasks
            WHERE task_id = active_lease.task_id AND state = 'quarantined'
              AND failure_code = scenario.failure_code AND attempts = scenario.max_attempts
              AND token IS NULL AND leased_at IS NULL
        ) THEN
            RAISE EXCEPTION 'Expected quarantine with failure code %', scenario.failure_code;
        END IF;
    END LOOP;
END $$;

DO $$
DECLARE
    tenant_id constant text := 'lease-proof-' || gen_random_uuid();
    cutoff constant timestamptz := now() - interval '30 days';
    delivery record;
BEGIN
    FOR delivery IN SELECT * FROM (VALUES
        (tenant_id, 'orders', 'oldest', 50),
        (tenant_id, 'orders', 'older', 40),
        (tenant_id, 'orders', 'recent', 20),
        (tenant_id, 'other', 'oldest', 50),
        (tenant_id || '-other', 'orders', 'oldest', 50)
    ) AS claims(tenant, consumer, event_id, age_days)
    LOOP
        IF critical.consume_once(delivery.tenant, delivery.consumer, delivery.event_id, '{}') IS DISTINCT FROM 'applied' THEN
            RAISE EXCEPTION 'Could not establish the inbox retirement fixture';
        END IF;
        UPDATE critical.inbox SET applied_at = now() - make_interval(days => delivery.age_days)
        WHERE tenant = delivery.tenant AND consumer = delivery.consumer AND event_id = delivery.event_id;
    END LOOP;

    IF critical.consume_once(tenant_id, 'orders', 'oldest', '{"changed":true}') IS DISTINCT FROM 'conflict' THEN
        RAISE EXCEPTION 'An existing claim must reject a changed payload';
    END IF;
    IF critical.retire_inbox(tenant_id, 'orders', cutoff, 1) IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Retirement must honor the requested batch size';
    END IF;
    IF critical.consume_once(tenant_id, 'orders', 'oldest', '{}') IS DISTINCT FROM 'applied'
       OR critical.consume_once(tenant_id, 'orders', 'older', '{}') IS DISTINCT FROM 'replayed'
       OR critical.consume_once(tenant_id, 'orders', 'recent', '{}') IS DISTINCT FROM 'replayed'
       OR critical.consume_once(tenant_id, 'other', 'oldest', '{}') IS DISTINCT FROM 'replayed'
       OR critical.consume_once(tenant_id || '-other', 'orders', 'oldest', '{}') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Retirement must remove only the oldest eligible claim in scope and allow redelivery';
    END IF;
    IF critical.retire_inbox(tenant_id, 'orders', cutoff, 1000) IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Retirement must leave the remaining eligible claim for the next batch';
    END IF;
    IF critical.retire_inbox(tenant_id, 'orders', cutoff, 1000) IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Retirement must leave claims inside the retention window';
    END IF;
END $$;

ROLLBACK;
\echo Verified Critical lease ordering, retry backoff, quarantine, stale fencing and inbox retirement
