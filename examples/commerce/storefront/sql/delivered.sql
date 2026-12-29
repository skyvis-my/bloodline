DO $$
BEGIN
    IF (SELECT count(*) FROM critical.demo_sink WHERE tenant='worker-demo')<>1 OR NOT EXISTS (
        SELECT FROM critical.tasks t JOIN critical.demo_sink d USING (tenant,task_id)
        JOIN critical.inbox i ON i.tenant=t.tenant AND i.event_id=t.task_id::text
        WHERE t.tenant='worker-demo' AND t.state='done' AND t.attempts=2 AND i.consumer='demo-sink'
    ) THEN RAISE EXCEPTION 'worker restart duplicated or lost publication'; END IF;
    RAISE NOTICE 'Verified lease recovery, deduplication, workflow ordering and quarantine';
END $$;

DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM critical.task_metrics WHERE kind='event' AND state='done' AND attempts>=2)
       OR NOT EXISTS (SELECT FROM critical.command_metrics WHERE operation='checkout' AND keyed>=1)
       OR has_table_privilege('shop','critical.command_metrics','SELECT')
    THEN RAISE EXCEPTION 'Qualification metrics missing or exposed'; END IF;
END $$;

-- Rehearse a redelivery whose inbox claim was retired, then discard it with the transaction.
BEGIN;
DO $$
BEGIN
    UPDATE critical.inbox SET applied_at=applied_at-interval '40 days'
        WHERE tenant='worker-demo' AND consumer='demo-sink';
    IF NOT FOUND THEN RAISE EXCEPTION 'missing demo inbox claim'; END IF;
    IF critical.retire_inbox('worker-demo','demo-sink',now()-interval '30 days',10)<>1
        THEN RAISE EXCEPTION 'retirement left the demo claim'; END IF;
    UPDATE critical.tasks SET state='leased',token=gen_random_uuid(),leased_at=clock_timestamp(),
        available_at=clock_timestamp()-interval '1 second'
        WHERE tenant='worker-demo' AND stream='event:order-email' AND state='done';
    IF NOT FOUND THEN RAISE EXCEPTION 'settled demo task was not reclaimable'; END IF;
END $$;
SET LOCAL ROLE shop_worker;
DO $$
DECLARE
    held_tenant text;
    held_id uuid;
    held_token uuid;
    held_action text;
    held_payload jsonb;
    held_attempts integer;
    touched integer;
BEGIN
    SELECT tenant,task_id,token,action,payload,attempts
        INTO STRICT held_tenant,held_id,held_token,held_action,held_payload,held_attempts
        FROM critical.take_task('worker-demo','event:order-email',30);
    IF held_attempts<>3 THEN RAISE EXCEPTION 'redelivery attempt %',held_attempts; END IF;
    IF critical.consume_leased('worker-demo','demo-sink',held_id,held_token,held_payload)<>'applied'
        THEN RAISE EXCEPTION 'retired inbox refused redelivery'; END IF;
    PERFORM * FROM critical.publish_demo(held_tenant,held_id,held_action);
    GET DIAGNOSTICS touched = ROW_COUNT;
    IF touched<>1 THEN RAISE EXCEPTION 'exact match re-applied % rows',touched; END IF;
    PERFORM * FROM critical.publish_demo(held_tenant,held_id,held_action||'-drift');
    GET DIAGNOSTICS touched = ROW_COUNT;
    IF touched<>0 THEN RAISE EXCEPTION 'mismatched action changed % rows',touched; END IF;
    IF has_table_privilege('shop_worker','critical.demo_sink','UPDATE,INSERT,DELETE')
        THEN RAISE EXCEPTION 'direct sink writes permitted'; END IF;
END $$;
RESET ROLE;
DO $$
BEGIN
    IF (SELECT count(*) FROM critical.demo_sink WHERE tenant='worker-demo')<>1
       OR EXISTS (SELECT FROM critical.demo_sink d JOIN critical.tasks t USING (tenant,task_id)
                  WHERE d.tenant='worker-demo' AND d.action<>t.action)
    THEN RAISE EXCEPTION 'refused drift rewrote the sink effect'; END IF;
END $$;
ROLLBACK;

DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM critical.tasks WHERE tenant='worker-demo' AND state='done' AND attempts=2)
       OR NOT EXISTS (SELECT FROM critical.inbox WHERE tenant='worker-demo' AND consumer='demo-sink')
       OR (SELECT count(*) FROM critical.demo_sink WHERE tenant='worker-demo')<>1
    THEN RAISE EXCEPTION 'redelivery rehearsal damaged replay evidence'; END IF;
    RAISE NOTICE 'Verified exact-match redelivery after inbox retirement and intact replay evidence';
END $$;
