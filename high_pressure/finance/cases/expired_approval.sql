-- An approval whose validity window has passed must no longer authorize posting.
DO $$
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval on t/i';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.approvals
                   WHERE tenant = 't' AND instruction = 'i'
                     AND expires_at > clock_timestamp()) THEN
        RAISE EXCEPTION 'A fresh approval must carry a future expiry';
    END IF;
    IF hp.approval_valid('t', 'i') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Fresh approval on t/i must be valid';
    END IF;

    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'j', 'maker', 'a', 'b', 'MYR', 400);
    IF hp.approve('t', 'j', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval on control t/j';
    END IF;

    UPDATE hp.approvals
       SET expires_at = clock_timestamp() - interval '1 second'
     WHERE tenant = 't' AND instruction = 'i';

    IF hp.approval_valid('t', 'i') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Expired approval on t/i must not be valid';
    END IF;
    IF hp.approval_valid('t', 'j') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Expiry must be confined to the expired approval';
    END IF;

    IF hp.post('t', 'i', 'maker', 'expire-key') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Posting t/i on an expired approval was not denied';
    END IF;
    IF hp.post('t', 'i', 'maker', 'expire-key2') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Retrying t/i with a new key was not denied';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND instruction = 'i') THEN
        RAISE EXCEPTION 'Denied post consumed a maker key for t/i';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.journal WHERE tenant = 't' AND instruction = 'i')
       OR EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'i') THEN
        RAISE EXCEPTION 'Denied post wrote journal or outbox evidence for t/i';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.audit
               WHERE tenant = 't' AND instruction = 'i' AND event = 'posted') THEN
        RAISE EXCEPTION 'Denied post wrote a posted audit event for t/i';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.instructions
                   WHERE tenant = 't' AND id = 'i' AND approved_by = 'checker' AND NOT posted) THEN
        RAISE EXCEPTION 'Expired approval must leave t/i approved and unposted';
    END IF;

    IF hp.post('t', 'j', 'maker', 'live-key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Control t/j with a live approval could not post';
    END IF;
    IF (SELECT string_agg(balance::text, ',' ORDER BY id) FROM hp.accounts WHERE tenant = 't')
        IS DISTINCT FROM '600,400' THEN
        RAISE EXCEPTION 'Expected exactly one MYR 4.00 transfer after the expired denial';
    END IF;
END $$;
