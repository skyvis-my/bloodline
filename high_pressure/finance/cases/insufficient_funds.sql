DO $$
BEGIN
    INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'j', 'maker', 'b', 'a', 'MYR', 400);

    IF approve('t', 'j', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Return transfer approval failed';
    END IF;
    IF post('t', 'j', 'maker', 'retry') IS DISTINCT FROM 'insufficient' THEN
        RAISE EXCEPTION 'Empty source account must yield insufficient funds';
    END IF;
    IF EXISTS (SELECT 1 FROM receipts) THEN
        RAISE EXCEPTION 'Insufficient funds must not claim a receipt';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM instructions
                   WHERE tenant = 't' AND id = 'j' AND approved_by = 'checker' AND posted IS FALSE)
       OR EXISTS (SELECT 1 FROM journal)
       OR EXISTS (SELECT 1 FROM audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM outbox)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 1000 AND revision = 0)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = 0 AND revision = 0) THEN
        RAISE EXCEPTION 'Insufficient funds must leave the transfer approved and accounts unchanged';
    END IF;

    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Funding transfer approval failed';
    END IF;
    IF post('t', 'i', 'maker', 'fund') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Funding transfer failed';
    END IF;
    IF post('t', 'j', 'maker', 'retry') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Funded retry with the original key must post';
    END IF;
    IF (SELECT instruction FROM receipts
        WHERE tenant = 't' AND actor = 'maker' AND request_id = 'retry') IS DISTINCT FROM 'j' THEN
        RAISE EXCEPTION 'Funded retry must claim the original key for the return transfer';
    END IF;
    IF (SELECT posted FROM instructions WHERE tenant = 't' AND id = 'j') IS DISTINCT FROM TRUE
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 1000 AND revision = 2)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = 0 AND revision = 2) THEN
        RAISE EXCEPTION 'Both transfers must post exactly once and restore the opening balances';
    END IF;
END $$;
