DO $$
DECLARE
    opening_balance CONSTANT bigint := 9223372036854775807 - 399;
BEGIN
    UPDATE accounts SET balance = opening_balance WHERE tenant = 't' AND id = 'b';
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed before overflow test';
    END IF;

    BEGIN
        PERFORM post('t', 'i', 'maker', 'overflow');
        RAISE EXCEPTION 'Destination credit must exceed bigint by one minor unit';
    EXCEPTION WHEN SQLSTATE '22003' THEN
        NULL;
    END;

    IF NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 1000 AND revision = 0)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = opening_balance AND revision = 0) THEN
        RAISE EXCEPTION 'Overflow must leave both balances and revisions unchanged';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM instructions
                   WHERE tenant = 't' AND id = 'i' AND approved_by = 'checker' AND posted IS FALSE)
       OR NOT EXISTS (SELECT 1 FROM audit
                      WHERE tenant = 't' AND instruction = 'i' AND actor = 'checker' AND event = 'approved')
       OR EXISTS (SELECT 1 FROM audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM receipts)
       OR EXISTS (SELECT 1 FROM journal)
       OR EXISTS (SELECT 1 FROM outbox) THEN
        RAISE EXCEPTION 'Overflow must preserve approval and leave no posting evidence';
    END IF;
END $$;
