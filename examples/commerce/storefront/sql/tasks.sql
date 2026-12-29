CREATE TABLE critical.demo_sink(
    tenant text NOT NULL, task_id uuid NOT NULL, action text NOT NULL,
    PRIMARY KEY(tenant,task_id)
);
GRANT USAGE ON SCHEMA critical TO shop_worker;
-- One returned row acknowledges an insert or an identical redelivery.
-- Keep direct mutation privileges away from the worker.
CREATE FUNCTION critical.publish_demo(t text, task uuid, operation text)
RETURNS SETOF integer LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog AS $$
    INSERT INTO critical.demo_sink AS sink(tenant,task_id,action) VALUES(t,task,operation)
    ON CONFLICT(tenant,task_id) DO UPDATE SET action=EXCLUDED.action
    WHERE sink.action=EXCLUDED.action
    RETURNING 1
$$;
REVOKE ALL ON FUNCTION critical.publish_demo(text,uuid,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION critical.publish_demo(text,uuid,text) TO shop_worker;
GRANT EXECUTE ON FUNCTION critical.take_task(text,text,integer),
    critical.renew_task(text,uuid,uuid,integer),
    critical.settle_task(text,uuid,uuid,text,jsonb),
    critical.consume_leased(text,text,uuid,uuid,jsonb) TO shop_worker;
GRANT EXECUTE ON FUNCTION critical.schedule_run(text,text,text,jsonb) TO shop;

BEGIN;
SET LOCAL ROLE shop;
INSERT INTO market.outbox(tenant,order_id,kind) VALUES('worker-demo','rolled-back','order.placed');
ROLLBACK;
DO $$
BEGIN
    IF EXISTS (SELECT FROM critical.tasks WHERE tenant='worker-demo')
        OR has_table_privilege('shop','market.event_subscribers','UPDATE,DELETE,INSERT')
        OR has_table_privilege('shop_worker','critical.tasks','UPDATE,DELETE,INSERT')
        OR has_function_privilege('shop','critical.take_task(text,text,integer)','EXECUTE')
        OR has_function_privilege('shop','critical.renew_task(text,uuid,uuid,integer)','EXECUTE')
        OR NOT has_function_privilege('shop_worker','critical.renew_task(text,uuid,uuid,integer)','EXECUTE')
    THEN RAISE EXCEPTION 'Worker privileges or outbox rollback failed'; END IF;
END $$;

SET ROLE shop;
INSERT INTO market.outbox(tenant,order_id,kind) VALUES('worker-demo','purchase','order.placed');
RESET ROLE;

DO $$
DECLARE
    plan jsonb := '[{"action":"pay","payload":{"amount":10}},{"action":"ship","payload":{}}]';
    first_task critical.tasks%ROWTYPE;
    later critical.tasks%ROWTYPE;
    n integer;
BEGIN
    IF critical.schedule_run('a','sales','run',plan) <> 'applied' THEN RAISE EXCEPTION 'start'; END IF;
    IF critical.schedule_run('a','sales','run',plan) <> 'replayed' THEN RAISE EXCEPTION 'resume'; END IF;
    IF critical.schedule_run('a','sales','run',plan || plan) <> 'conflict' THEN RAISE EXCEPTION 'plan drift'; END IF;
    IF EXISTS (SELECT FROM critical.take_task('b','sales',30)) THEN RAISE EXCEPTION 'tenant mismatch'; END IF;
    SELECT * INTO STRICT first_task FROM critical.take_task('a','sales',30);
    IF first_task.action<>'pay' OR EXISTS (SELECT FROM critical.take_task('a','sales',30))
        THEN RAISE EXCEPTION 'prior step was not exclusive'; END IF;
    IF critical.settle_task('b',first_task.task_id,first_task.token,'done','{}')
        THEN RAISE EXCEPTION 'cross tenant ack'; END IF;
    IF NOT critical.settle_task('a',first_task.task_id,first_task.token,'retry',NULL)
        THEN RAISE EXCEPTION 'retry refused'; END IF;
    IF EXISTS (SELECT FROM critical.take_task('a','sales',30)) THEN RAISE EXCEPTION 'backoff ignored'; END IF;
    UPDATE critical.tasks SET available_at=now()-interval '1 second' WHERE task_id=first_task.task_id;
    SELECT * INTO STRICT later FROM critical.take_task('a','sales',30);
    IF later.task_id<>first_task.task_id OR later.token=first_task.token OR later.attempts<>2
        OR critical.settle_task('a',first_task.task_id,first_task.token,'done','{}')
        THEN RAISE EXCEPTION 'stale worker accepted'; END IF;
    IF critical.consume_leased('a','orders',first_task.task_id,first_task.token,first_task.payload) <> 'stale' THEN RAISE EXCEPTION 'stale effect'; END IF;
    IF NOT critical.settle_task('a',later.task_id,later.token,'done','{"paid":true}')
        THEN RAISE EXCEPTION 'settlement failed'; END IF;
    FOR n IN 1..8 LOOP
        SELECT * INTO STRICT later FROM critical.take_task('a','sales',30);
        IF later.action <> 'ship' OR later.attempts <> n THEN RAISE EXCEPTION 'order or attempts'; END IF;
        UPDATE critical.tasks SET available_at=now()-interval '1 second' WHERE task_id=later.task_id;
    END LOOP;
    PERFORM critical.schedule_run('a','sales','next',plan);
    SELECT * INTO STRICT first_task FROM critical.take_task('a','sales',30);
    IF first_task.run_id <> 'next' THEN RAISE EXCEPTION 'exhausted lease reissued'; END IF;
    IF NOT EXISTS (SELECT FROM critical.tasks WHERE task_id=later.task_id AND state='quarantined' AND failure_code='lease_exhausted')
        THEN RAISE EXCEPTION 'missing quarantine'; END IF;
    IF critical.consume_once('a','orders','1','{}')<>'applied' THEN RAISE EXCEPTION 'first consume'; END IF;
    IF critical.consume_once('a','orders','1','{"x":1}')<>'conflict' THEN RAISE EXCEPTION 'payload drift'; END IF;
    IF critical.consume_once('a','other','1','{}')<>'applied' THEN RAISE EXCEPTION 'consumer isolation'; END IF;
END $$;

DO $$
DECLARE
    held critical.tasks%ROWTYPE;
    drift critical.tasks%ROWTYPE;
BEGIN
    IF critical.schedule_run('renew','sales','slow','[{"action":"pay","payload":{"n":1}}]')<>'applied'
        THEN RAISE EXCEPTION 'renew scheduling'; END IF;
    SELECT * INTO STRICT held FROM critical.take_task('renew','sales',2);
    IF held.attempts<>1 OR held.token IS NULL OR held.leased_at IS NULL THEN RAISE EXCEPTION 'claim state'; END IF;

    BEGIN
        PERFORM critical.renew_task('renew',held.task_id,held.token,301);
        RAISE EXCEPTION 'renewal bound accepted';
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE<>'22023' THEN RAISE; END IF;
    END;

    IF EXISTS (SELECT FROM critical.take_task('renew','sales',30))
        THEN RAISE EXCEPTION 'live lease was claimed'; END IF;
    IF critical.renew_task('renew',held.task_id,gen_random_uuid(),60) THEN RAISE EXCEPTION 'unknown token renewed'; END IF;
    IF critical.renew_task('other',held.task_id,held.token,60) THEN RAISE EXCEPTION 'cross tenant renewal'; END IF;

    IF NOT critical.renew_task('renew',held.task_id,held.token,60) THEN RAISE EXCEPTION 'renewal refused'; END IF;
    IF NOT EXISTS (SELECT FROM critical.tasks WHERE task_id=held.task_id AND state='leased'
        AND token=held.token AND leased_at=held.leased_at AND attempts=1
        AND available_at>held.available_at+interval '50 seconds')
        THEN RAISE EXCEPTION 'renewal replaced the lease'; END IF;

    PERFORM pg_sleep(2.5);
    IF EXISTS (SELECT FROM critical.take_task('renew','sales',30))
        THEN RAISE EXCEPTION 'renewed lease was displaced'; END IF;
    IF NOT critical.settle_task('renew',held.task_id,held.token,'done','{"ok":true}')
        THEN RAISE EXCEPTION 'renewed worker lost its ack'; END IF;
    IF NOT EXISTS (SELECT FROM critical.tasks WHERE task_id=held.task_id AND state='done'
        AND token IS NULL AND leased_at IS NULL AND result='{"ok":true}')
        THEN RAISE EXCEPTION 'settlement left lease state'; END IF;
    IF critical.renew_task('renew',held.task_id,held.token,60) THEN RAISE EXCEPTION 'settled lease renewed'; END IF;

    IF critical.schedule_run('renew','sales','drift','[{"action":"mail","payload":{"n":2}}]')<>'applied'
        THEN RAISE EXCEPTION 'drift scheduling'; END IF;
    SELECT * INTO STRICT drift FROM critical.take_task('renew','sales',30);
    IF NOT critical.renew_task('renew',drift.task_id,drift.token,30) THEN RAISE EXCEPTION 'drift renewal'; END IF;
    UPDATE critical.tasks SET available_at=clock_timestamp()-interval '1 second' WHERE task_id=drift.task_id;
    IF critical.renew_task('renew',drift.task_id,drift.token,30) THEN RAISE EXCEPTION 'expired lease renewed'; END IF;
    IF critical.settle_task('renew',drift.task_id,drift.token,'done','{}')
        THEN RAISE EXCEPTION 'expired ack accepted'; END IF;
    IF critical.consume_leased('renew','inbox-drift',drift.task_id,drift.token,drift.payload)<>'stale'
        THEN RAISE EXCEPTION 'expired effect accepted'; END IF;

    SELECT * INTO STRICT held FROM critical.take_task('renew','sales',30);
    IF held.task_id<>drift.task_id OR held.token=drift.token OR held.attempts<>2 OR held.run_id<>'drift'
        THEN RAISE EXCEPTION 'expired lease was not replaced'; END IF;
    IF critical.renew_task('renew',held.task_id,drift.token,60) THEN RAISE EXCEPTION 'displaced token renewed'; END IF;
    IF critical.consume_leased('renew','inbox-drift',held.task_id,held.token,held.payload)<>'applied'
        THEN RAISE EXCEPTION 'current effect refused'; END IF;
    IF NOT critical.renew_task('renew',held.task_id,held.token,60) THEN RAISE EXCEPTION 'renewal after consume'; END IF;
    IF critical.consume_leased('renew','inbox-drift',held.task_id,held.token,held.payload)<>'replayed'
        THEN RAISE EXCEPTION 'extension dropped the inbox claim'; END IF;
    IF NOT critical.settle_task('renew',held.task_id,held.token,'retry',NULL)
        THEN RAISE EXCEPTION 'drift settlement'; END IF;
    IF critical.renew_task('renew',held.task_id,held.token,60) THEN RAISE EXCEPTION 'unleased task renewed'; END IF;

    IF critical.schedule_run('renew','sales','long','[{"action":"batch","payload":{}}]')<>'applied'
        THEN RAISE EXCEPTION 'long scheduling'; END IF;
    SELECT * INTO STRICT drift FROM critical.take_task('renew','sales',30);
    IF drift.run_id<>'long' THEN RAISE EXCEPTION 'wrong task claimed'; END IF;
    UPDATE critical.tasks SET leased_at=clock_timestamp()-interval '13 minutes' WHERE task_id=drift.task_id;
    IF critical.renew_task('renew',drift.task_id,drift.token,300) THEN RAISE EXCEPTION 'renewal ceiling ignored'; END IF;
    IF NOT critical.renew_task('renew',drift.task_id,drift.token,60) THEN RAISE EXCEPTION 'renewal inside ceiling refused'; END IF;
    IF NOT critical.settle_task('renew',drift.task_id,drift.token,'quarantine',NULL)
        THEN RAISE EXCEPTION 'operator quarantine refused'; END IF;
    IF critical.renew_task('renew',drift.task_id,drift.token,60) THEN RAISE EXCEPTION 'quarantined lease renewed'; END IF;
END $$;

CREATE TABLE critical.demo_rows(tenant text, id text, version bigint, PRIMARY KEY(tenant,id));
CREATE TABLE critical.demo_links(tenant text, owner_id text, item_id text, PRIMARY KEY(tenant,owner_id,item_id));
GRANT SELECT,INSERT,UPDATE,DELETE ON critical.demo_rows,critical.demo_links TO shop;

BEGIN;
DO $$
BEGIN
    UPDATE critical.inbox SET applied_at=now()-interval '40 days' WHERE tenant='a';
    IF has_function_privilege('shop_worker','critical.retire_inbox(text,text,timestamptz,integer)','EXECUTE')
        OR critical.retire_inbox('a','orders',now()-interval '30 days',1)<>1
        THEN RAISE EXCEPTION 'inbox retirement scope'; END IF;
    IF critical.consume_once('a','other','1','{}')<>'replayed' THEN RAISE EXCEPTION 'lost unrelated claim'; END IF;
END $$;
ROLLBACK;
