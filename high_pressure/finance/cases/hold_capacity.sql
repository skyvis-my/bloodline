-- Competing reservations share one per-account capacity budget. Live holds may
-- never exceed the balance they are drawn from, and a declined attempt spends nothing.
DO $$
DECLARE
    deadline CONSTANT timestamptz := now() + interval '1 hour';
BEGIN
    IF hp.available('t', 'a') IS DISTINCT FROM 1000::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Expected unheld capacity a=1000 and b=0';
    END IF;

    IF hp.reserve('t', 'h-over', 'a', 1001, deadline) IS DISTINCT FROM 'insufficient' THEN
        RAISE EXCEPTION 'A single competitor may not reserve more than the account holds';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.holds WHERE tenant = 't' AND id = 'h-over')
       OR hp.available('t', 'a') IS DISTINCT FROM 1000::bigint THEN
        RAISE EXCEPTION 'An over-balance reservation must be declined without spending capacity';
    END IF;

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval of seeded instruction i failed';
    END IF;
    IF hp.post('t', 'i', 'maker', 'cap-1') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Seeded instruction i must post';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 600::bigint
       OR hp.available('t', 'b') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Settled funds must no longer be reservable: expected a=600 and b=400';
    END IF;

    IF hp.reserve('t', 'h1', 'a', 400, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'First competitor could not reserve 400 of the 600 available on a';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 200::bigint THEN
        RAISE EXCEPTION 'Expected 200 of capacity to remain on a after h1';
    END IF;

    IF hp.reserve('t', 'h2', 'a', 201, deadline) IS DISTINCT FROM 'insufficient' THEN
        RAISE EXCEPTION 'Second competitor reserved past the remaining capacity on a';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.holds WHERE tenant = 't' AND id = 'h2')
       OR hp.available('t', 'a') IS DISTINCT FROM 200::bigint
       OR (SELECT amount FROM hp.holds WHERE tenant = 't' AND id = 'h1') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'A declined competing reservation must spend no capacity and disturb no existing hold';
    END IF;

    IF hp.reserve('t', 'h2', 'a', 200, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'A declined hold id must stay free for an in-capacity retry';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Expected the remaining capacity on a to be fully reserved';
    END IF;

    IF hp.reserve('t', 'h3', 'a', 1, deadline) IS DISTINCT FROM 'insufficient' THEN
        RAISE EXCEPTION 'A third competitor reserved against exhausted capacity on a';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.holds WHERE tenant = 't' AND id = 'h3') THEN
        RAISE EXCEPTION 'A declined reservation against exhausted capacity must not create a hold';
    END IF;

    IF hp.reserve('t', 'h4', 'b', 300, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Capacity exhausted on a must not block an independent reservation on b';
    END IF;
    IF hp.available('t', 'b') IS DISTINCT FROM 100::bigint
       OR hp.available('t', 'a') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Reservation on b must use only b capacity: expected a=0 and b=100';
    END IF;

    IF hp.reserve('t', 'h5', 'b', 101, deadline) IS DISTINCT FROM 'insufficient' THEN
        RAISE EXCEPTION 'Reservation on b drew on capacity belonging to another account';
    END IF;
    IF hp.reserve('t', 'h5', 'b', 100, deadline) IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Reservation for the exact remaining capacity on b failed';
    END IF;
    IF hp.available('t', 'b') IS DISTINCT FROM 0::bigint THEN
        RAISE EXCEPTION 'Expected capacity on b to be fully reserved';
    END IF;

    IF (SELECT COALESCE(sum(amount - captured), 0)::bigint FROM hp.holds
         WHERE tenant = 't' AND account = 'a' AND NOT released
           AND (expires_at IS NULL OR expires_at > clock_timestamp())) IS DISTINCT FROM 600::bigint
       OR (SELECT COALESCE(sum(amount - captured), 0)::bigint FROM hp.holds
            WHERE tenant = 't' AND account = 'b' AND NOT released
              AND (expires_at IS NULL OR expires_at > clock_timestamp())) IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Expected live holds of exactly 600 on a and 400 on b';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.accounts AS acc
                WHERE acc.tenant = 't'
                  AND (SELECT COALESCE(sum(h.amount - h.captured), 0) FROM hp.holds AS h
                        WHERE h.tenant = acc.tenant AND h.account = acc.id AND NOT h.released
                          AND (h.expires_at IS NULL OR h.expires_at > clock_timestamp())) > acc.balance) THEN
        RAISE EXCEPTION 'Competing holds must never over-reserve an account';
    END IF;
    IF (SELECT count(*) FROM hp.holds WHERE tenant = 't') IS DISTINCT FROM 4::bigint
       OR EXISTS (SELECT 1 FROM hp.holds
                   WHERE tenant = 't' AND (captured <> 0 OR released OR expires_at <= clock_timestamp())) THEN
        RAISE EXCEPTION 'Expected exactly four live uncaptured holds and no declined reservations recorded';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM hp.accounts
                    WHERE tenant = 't' AND id = 'a' AND balance = 600::bigint AND revision = 1::bigint)
       OR NOT EXISTS (SELECT 1 FROM hp.accounts
                       WHERE tenant = 't' AND id = 'b' AND balance = 400::bigint AND revision = 1::bigint) THEN
        RAISE EXCEPTION 'Competing reservations must not move balances or revisions';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1::bigint
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2::bigint
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 1::bigint
       OR (SELECT count(*) FROM hp.audit WHERE event = 'posted') IS DISTINCT FROM 1::bigint THEN
        RAISE EXCEPTION 'Competing reservations must not post money or leave additional evidence';
    END IF;
END $$;
