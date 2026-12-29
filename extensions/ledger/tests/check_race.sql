DO $$
BEGIN
    IF (SELECT count(*) FROM ledger.journal WHERE tenant = 'race') <> 202
       OR ledger.balance('race','USD','cash') IS DISTINCT FROM 0
       OR ledger.balance('race','USD','sales') IS DISTINCT FROM 0
       OR EXISTS (SELECT FROM ledger.reconcile('race')) THEN
        RAISE EXCEPTION 'expected one posting and reversal plus 200 opposite transfers';
    END IF;
END
$$;
