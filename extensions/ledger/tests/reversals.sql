DO $$
DECLARE
    posted_id bigint;
    reversal_id bigint;
BEGIN
    posted_id := ledger.post('reversals', 'post', 'USD', 'cash', 'sales', 125);
    IF posted_id IS NULL
        OR ledger.balance('reversals', 'USD', 'cash') IS DISTINCT FROM -125::bigint
        OR ledger.balance('reversals', 'USD', 'sales') IS DISTINCT FROM 125::bigint THEN
        RAISE EXCEPTION 'Posting did not produce a journal ID and the expected balances';
    END IF;

    reversal_id := ledger.reverse('reversals', 'reverse', 'post');
    IF reversal_id IS NULL OR reversal_id = posted_id THEN
        RAISE EXCEPTION 'Reversal did not produce a separate journal ID';
    END IF;
    IF ledger.reverse('reversals', 'reverse', 'post') IS DISTINCT FROM reversal_id THEN
        RAISE EXCEPTION 'Reversal replay changed the journal ID';
    END IF;

    -- The legs match the reversal exactly, but a new posting is a different intent.
    BEGIN
        PERFORM ledger.post('reversals', 'reverse', 'USD', 'sales', 'cash', 125);
        RAISE EXCEPTION 'A posting reused a reversal command';
    EXCEPTION WHEN unique_violation THEN NULL;
    END;

    BEGIN
        PERFORM ledger.reverse('reversals', 'reverse-missing', 'missing');
        RAISE EXCEPTION 'Reversing a missing posting should raise P0002';
    EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL;
    END;
    BEGIN
        PERFORM ledger.reverse('reversals', 'reverse-again', 'post');
        RAISE EXCEPTION 'Reversing a posting with a different command should raise 23505';
    EXCEPTION WHEN SQLSTATE '23505' THEN NULL;
    END;
    BEGIN
        PERFORM ledger.reverse('reversals', 'reverse-reversal', 'reverse');
        RAISE EXCEPTION 'Reversing a reversal should raise 22023';
    EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
    END;

    IF ledger.balance('reversals', 'USD', 'cash') IS DISTINCT FROM 0::bigint
        OR ledger.balance('reversals', 'USD', 'sales') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Reversal did not restore both balances to zero';
    END IF;
END;
$$;
