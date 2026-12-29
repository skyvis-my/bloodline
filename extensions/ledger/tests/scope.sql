DO $$
BEGIN
    PERFORM ledger.post('scope1', 'post', 'USD', 'cash', 'sales', 125);

    BEGIN
        PERFORM ledger.reverse('scope2', 'reverse', 'post');
        RAISE EXCEPTION 'Reversing a posting from another tenant must raise P0002';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN
        NULL;
    END;

    PERFORM ledger.post('scope2', 'post', 'USD', 'cash', 'sales', 70);
    PERFORM ledger.post('scope1', 'post-eur', 'EUR', 'cash', 'sales', 45);

    IF ledger.balance('scope1', 'USD', 'cash') IS DISTINCT FROM -125 OR
       ledger.balance('scope1', 'USD', 'sales') IS DISTINCT FROM 125 OR
       ledger.balance('scope2', 'USD', 'cash') IS DISTINCT FROM -70 OR
       ledger.balance('scope2', 'USD', 'sales') IS DISTINCT FROM 70 OR
       ledger.balance('scope1', 'EUR', 'cash') IS DISTINCT FROM -45 OR
       ledger.balance('scope1', 'EUR', 'sales') IS DISTINCT FROM 45 THEN
        RAISE EXCEPTION 'Balances must stay separate by tenant and currency when tenants reuse a command ID';
    END IF;

    PERFORM ledger.reverse('scope2', 'reverse', 'post');
    IF ledger.balance('scope2', 'USD', 'cash') IS DISTINCT FROM 0 OR
       ledger.balance('scope2', 'USD', 'sales') IS DISTINCT FROM 0 OR
       ledger.balance('scope1', 'USD', 'cash') IS DISTINCT FROM -125 OR
       ledger.balance('scope1', 'USD', 'sales') IS DISTINCT FROM 125 THEN
        RAISE EXCEPTION 'Reversal must affect only the posting in the requesting tenant';
    END IF;
END;
$$;
