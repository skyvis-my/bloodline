\set ON_ERROR_STOP on

DO $$
DECLARE
    original_id bigint;
    journal_count bigint;
BEGIN
    SELECT j.journal_id INTO STRICT original_id
    FROM ledger.journal AS j
    WHERE j.tenant = 'drill' AND j.command_id = 'failover';

    SELECT count(*) INTO journal_count FROM ledger.journal;

    IF ledger.post('drill', 'failover', 'MYR', 'a', 'b', 27) IS DISTINCT FROM original_id THEN
        RAISE EXCEPTION 'Exact failover replay must return the original journal ID';
    END IF;

    BEGIN
        PERFORM ledger.post('drill', 'failover', 'MYR', 'a', 'b', 28);
        RAISE EXCEPTION 'Failover replay with a changed amount must raise SQLSTATE 23505';
    EXCEPTION WHEN unique_violation THEN
        NULL;
    END;

    IF (SELECT count(*) FROM ledger.journal) <> journal_count THEN
        RAISE EXCEPTION 'Failover replay changed the journal row count';
    END IF;
END;
$$;
