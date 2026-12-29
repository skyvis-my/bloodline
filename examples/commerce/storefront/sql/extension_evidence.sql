DO $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM market.edits e
        JOIN market.orders o ON (o.tenant,o.id)=(e.tenant,e.order_id)
        JOIN market.carts c ON (c.tenant,c.id)=(o.tenant,o.id)
        WHERE e.tenant='demo' AND e.id='edit-oa-lines' AND e.status='applied'
          AND e.version=12 AND o.items->0->>'quantity'='3'
          AND o.quote->>'total'='3298' AND c.quote->>'total'='2568'
    ) THEN RAISE EXCEPTION 'Edited order or original quote mismatch'; END IF;
    IF EXISTS (SELECT FROM critical.commands c LEFT JOIN critical.journal j
        USING (command_id,tenant,subject,operation,resource) WHERE j.seq IS NULL)
    THEN RAISE EXCEPTION 'Missing extension journal'; END IF;
END $$;

BEGIN;
DO $$
DECLARE
    command bigint;
    archived bigint;
    stored bigint;
BEGIN
    INSERT INTO critical.commands(tenant,subject,operation,request_key,resource,expected,semantic,semantic_version,recorded_at)
    VALUES ('demo','alice','checkout','archive-test','archive-cart',3,critical.fingerprint('',1),1,now()-interval '31 days')
    RETURNING command_id INTO command;
    INSERT INTO critical.evidence(tenant,command_id,field,before_value,after_value,reason,actor,correlation)
    VALUES ('demo',command,'completed','false','true','checkout','alice','test-archive');
    INSERT INTO critical.responses(tenant,subject,operation,request_key,status,body,resource,retention_seconds)
    VALUES ('demo','alice','checkout','archive-test',200,'{}','archive-cart',86400);
    SELECT moved INTO archived FROM critical.receipt_retention_archive(30,1);
    IF archived <> 0 THEN RAISE EXCEPTION 'Archived an unexpired replay'; END IF;
    UPDATE critical.responses SET recorded_at=now()-interval '2 days' WHERE request_key='archive-test';
    SELECT moved INTO archived FROM critical.receipt_retention_archive(30,1);
    IF archived <> 1 OR NOT EXISTS (SELECT FROM critical.evidence WHERE command_id=command)
        OR NOT EXISTS (SELECT FROM market.receipts WHERE request_key='archive-test' AND expected=3)
        OR EXISTS (SELECT FROM critical.commands WHERE command_id=command)
    THEN RAISE EXCEPTION 'Receipt archival lost history or audit evidence'; END IF;

    INSERT INTO critical.commands(tenant,subject,operation,request_key,resource,expected,semantic)
    VALUES ('demo','alice','checkout','archive-test','different-cart',4,critical.fingerprint('',1))
    ON CONFLICT DO NOTHING;
    IF FOUND THEN RAISE EXCEPTION 'Archived key was reused'; END IF;
    SELECT command_bytes INTO stored FROM critical.receipt_retention_storage(0);
    IF stored IS NULL OR stored <= 0 THEN RAISE EXCEPTION 'Storage measurement missing'; END IF;

    UPDATE critical.responses SET recorded_at=now()-interval '2 days' WHERE request_key='cart-retry';
    IF critical.purge_responses(1) <> 1 OR NOT EXISTS
        (SELECT FROM critical.commands WHERE request_key='cart-retry')
    THEN RAISE EXCEPTION 'Response expiry must preserve the receipt'; END IF;
    IF has_function_privilege('shop','critical.receipt_retention_archive(integer,integer)','EXECUTE')
        OR has_function_privilege('shop','critical.purge_responses(integer)','EXECUTE')
    THEN RAISE EXCEPTION 'Shop may not run owner maintenance'; END IF;
END $$;
ROLLBACK;

BEGIN;
INSERT INTO market.workflow_executions(tenant,id,workflow_id,transaction_id,state,input,context)
VALUES ('demo','undo-test','returns','tx-undo','compensating','{}','{}');
INSERT INTO market.workflow_steps(tenant,execution_id,ordinal,step_id,awaits,status,output,compensation)
VALUES ('demo','undo-test',1,'reserve',false,'done','{}','pending'),
       ('demo','undo-test',2,'authorize',false,'done','{}','pending');
INSERT INTO market.compensations(tenant,workflow_id,execution_id,ordinal,reverse,step_id,effect)
VALUES ('demo','returns','undo-test',2,1,'authorize','void'),
       ('demo','returns','undo-test',1,2,'reserve','release');
DO $$
BEGIN
    BEGIN
        UPDATE market.compensations SET state='running',attempts=1,version=2
            WHERE tenant='demo' AND execution_id='undo-test' AND reverse=2;
        RAISE EXCEPTION 'Compensation skipped an outstanding predecessor';
    EXCEPTION WHEN check_violation THEN NULL; END;
    UPDATE market.compensations SET state='running',attempts=1,version=2
        WHERE tenant='demo' AND execution_id='undo-test' AND reverse=1;
    BEGIN
        UPDATE market.compensations SET state='undone',version=3
            WHERE tenant='demo' AND execution_id='undo-test' AND reverse=1;
        RAISE EXCEPTION 'Compensation settled without an effect';
    EXCEPTION WHEN check_violation THEN NULL; END;
    INSERT INTO market.compensation_effects(tenant,execution_id,step_id,effect)
        VALUES ('demo','undo-test','authorize','void');
    INSERT INTO market.compensation_effects(tenant,execution_id,step_id,effect)
        VALUES ('demo','undo-test','authorize','void') ON CONFLICT DO NOTHING;
    IF FOUND THEN RAISE EXCEPTION 'Effect repeated'; END IF;
    UPDATE market.compensations SET state='undone',version=3
        WHERE tenant='demo' AND execution_id='undo-test' AND reverse=1;
    UPDATE market.compensations SET state='running',attempts=1,version=2
        WHERE tenant='demo' AND execution_id='undo-test' AND reverse=2;
    IF NOT FOUND THEN RAISE EXCEPTION 'Next compensation unavailable'; END IF;
END $$;
ROLLBACK;

DO $$
DECLARE
    width integer;
    batch_tx bigint;
BEGIN
    FOREACH width IN ARRAY ARRAY[1,16] LOOP
        SELECT tx INTO STRICT batch_tx FROM public.option_writes
        WHERE relation_name='option_defs' AND sample=CASE width WHEN 1 THEN 'ob74-one' ELSE 'ob74-b00' END;
        IF (SELECT count(*) FROM public.option_writes WHERE tx=batch_tx) <> 3 OR
           (SELECT count(DISTINCT relation_name) FROM public.option_writes
            WHERE tx=batch_tx AND inserted=width * CASE relation_name WHEN 'option_values' THEN 2 ELSE 1 END) <> 3
        THEN RAISE EXCEPTION 'unexpected option INSERT count or row count at width %', width;
        END IF;
    END LOOP;
END $$;
DROP FUNCTION public.count_option_writes() CASCADE;
DROP TABLE public.option_writes;
