DO $$
BEGIN
    BEGIN
        INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
        VALUES ('t', 'zero', 'maker', 'a', 'b', 'MYR', 0);
        RAISE EXCEPTION 'accepted a zero transfer';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
        VALUES ('t', 'negative', 'maker', 'a', 'b', 'MYR', -1);
        RAISE EXCEPTION 'accepted a negative transfer';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
        VALUES ('t', 'self', 'maker', 'a', 'a', 'MYR', 1);
        RAISE EXCEPTION 'accepted a transfer to the same account';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
END $$;
