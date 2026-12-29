DO $$
BEGIN
    IF ledger.post('immutable', 'transfer', 'USD', 'cash', 'sales', 125) IS NULL THEN
        RAISE EXCEPTION 'Posting must return a journal ID';
    END IF;

    BEGIN
        UPDATE ledger.journal SET amount = 126
        WHERE tenant = 'immutable' AND command_id = 'transfer';
        RAISE EXCEPTION 'Updating the journal must raise SQLSTATE 55000';
    EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
    END;

    BEGIN
        DELETE FROM ledger.journal
        WHERE tenant = 'immutable' AND command_id = 'transfer';
        RAISE EXCEPTION 'Deleting from the journal must raise SQLSTATE 55000';
    EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
    END;

    BEGIN
        TRUNCATE ledger.journal;
        RAISE EXCEPTION 'Truncating the journal must raise SQLSTATE 55000';
    EXCEPTION WHEN SQLSTATE '55000' THEN NULL;
    END;

    IF (SELECT amount FROM ledger.journal
        WHERE tenant = 'immutable' AND command_id = 'transfer') IS DISTINCT FROM 125 THEN
        RAISE EXCEPTION 'The original journal entry must remain intact';
    END IF;
END;
$$;
