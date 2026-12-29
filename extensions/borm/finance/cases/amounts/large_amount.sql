DO $$
DECLARE
    units CONSTANT bigint := 9007199254740993;
BEGIN
    INSERT INTO accounts (tenant, id, currency, balance)
    VALUES ('t', 'large', 'MYR', 9007199254740994);
    INSERT INTO instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'big', 'maker', 'large', 'b', 'MYR', units);

    IF approve('t', 'big', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Bigint approval failed';
    END IF;
    IF post('t', 'big', 'maker', 'big-key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Bigint posting failed';
    END IF;

    IF (SELECT balance FROM accounts WHERE tenant = 't' AND id = 'large') IS DISTINCT FROM 1
       OR (SELECT balance FROM accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM units THEN
        RAISE EXCEPTION 'Bigint posting lost precision in account balances';
    END IF;
    IF (SELECT delta FROM journal WHERE tenant = 't' AND instruction = 'big' AND account = 'large') IS DISTINCT FROM -units
       OR (SELECT delta FROM journal WHERE tenant = 't' AND instruction = 'big' AND account = 'b') IS DISTINCT FROM units THEN
        RAISE EXCEPTION 'Bigint posting lost precision in journal entries';
    END IF;
END $$;
