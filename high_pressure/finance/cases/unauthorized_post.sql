DO $$
BEGIN
    IF post('t', 'i', 'maker', 'key22') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Posting before approval must be denied';
    END IF;

    IF EXISTS (SELECT 1 FROM receipts) OR EXISTS (SELECT 1 FROM journal)
       OR EXISTS (SELECT 1 FROM audit) OR EXISTS (SELECT 1 FROM outbox)
       OR EXISTS (SELECT 1 FROM instructions WHERE approved_by IS NOT NULL OR posted)
       OR EXISTS (SELECT 1 FROM accounts WHERE revision <> 0
                  OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END) THEN
        RAISE EXCEPTION 'Unapproved post changed fixture state';
    END IF;

    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval';
    END IF;
    IF post('t', 'i', 'maker', 'key22') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Denied attempt must leave the maker key available';
    END IF;
    IF post('t', 'i', 'checker', 'key22') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Checker must not replay the maker receipt';
    END IF;
    IF post('t', 'i', 'maker', 'key22') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Maker must still be able to replay the receipt';
    END IF;

    IF (SELECT count(*) FROM receipts) IS DISTINCT FROM 1
       OR (SELECT balance FROM accounts WHERE id = 'a') IS DISTINCT FROM 600
       OR (SELECT balance FROM accounts WHERE id = 'b') IS DISTINCT FROM 400
       OR EXISTS (SELECT 1 FROM accounts WHERE revision <> 1) THEN
        RAISE EXCEPTION 'Expected one receipt and exactly one transfer';
    END IF;
END $$;
