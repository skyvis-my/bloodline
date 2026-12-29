DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'hp_worker') THEN
        RETURN;
    END IF;

    IF NOT has_function_privilege('hp_worker', 'hp.claim(text,integer)', 'EXECUTE')
       OR NOT has_function_privilege('hp_worker', 'hp.finish(text,text,text)', 'EXECUTE') THEN
        RAISE EXCEPTION 'hp_worker is missing the claim/finish delivery privileges';
    END IF;
    IF has_function_privilege('hp_worker', 'hp.post(text,text,text,text)', 'EXECUTE') THEN
        RAISE EXCEPTION 'hp_worker retains EXECUTE on hp.post';
    END IF;

    INSERT INTO hp.outbox (tenant, instruction) VALUES ('t', 'i');

    SET LOCAL ROLE hp_worker;

    IF (SELECT count(*) FROM hp.claim('worker-lease', 60)
        WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'hp_worker could not claim the due instruction';
    END IF;

    BEGIN
        PERFORM hp.post('t', 'i', 'maker', 'worker-key');
        RAISE EXCEPTION 'hp_worker was permitted to execute hp.post';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;

    IF hp.finish('t', 'i', 'worker-lease') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'hp_worker could not finish its own lease';
    END IF;

    RESET ROLE;

    IF NOT EXISTS (SELECT 1 FROM hp.outbox
                   WHERE tenant = 't' AND instruction = 'i' AND attempts = 1
                     AND delivered_at IS NOT NULL AND lease_id IS NULL AND lease_until IS NULL) THEN
        RAISE EXCEPTION 'Worker delivery did not complete the lease exactly once';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.receipts) OR EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM hp.instructions WHERE tenant = 't' AND id = 'i' AND posted)
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE tenant = 't'
                  AND (revision <> 0 OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END)) THEN
        RAISE EXCEPTION 'Worker delivery changed posting state or balances';
    END IF;
END $$;
