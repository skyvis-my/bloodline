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
        OR NOT EXISTS (SELECT FROM critical.command_history WHERE request_key='archive-test' AND expected=3)
        OR EXISTS (SELECT FROM critical.commands WHERE command_id=command)
    THEN RAISE EXCEPTION 'Receipt archival lost history or audit evidence'; END IF;

    INSERT INTO critical.commands(tenant,subject,operation,request_key,resource,expected,semantic)
    VALUES ('demo','alice','checkout','archive-test','different-cart',4,critical.fingerprint('',1))
    ON CONFLICT DO NOTHING;
    IF FOUND THEN RAISE EXCEPTION 'Archived key was reused'; END IF;
    SELECT command_bytes INTO stored FROM critical.receipt_retention_storage(0);
    IF stored IS NULL OR stored <= 0 THEN RAISE EXCEPTION 'Storage measurement missing'; END IF;

    IF has_function_privilege('shop','critical.receipt_retention_archive(integer,integer)','EXECUTE')
        OR has_function_privilege('shop','critical.receipt_retention_storage(bigint)','EXECUTE')
    THEN RAISE EXCEPTION 'Shop may not run owner maintenance'; END IF;
END $$;
ROLLBACK;
