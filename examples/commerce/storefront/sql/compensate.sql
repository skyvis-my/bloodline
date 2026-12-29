
BEGIN;
CREATE ROLE undo_auto LOGIN;
GRANT USAGE ON SCHEMA market TO undo_auto;
GRANT SELECT,UPDATE ON market.workflow_executions TO undo_auto;
GRANT SELECT ON market.workflow_steps,market.workflow_step_effects,market.workflow_step_events TO undo_auto;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context)
VALUES ('undo-auto','auto-plan','returns','tx-plan','waiting','{}','{}');
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('undo-auto','auto-plan',1,'hold',false,'done','{}','pending'),
       ('undo-auto','auto-plan',2,'authorize',false,'done','{}','pending'),
       ('undo-auto','auto-plan',3,'capture',false,'done','{}','pending');
INSERT INTO market.workflow_step_effects(tenant,workflow_id,step_id,effect,kind)
VALUES ('undo-auto','returns','hold','stock_release','local'),
       ('undo-auto','returns','authorize','void','local'),
       ('undo-auto','returns','capture','void_capture','local');
DO $$
BEGIN
    IF has_table_privilege('undo_auto','market.compensations','INSERT')
        OR has_function_privilege('undo_auto','market.queue_compensations(text,text)','EXECUTE')
    THEN RAISE EXCEPTION 'Queue planner is reachable directly'; END IF;
END $$;
SET ROLE undo_auto;
UPDATE market.workflow_executions
SET state='failed',end_state='compensated',last_error='carrier rejected the run',version=version+1,
    finished_at=now(),updated_at=now()
WHERE tenant='undo-auto' AND id='auto-plan';
RESET ROLE;
DO $$
DECLARE shape text;
BEGIN
    SELECT string_agg(reverse::text||':'||ordinal::text||':'||step_id||':'||effect||':'||state||':'
        ||attempts::text||':'||version::text||':'||workflow_id,',' ORDER BY reverse)
    INTO shape FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-plan';
    IF shape <> '1:3:capture:void_capture:pending:0:1:returns,2:2:authorize:void:pending:0:1:returns,'
              ||'3:1:hold:stock_release:pending:0:1:returns'
    THEN RAISE EXCEPTION 'Auto plan is %, expected the last effect first with the run''s identity', shape; END IF;
    IF (SELECT count(*) FROM market.workflow_step_events WHERE tenant='undo-auto' AND execution_id='auto-plan'
        AND event_type='compensation_started' AND payload->>'queued'='3' AND step_id IS NULL) <> 1
    THEN RAISE EXCEPTION 'Queued plan left no trail'; END IF;
    IF (SELECT count(*) FROM market.workflow_steps WHERE tenant='undo-auto' AND execution_id='auto-plan'
        AND compensation='pending' AND compensate_attempts=0) <> 3
    THEN RAISE EXCEPTION 'Queueing wrote the workflow back'; END IF;
    IF (SELECT count(*) FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-plan') <> 3
    THEN RAISE EXCEPTION 'Queued plan belongs to another run'; END IF;
END $$;
DO $$
BEGIN
    IF market.queue_compensations('undo-auto','auto-plan') <> 'skipped'
        OR market.queue_compensations('','auto-plan') <> 'invalid' THEN
        RAISE EXCEPTION 'Redrive is not idempotent'; END IF;
END $$;
UPDATE market.workflow_executions SET version=version+1,updated_at=now()
WHERE tenant='undo-auto' AND id='auto-plan';
DO $$
DECLARE shape text;
BEGIN
    SELECT string_agg(reverse::text||':'||ordinal::text,',' ORDER BY reverse) INTO shape
    FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-plan';
    IF shape <> '1:3,2:2,3:1' THEN RAISE EXCEPTION 'Redrive reordered the plan: %', shape; END IF;
    IF EXISTS (SELECT FROM market.workflow_step_events WHERE tenant='undo-auto' AND execution_id='auto-plan'
        AND event_type='compensation_started' AND step_id IS NULL AND payload->>'queued' <> '3')
    THEN RAISE EXCEPTION 'Redrive queued the same effects twice'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context)
VALUES ('undo-auto','auto-external','returns','tx-external','waiting','{}','{}');
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('undo-auto','auto-external',1,'hold',false,'done','{}','pending'),
       ('undo-auto','auto-external',2,'capture',false,'done','{}','pending');
INSERT INTO market.workflow_step_effects(tenant,workflow_id,step_id,effect,kind)
VALUES ('undo-auto','returns','hold','stock_release','local'),
       ('undo-auto','returns','capture','void_capture','external');
UPDATE market.workflow_executions SET state='failed',end_state='compensated',last_error='gateway timeout',
    version=version+1,finished_at=now(),updated_at=now()
WHERE tenant='undo-auto' AND id='auto-external';
DO $$
BEGIN
    IF market.queue_compensations('undo-auto','auto-external') <> 'refused' THEN
        RAISE EXCEPTION 'External undo was queued anyway'; END IF;
    IF EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-external')
    THEN RAISE EXCEPTION 'Partial plan written past an external effect'; END IF;
    IF (SELECT count(*) FROM market.workflow_step_events WHERE tenant='undo-auto'
        AND execution_id='auto-external' AND event_type='compensation_failed' AND step_id IS NULL
        AND payload->>'reason'='a standing effect is not a declared local undo') <> 1
    THEN RAISE EXCEPTION 'Refusal was not recorded'; END IF;
END $$;
UPDATE market.workflow_executions SET version=version+1,updated_at=now()
WHERE tenant='undo-auto' AND id='auto-external';
DO $$
BEGIN
    IF (SELECT count(*) FROM market.workflow_step_events WHERE tenant='undo-auto'
        AND execution_id='auto-external' AND event_type='compensation_failed' AND step_id IS NULL) <> 1
    THEN RAISE EXCEPTION 'Refusal repeated on every redrive'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context)
VALUES ('undo-auto','auto-undeclared','returns','tx-undeclared','waiting','{}','{}');
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('undo-auto','auto-undeclared',1,'hold',false,'done','{}','pending'),
       ('undo-auto','auto-undeclared',2,'refund',false,'done','{}','pending');
INSERT INTO market.workflow_step_effects(tenant,workflow_id,step_id,effect,kind)
VALUES ('undo-auto','returns','hold','stock_release','local');
DO $$
BEGIN
    IF market.queue_compensations('undo-auto','auto-undeclared') <> 'skipped' THEN
        RAISE EXCEPTION 'Undeclared failure reported as refused'; END IF;
    IF EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-undeclared')
    THEN RAISE EXCEPTION 'Undeclared effect was queued'; END IF;
END $$;
UPDATE market.workflow_executions SET state='failed',end_state='compensated',last_error='refund unpaid',
    version=version+1,finished_at=now(),updated_at=now()
WHERE tenant='undo-auto' AND id='auto-undeclared';
DO $$
BEGIN
    IF EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-undeclared')
        OR market.queue_compensations('undo-auto','auto-undeclared') <> 'refused'
    THEN RAISE EXCEPTION 'An undeclared effect must block the complete plan'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context)
VALUES ('undo-auto','auto-uncertain','returns','tx-uncertain','waiting','{}','{}');
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('undo-auto','auto-uncertain',1,'hold',false,'done','{}','pending'),
       ('undo-auto','auto-uncertain',2,'capture',false,'running',NULL,'none');
INSERT INTO market.workflow_step_effects(tenant,workflow_id,step_id,effect,kind)
VALUES ('undo-auto','returns','hold','stock_release','local'),
       ('undo-auto','returns','capture','void_capture','local');
UPDATE market.workflow_executions SET state='failed',end_state='compensated',last_error='worker vanished',
    version=version+1,finished_at=now(),updated_at=now()
WHERE tenant='undo-auto' AND id='auto-uncertain';
DO $$
BEGIN
    IF market.queue_compensations('undo-auto','auto-uncertain') <> 'refused' THEN
        RAISE EXCEPTION 'Uncertain run was planned'; END IF;
    IF EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-uncertain')
    THEN RAISE EXCEPTION 'Local effect queued while a step was unreported'; END IF;
    IF (SELECT payload->>'reason' FROM market.workflow_step_events WHERE tenant='undo-auto'
        AND execution_id='auto-uncertain' AND event_type='compensation_failed' AND step_id IS NULL)
        <> 'a step has no reported outcome'
    THEN RAISE EXCEPTION 'Uncertainty recorded as a declaration problem'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context)
VALUES ('undo-auto','auto-late','returns','tx-late','waiting','{}','{}');
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('undo-auto','auto-late',1,'hold',false,'done','{}','pending'),
       ('undo-auto','auto-late',2,'authorize',false,'done','{}','pending'),
       ('undo-auto','auto-late',3,'capture',false,'running',NULL,'none');
INSERT INTO market.workflow_step_effects(tenant,workflow_id,step_id,effect,kind)
VALUES ('undo-auto','returns','hold','stock_release','local'),
       ('undo-auto','returns','authorize','void','local'),
       ('undo-auto','returns','capture','void_capture','local');
UPDATE market.workflow_executions SET state='failed',end_state='compensated',last_error='late settlement',
    version=version+1,finished_at=now(),updated_at=now()
WHERE tenant='undo-auto' AND id='auto-late';
DO $$
BEGIN
    IF EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-late')
    THEN RAISE EXCEPTION 'Plan written beside an unreported step'; END IF;
    UPDATE market.workflow_steps SET status='failed',error='provider refused',output=NULL
    WHERE tenant='undo-auto' AND execution_id='auto-late' AND ordinal=3;
    IF market.queue_compensations('undo-auto','auto-late') <> 'applied' THEN
        RAISE EXCEPTION 'Confirmed failure refused after the step reported'; END IF;
    IF (SELECT string_agg(reverse::text||':'||ordinal::text,',' ) FROM (
            SELECT reverse,ordinal FROM market.compensations
            WHERE tenant='undo-auto' AND execution_id='auto-late' ORDER BY reverse) x) <> '1:2,2:1'
    THEN RAISE EXCEPTION 'Late confirmation misnumbered the plan'; END IF;
    INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
    VALUES ('undo-auto','auto-late',4,'rebook',false,'done','{}','pending');
    IF market.queue_compensations('undo-auto','auto-late') <> 'refused' THEN
        RAISE EXCEPTION 'Later effect joined ahead of work in flight'; END IF;
    IF EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-late'
        AND ordinal=4)
    THEN RAISE EXCEPTION 'Reordering plan was written'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context,
    end_state,last_error,finished_at)
VALUES ('undo-auto','auto-blocked','returns','tx-blocked','failed','{}','{}','cancelled',
    'dependent review is open',now());
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation,
    compensation_error,compensate_attempts,error)
VALUES ('undo-auto','auto-blocked',1,'hold',false,'done','{}','failed','dependent review is open',1,NULL),
       ('undo-auto','auto-blocked',2,'review',true,'failed',NULL,'none',NULL,0,'review failed');
DO $$
BEGIN
    IF market.queue_compensations('undo-auto','auto-blocked') <> 'skipped' THEN
        RAISE EXCEPTION 'Settled refusal was requeued'; END IF;
    IF EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-blocked')
        OR EXISTS (SELECT FROM market.workflow_step_events WHERE tenant='undo-auto'
        AND execution_id='auto-blocked' AND step_id IS NULL)
    THEN RAISE EXCEPTION 'Queueing repeated an undo the engine already attempted'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context)
VALUES ('undo-auto','auto-live','returns','tx-live','compensating','{}','{}');
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('undo-auto','auto-live',1,'hold',false,'done','{}','pending');
INSERT INTO market.workflow_step_effects(tenant,workflow_id,step_id,effect,kind)
VALUES ('undo-auto','returns','hold','stock_release','local');
DO $$
BEGIN
    IF market.queue_compensations('undo-auto','auto-live') <> 'skipped'
        OR EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-live')
    THEN RAISE EXCEPTION 'In-flight run was planned'; END IF;
END $$;
UPDATE market.workflow_executions SET state='succeeded',output='{}',version=version+1,finished_at=now(),
    updated_at=now() WHERE tenant='undo-auto' AND id='auto-live';
DO $$
BEGIN
    IF EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-live')
    THEN RAISE EXCEPTION 'Succeeded run was planned'; END IF;
END $$;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context,
    last_error,finished_at)
VALUES ('undo-auto','auto-insert','returns','tx-insert','failed','{}','{}','step reported failure',now());
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('undo-auto','auto-insert',1,'hold',false,'done','{}','pending');
DO $$
BEGIN
    IF market.queue_compensations('undo-auto','auto-insert') <> 'applied' THEN
        RAISE EXCEPTION 'Imported steps were not planned'; END IF;
    IF NOT EXISTS (SELECT FROM market.compensations WHERE tenant='undo-auto' AND execution_id='auto-insert'
        AND step_id='hold' AND effect='stock_release' AND workflow_id='returns')
    THEN RAISE EXCEPTION 'Imported failure left no plan'; END IF;
    IF market.queue_compensations('undo-auto','no-such-run') <> 'missing'
        OR market.queue_compensations(NULL,'auto-insert') <> 'invalid'
    THEN RAISE EXCEPTION 'Planner accepted an address it does not hold'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.carts(tenant,id,subject) VALUES ('undo-flow','flow-1','alice');
INSERT INTO market.orders(tenant,id,subject,payment,items,quote,currency,details)
VALUES ('undo-flow','flow-1','alice','pending','[]','{"total":100}','USD','{}');
DO $$
DECLARE first text; second text; blocked bigint;
BEGIN
    SELECT market.review_action('undo-flow','alice','order-review','run',
        '{"transaction_id":"flow-a","input":{"order_id":"flow-1"}}') INTO first;
    IF market.review_action('undo-flow','alice','order-review','success',
        '{"transaction_id":"flow-a","step_id":"review","response":{"decision":"approved"}}') <> first
    THEN RAISE EXCEPTION 'First review did not clear'; END IF;
    SELECT market.review_action('undo-flow','alice','order-review','run',
        '{"transaction_id":"flow-b","input":{"order_id":"flow-1"}}') INTO second;
    IF market.review_action('undo-flow','alice','order-review','cancel',
        '{"transaction_id":"flow-a"}') <> first
    THEN RAISE EXCEPTION 'Blocked cancellation lost its run'; END IF;
    IF (SELECT state||coalesce(end_state,'')||coalesce(last_error,'') FROM market.workflow_executions
        WHERE tenant='undo-flow' AND id=first) <> 'failedcancelleddependent review is open'
    THEN RAISE EXCEPTION 'Blocked cancellation did not record a confirmed failure'; END IF;
    SELECT count(*) INTO blocked FROM market.compensations WHERE tenant='undo-flow';
    IF blocked <> 0 THEN RAISE EXCEPTION 'Engine-owned undo was queued again: %', blocked; END IF;
    IF EXISTS (SELECT FROM market.workflow_step_events WHERE tenant='undo-flow' AND step_id IS NULL
        AND event_type IN ('compensation_started','compensation_failed'))
    THEN RAISE EXCEPTION 'Queueing spoke on a workflow it did not plan'; END IF;
    IF (SELECT compensation FROM market.workflow_steps WHERE tenant='undo-flow'
        AND execution_id=first AND step_id='reserve') <> 'failed'
    THEN RAISE EXCEPTION 'Engine no longer owns its own refusal'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context)
VALUES ('undo-auto','auto-walk','returns','tx-walk','waiting','{}','{}');
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('undo-auto','auto-walk',1,'hold',false,'done','{}','pending'),
       ('undo-auto','auto-walk',2,'authorize',false,'done','{}','pending');
INSERT INTO market.workflow_step_effects(tenant,workflow_id,step_id,effect,kind)
VALUES ('undo-auto','returns','hold','stock_release','local'),
       ('undo-auto','returns','authorize','void','local');
UPDATE market.workflow_executions SET state='failed',end_state='compensated',last_error='terms refused',
    version=version+1,finished_at=now(),updated_at=now()
WHERE tenant='undo-auto' AND id='auto-walk';
DO $$
DECLARE open integer;
BEGIN
    BEGIN
        UPDATE market.compensations SET state='running',attempts=1,version=2
            WHERE tenant='undo-auto' AND execution_id='auto-walk' AND reverse=2;
        RAISE EXCEPTION 'A worker walked past the effect queued first';
    EXCEPTION WHEN check_violation THEN NULL; END;
    UPDATE market.compensations SET state='running',attempts=1,version=2
        WHERE tenant='undo-auto' AND execution_id='auto-walk' AND reverse=1;
    IF NOT FOUND THEN RAISE EXCEPTION 'Auto-queued obligation cannot be claimed'; END IF;
    BEGIN
        UPDATE market.compensations SET state='undone',version=3
            WHERE tenant='undo-auto' AND execution_id='auto-walk' AND reverse=1;
        RAISE EXCEPTION 'Obligation retired with no effect recorded';
    EXCEPTION WHEN check_violation THEN NULL; END;
    INSERT INTO market.compensation_effects(tenant,execution_id,step_id,effect)
        SELECT tenant,execution_id,step_id,effect FROM market.compensations
        WHERE tenant='undo-auto' AND execution_id='auto-walk' AND reverse=1;
    UPDATE market.compensations SET state='undone',version=3
        WHERE tenant='undo-auto' AND execution_id='auto-walk' AND reverse=1;
    IF NOT FOUND THEN RAISE EXCEPTION 'Recorded effect did not retire the obligation'; END IF;
    SELECT count(*) INTO open FROM market.compensations WHERE tenant='undo-auto'
        AND execution_id='auto-walk' AND state<>'undone';
    IF open <> 1 THEN RAISE EXCEPTION 'Undo walk left % open rows, expected the one behind', open; END IF;
END $$;
ROLLBACK;

DO $$
DECLARE granted boolean;
BEGIN
    IF NOT EXISTS (SELECT FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid
        JOIN pg_namespace n ON n.oid=c.relnamespace
        WHERE n.nspname='market' AND c.relname='workflow_executions' AND t.tgname='compensation_queue')
    THEN RAISE EXCEPTION 'Automatic queueing is not wired to the run table'; END IF;
    SELECT bool_or(a.grantee=0 AND a.privilege_type='EXECUTE') INTO granted
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace, aclexplode(p.proacl) a
    WHERE n.nspname='market' AND p.proname='queue_compensations';
    IF granted THEN RAISE EXCEPTION 'Queue planner is granted to PUBLIC'; END IF;
    RAISE NOTICE 'Verified automatic compensation queueing, reverse order, refusals and idempotent redrive';
END $$;
