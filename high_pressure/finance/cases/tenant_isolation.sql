DO $$
BEGIN
    INSERT INTO accounts (tenant, id, currency, balance, revision)
    VALUES ('u', 'a', 'MYR', 800, 0), ('u', 'b', 'MYR', 50, 0);
    INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('u', 'i', 'maker', 'a', 'b', 'MYR', 250);

    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Tenant t approval failed';
    END IF;
    IF post('t', 'i', 'maker', 'key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Tenant t posting failed';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM instructions WHERE tenant = 'u' AND id = 'i' AND approved_by IS NULL AND posted IS FALSE)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 'u' AND id = 'a' AND balance = 800 AND revision = 0)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 'u' AND id = 'b' AND balance = 50 AND revision = 0)
       OR EXISTS (SELECT 1 FROM receipts WHERE tenant = 'u') THEN
        RAISE EXCEPTION 'Tenant t transfer affected tenant u';
    END IF;

    IF approve('u', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Tenant u approval failed';
    END IF;
    IF post('u', 'i', 'maker', 'key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Tenant u must be able to use the same key independently';
    END IF;
    IF (SELECT count(*) FROM receipts WHERE tenant IN ('t', 'u') AND actor = 'maker'
        AND request_id = 'key' AND instruction = 'i') IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Each tenant must have its own receipt';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'a' AND balance = 600 AND revision = 1)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 't' AND id = 'b' AND balance = 400 AND revision = 1)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 'u' AND id = 'a' AND balance = 550 AND revision = 1)
       OR NOT EXISTS (SELECT 1 FROM accounts WHERE tenant = 'u' AND id = 'b' AND balance = 300 AND revision = 1) THEN
        RAISE EXCEPTION 'Each transfer must update only its own tenant accounts once';
    END IF;
END $$;
