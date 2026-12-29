DO $$
DECLARE
    max_amount CONSTANT bigint := 9223372036854775807;
    retry_id bigint;
BEGIN
    PERFORM ledger.post('overflow', 'limit', 'USD', 'cash', 'sales', max_amount);
    IF ledger.balance('overflow', 'USD', 'cash') IS DISTINCT FROM -max_amount OR
       ledger.balance('overflow', 'USD', 'sales') IS DISTINCT FROM max_amount THEN
        RAISE EXCEPTION 'Posting the maximum bigint amount must preserve both balances exactly';
    END IF;

    BEGIN
        PERFORM ledger.post('overflow', 'extra', 'USD', 'reserve', 'sales', 1);
        RAISE EXCEPTION 'Crediting past the bigint maximum must raise SQLSTATE 22003';
    EXCEPTION WHEN SQLSTATE '22003' THEN
        NULL;
    END;

    IF ledger.balance('overflow', 'USD', 'reserve') IS DISTINCT FROM 0 OR
       ledger.balance('overflow', 'USD', 'sales') IS DISTINCT FROM max_amount THEN
        RAISE EXCEPTION 'Overflow must roll back both sides of the posting';
    END IF;

    PERFORM ledger.post('overflow', 'headroom', 'USD', 'sales', 'cash', 1);
    retry_id := ledger.post('overflow', 'extra', 'USD', 'reserve', 'sales', 1);
    IF retry_id IS NULL OR
       ledger.post('overflow', 'extra', 'USD', 'reserve', 'sales', 1) IS DISTINCT FROM retry_id OR
       ledger.balance('overflow', 'USD', 'reserve') IS DISTINCT FROM -1 OR
       ledger.balance('overflow', 'USD', 'sales') IS DISTINCT FROM max_amount THEN
        RAISE EXCEPTION 'Retry after creating headroom must post exactly once';
    END IF;
END;
$$;
