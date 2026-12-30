CREATE FUNCTION market.review_action(t text, who text, flow text, op text, body jsonb)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    tx text := body->>'transaction_id';
    eid text;
    oid text;
    current_run market.workflow_executions%ROWTYPE;
    result text;
    answer jsonb := body->'response';
    reverting boolean;
BEGIN
    IF flow <> 'order-review' THEN RETURN 'missing'; END IF;
    IF jsonb_typeof(body) <> 'object' OR
       (body ? 'transaction_id' AND (jsonb_typeof(body->'transaction_id') <> 'string'
         OR tx !~ '^[A-Za-z0-9_-]{1,100}$')) THEN RETURN 'invalid'; END IF;
    IF op='run' THEN
        oid := body->'input'->>'order_id';
        IF oid IS NULL OR body - 'transaction_id' - 'input' <> '{}' THEN RETURN 'invalid'; END IF;
        PERFORM FROM market.orders WHERE tenant=t AND id=oid FOR UPDATE;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
        tx := coalesce(tx,gen_random_uuid()::text);
        eid := 'wf_' || gen_random_uuid()::text;
        INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,order_id,input,context)
          VALUES(t,eid,flow,tx,'waiting',oid,body->'input',jsonb_build_object('actor',who));
        INSERT INTO market.workflow_reviews(tenant,execution_id,order_id,stage,based_on)
          VALUES(t,eid,oid,'open',(SELECT execution_id FROM market.workflow_reviews
            WHERE tenant=t AND order_id=oid AND stage='decided'));
        INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation,invoke_attempts)
          VALUES(t,eid,1,'reserve',false,'done',jsonb_build_object('order_id',oid),'pending',1),
                (t,eid,2,'review',true,'waiting',NULL,'none',1);
        INSERT INTO market.workflow_step_events(tenant,execution_id,event_type,step_id)
          VALUES(t,eid,'run_started',NULL),(t,eid,'step_completed','reserve'),(t,eid,'step_waiting','review');
        RETURN eid;
    END IF;
    IF tx IS NULL THEN RETURN 'invalid'; END IF;
    SELECT * INTO current_run FROM market.workflow_executions
      WHERE tenant=t AND workflow_id=flow AND transaction_id=tx FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    eid := current_run.id;
    oid := current_run.order_id;
    PERFORM FROM market.orders WHERE tenant=t AND id=oid FOR UPDATE;
    IF op IN ('success','failure') THEN
        IF current_run.state<>'waiting' THEN RETURN 'conflict'; END IF;
        IF body->>'step_id' IS DISTINCT FROM 'review' THEN RETURN 'invalid'; END IF;
        IF op='success' AND coalesce(answer->>'decision','') NOT IN ('approved','rejected') THEN RETURN 'invalid'; END IF;
        UPDATE market.workflow_steps SET status=CASE WHEN op='success' THEN 'done' ELSE 'failed' END,
          output=CASE WHEN op='success' THEN answer END,
          error=CASE WHEN op='failure' THEN 'review failed' END, updated_at=now()
          WHERE tenant=t AND execution_id=eid AND step_id='review';
        INSERT INTO market.workflow_step_events(tenant,execution_id,event_type,step_id,payload)
          VALUES(t,eid,CASE WHEN op='success' THEN 'step_completed' ELSE 'step_failed' END,'review',answer);
    ELSIF body - 'transaction_id' <> '{}' THEN RETURN 'invalid';
    END IF;
    IF op='success' THEN
        DELETE FROM market.workflow_reviews WHERE tenant=t AND order_id=oid AND stage='decided';
        UPDATE market.workflow_reviews SET stage='decided',decision=answer->>'decision',decided_at=now()
          WHERE tenant=t AND execution_id=eid;
        result := 'succeeded';
    ELSE
        IF op='cancel' AND current_run.state NOT IN ('waiting','succeeded') THEN RETURN 'conflict'; END IF;
        IF op='retry' AND current_run.state <> 'failed' THEN RETURN 'conflict'; END IF;
        IF op NOT IN ('failure','cancel','retry') THEN RETURN 'invalid'; END IF;
        reverting := EXISTS(SELECT FROM market.workflow_reviews WHERE tenant=t AND based_on=eid AND stage='open');
        result := CASE WHEN reverting THEN 'failed' WHEN op='failure' THEN 'compensated' ELSE 'cancelled' END;
        INSERT INTO market.workflow_step_events(tenant,execution_id,event_type,step_id)
            VALUES(t,eid,'compensation_started','reserve');
        IF NOT reverting THEN
            DELETE FROM market.workflow_reviews WHERE tenant=t AND execution_id=eid;
        END IF;
        UPDATE market.workflow_steps SET compensate_attempts=compensate_attempts+1,
          compensation=CASE WHEN reverting THEN 'failed' ELSE 'done' END,
          compensation_error=CASE WHEN reverting THEN 'dependent review is open' END,updated_at=now()
          WHERE tenant=t AND execution_id=eid AND step_id='reserve';
        INSERT INTO market.workflow_step_events(tenant,execution_id,event_type,step_id)
          VALUES(t,eid,CASE WHEN reverting THEN 'compensation_failed' ELSE 'compensation_completed' END,'reserve');
    END IF;
    UPDATE market.workflow_executions SET state=result, version=version+1,updated_at=now(),finished_at=now(),
        output=CASE WHEN result='succeeded' THEN answer END,
        end_state=CASE WHEN result='failed' THEN 'cancelled' END,
        last_error=CASE WHEN result='failed' THEN 'dependent review is open' END
      WHERE tenant=t AND id=eid;
    INSERT INTO market.workflow_step_events(tenant,execution_id,event_type,payload)
        VALUES(t,eid,'run_finished',jsonb_build_object('state',result,'actor',who));
    RETURN eid;
EXCEPTION WHEN unique_violation THEN RETURN 'conflict';
END $$;
