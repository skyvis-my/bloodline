DO $$
BEGIN
    IF EXISTS (SELECT 1
               FROM (VALUES ('MYR', 2), ('USD', 2), ('EUR', 2), ('SGD', 2), ('JPY', 0), ('KWD', 3))
                   AS wanted(code, scale)
               WHERE NOT EXISTS (SELECT 1 FROM currencies AS c
                                 WHERE c.code = wanted.code AND c.scale = wanted.scale)) THEN
        RAISE EXCEPTION 'Currency registry is missing a seeded currency or scale';
    END IF;
    IF EXISTS (SELECT 1 FROM currencies WHERE scale IS NULL OR scale NOT BETWEEN 0 AND 9) THEN
        RAISE EXCEPTION 'Currency registry holds an out-of-range scale';
    END IF;

    BEGIN
        INSERT INTO currencies (code, scale) VALUES ('ZAZ', 10);
        RAISE EXCEPTION 'Currency registry accepted scale 10';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    BEGIN
        INSERT INTO currencies (code, scale) VALUES ('ZAZ', -1);
        RAISE EXCEPTION 'Currency registry accepted scale -1';
    EXCEPTION WHEN check_violation THEN NULL;
    END;

    BEGIN
        INSERT INTO accounts (tenant, id, currency) VALUES ('t', 'unregistered', 'ZAR');
        RAISE EXCEPTION 'Account accepted an unregistered currency';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    BEGIN
        INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
        VALUES ('t', 'unregistered', 'maker', 'a', 'b', 'ZAR', 400);
        RAISE EXCEPTION 'Instruction accepted an unregistered currency';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;
    BEGIN
        DELETE FROM currencies WHERE code = 'MYR';
        RAISE EXCEPTION 'In-use currency was removed from the registry';
    EXCEPTION WHEN foreign_key_violation THEN NULL;
    END;

    IF EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'unregistered')
       OR EXISTS (SELECT 1 FROM instructions WHERE tenant = 't' AND id = 'unregistered')
       OR EXISTS (SELECT 1 FROM currencies WHERE code = 'ZAZ')
       OR NOT EXISTS (SELECT 1 FROM currencies WHERE code = 'MYR')
       OR (SELECT (balance, revision) FROM accounts WHERE tenant = 't' AND id = 'a')
           IS DISTINCT FROM (1000::bigint, 0::bigint)
       OR (SELECT (balance, revision) FROM accounts WHERE tenant = 't' AND id = 'b')
           IS DISTINCT FROM (0::bigint, 0::bigint) THEN
        RAISE EXCEPTION 'Rejected currency statements left state behind';
    END IF;

    INSERT INTO currencies (code, scale) VALUES ('ZAR', 2);
    INSERT INTO accounts (tenant, id, currency, balance)
    VALUES ('t', 'zar-a', 'ZAR', 700), ('t', 'zar-b', 'ZAR', 0);
    IF (SELECT balance FROM accounts WHERE tenant = 't' AND id = 'zar-a') IS DISTINCT FROM 700::bigint THEN
        RAISE EXCEPTION 'Registering a currency did not admit its accounts';
    END IF;

    INSERT INTO accounts (tenant, id, currency, balance)
    VALUES ('t', 'jpy-a', 'JPY', 1000), ('t', 'jpy-b', 'JPY', 0),
           ('t', 'kwd-a', 'KWD', 1000), ('t', 'kwd-b', 'KWD', 0);
    INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'jpy', 'maker', 'jpy-a', 'jpy-b', 'JPY', 400),
           ('t', 'kwd', 'maker', 'kwd-a', 'kwd-b', 'KWD', 400);

    IF approve('t', 'jpy', 'checker') IS DISTINCT FROM 'approved'
       OR approve('t', 'kwd', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval failed for registered currencies';
    END IF;
    IF post('t', 'jpy', 'maker', 'jpy-key') IS DISTINCT FROM 'posted'
       OR post('t', 'kwd', 'maker', 'kwd-key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Posting failed for registered currencies';
    END IF;

    IF (SELECT balance FROM accounts WHERE tenant = 't' AND id = 'jpy-a') IS DISTINCT FROM 600::bigint
       OR (SELECT balance FROM accounts WHERE tenant = 't' AND id = 'jpy-b') IS DISTINCT FROM 400::bigint
       OR (SELECT balance FROM accounts WHERE tenant = 't' AND id = 'kwd-a') IS DISTINCT FROM 600::bigint
       OR (SELECT balance FROM accounts WHERE tenant = 't' AND id = 'kwd-b') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Declared scale changed the stored minor units';
    END IF;
    IF (SELECT delta FROM journal WHERE tenant = 't' AND instruction = 'jpy' AND account = 'jpy-a')
           IS DISTINCT FROM -400::bigint
       OR (SELECT delta FROM journal WHERE tenant = 't' AND instruction = 'jpy' AND account = 'jpy-b')
           IS DISTINCT FROM 400::bigint
       OR (SELECT delta FROM journal WHERE tenant = 't' AND instruction = 'kwd' AND account = 'kwd-a')
           IS DISTINCT FROM -400::bigint
       OR (SELECT delta FROM journal WHERE tenant = 't' AND instruction = 'kwd' AND account = 'kwd-b')
           IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Journal legs do not match the registered scale amounts';
    END IF;
END $$;
