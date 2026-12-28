-- Readiness must follow the live catalog: journal checks disabled inside this transaction have to fail it, and re-enabling them has to restore it.
DO $$
DECLARE
    readiness boolean;
    journal_state text;
BEGIN
    -- The seeded instruction leaves a deferred journal check queued; apply it before touching trigger state.
    SET CONSTRAINTS ALL IMMEDIATE;

    IF hp.ready() IS DISTINCT FROM true THEN
        SELECT string_agg(t.tgname || '=' || t.tgenabled, ', ' ORDER BY t.tgname)
          INTO journal_state
          FROM pg_catalog.pg_trigger AS t
         WHERE t.tgname IN ('journal_check_insert', 'journal_check_posting')
           AND t.tgconstraint > 0;
        RAISE EXCEPTION 'Seeded schema must report ready (triggers: %)', journal_state;
    END IF;

    ALTER TABLE hp.journal DISABLE TRIGGER journal_check_insert;
    ALTER TABLE hp.instructions DISABLE TRIGGER journal_check_posting;

    readiness := hp.ready();
    IF readiness IS DISTINCT FROM false THEN
        SELECT string_agg(t.tgname || '=' || t.tgenabled, ', ' ORDER BY t.tgname)
          INTO journal_state
          FROM pg_catalog.pg_trigger AS t
         WHERE t.tgname IN ('journal_check_insert', 'journal_check_posting')
           AND t.tgconstraint > 0;
        RAISE EXCEPTION 'Disabled journal checks still reported ready=% (triggers: %)',
            COALESCE(readiness::text, 'null'), journal_state;
    END IF;

    ALTER TABLE hp.journal ENABLE TRIGGER journal_check_insert;
    ALTER TABLE hp.instructions ENABLE TRIGGER journal_check_posting;

    IF EXISTS (SELECT 1 FROM pg_catalog.pg_trigger AS t
               WHERE t.tgname IN ('journal_check_insert', 'journal_check_posting')
                 AND t.tgconstraint > 0 AND t.tgenabled IS DISTINCT FROM 'O') THEN
        RAISE EXCEPTION 'Expected both deferred journal checks enabled again';
    END IF;
    IF hp.ready() IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Readiness did not recover once both journal checks were enabled';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.journal) OR EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.outbox) OR EXISTS (SELECT 1 FROM hp.audit)
       OR EXISTS (SELECT 1 FROM hp.instructions WHERE tenant = 't' AND id = 'i' AND posted)
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE tenant = 't' AND id = 'a' AND balance <> 1000)
       OR EXISTS (SELECT 1 FROM hp.accounts WHERE tenant = 't' AND id = 'b' AND balance <> 0) THEN
        RAISE EXCEPTION 'Readiness checks must not touch posting state';
    END IF;
END $$;

ALTER TABLE hp.approval_votes DISABLE TRIGGER immutable_votes;
SET LOCAL ROLE hp_api;
DO $$
BEGIN
    IF hp.quorum_ready() IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'disabled vote protection still passed Critical startup';
    END IF;
END;
$$;
RESET ROLE;
