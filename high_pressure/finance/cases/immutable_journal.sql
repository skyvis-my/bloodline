DO $$
BEGIN
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected approval';
    END IF;
    IF post('t', 'i', 'maker', 'request-23') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected posting';
    END IF;

    BEGIN
        UPDATE journal SET delta = -401
        WHERE tenant = 't' AND instruction = 'i' AND account = 'a';
        RAISE EXCEPTION 'Posted debit was mutable';
    EXCEPTION WHEN SQLSTATE '23514' THEN NULL;
    END;

    BEGIN
        DELETE FROM journal
        WHERE tenant = 't' AND instruction = 'i' AND account = 'b';
        RAISE EXCEPTION 'Posted credit was deletable';
    EXCEPTION WHEN SQLSTATE '23514' THEN NULL;
    END;

    -- Flush pending trigger events so TRUNCATE reaches the immutability trigger.
    SET CONSTRAINTS journal_check_insert IMMEDIATE;
    BEGIN
        TRUNCATE journal;
        RAISE EXCEPTION 'Posted journal was truncatable';
    EXCEPTION WHEN SQLSTATE '23514' THEN NULL;
    END;

    IF (SELECT array_agg(delta ORDER BY account) FROM journal
        WHERE tenant = 't' AND instruction = 'i') IS DISTINCT FROM ARRAY[-400, 400]::bigint[] THEN
        RAISE EXCEPTION 'Expected both original journal legs';
    END IF;
END $$;
