DO $$
DECLARE
    outcome text;
BEGIN
    -- A 250 hold on the only funded account. Every capture below is affordable from
    -- balance and from hp.available, so only the hold limit can refuse it.
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Seed instruction approval failed';
    END IF;
    IF hp.reserve('t', 'h-cap', 'a', 250, clock_timestamp() + interval '1 hour')
       IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'Hold reservation failed';
    END IF;
    IF hp.available('t', 'a') IS DISTINCT FROM 750 THEN
        RAISE EXCEPTION 'A live 250 hold must reduce available funds from 1000 to 750';
    END IF;

    outcome := hp.capture('t', 'h-cap', 'i', 'maker', 'cap-over');
    IF outcome IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Capturing 400 from a 250 hold must be refused, got %', outcome;
    END IF;
    IF (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 1000
       OR (SELECT revision FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 0
       OR (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 0
       OR (SELECT revision FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Refused over-capture must leave balances and revisions untouched';
    END IF;
    IF (SELECT captured FROM hp.holds WHERE tenant = 't' AND id = 'h-cap') IS DISTINCT FROM 0
       OR (SELECT released FROM hp.holds WHERE tenant = 't' AND id = 'h-cap') IS DISTINCT FROM false
       OR hp.available('t', 'a') IS DISTINCT FROM 750 THEN
        RAISE EXCEPTION 'Refused over-capture must leave the hold unconsumed at 0 of 250';
    END IF;
    IF (SELECT approved_by FROM hp.instructions WHERE tenant = 't' AND id = 'i') IS DISTINCT FROM 'checker'
       OR (SELECT posted FROM hp.instructions WHERE tenant = 't' AND id = 'i') IS DISTINCT FROM false
       OR EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND instruction = 'i')
       OR EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND request_id = 'cap-over')
       OR EXISTS (SELECT 1 FROM hp.journal WHERE tenant = 't' AND instruction = 'i')
       OR EXISTS (SELECT 1 FROM hp.audit WHERE tenant = 't' AND instruction = 'i' AND event = 'posted')
       OR EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'i') THEN
        RAISE EXCEPTION 'Refused over-capture must leave the instruction approved and unposted without evidence';
    END IF;

    -- A capture that fits the remaining hold must still work, so the refusal above
    -- proves a cap and not a dead hold.
    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'pc', 'maker', 'a', 'b', 'MYR', 200);
    IF hp.approve('t', 'pc', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Partial capture instruction approval failed';
    END IF;
    outcome := hp.capture('t', 'h-cap', 'pc', 'maker', 'cap-part');
    IF outcome IS DISTINCT FROM 'captured' THEN
        RAISE EXCEPTION 'Capturing 200 from a 250 hold must succeed, got %', coalesce(outcome, 'null');
    END IF;
    IF (SELECT captured FROM hp.holds WHERE tenant = 't' AND id = 'h-cap') IS DISTINCT FROM 200
       OR hp.available('t', 'a') IS DISTINCT FROM 750 THEN
        RAISE EXCEPTION 'A 200 capture must consume 200 of 250 and leave 50 held';
    END IF;
    IF (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 800
       OR (SELECT revision FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 1
       OR (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 200
       OR (SELECT revision FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'pc'
           AND (account, delta) IN (('a', -200), ('b', 200))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'The accepted capture must debit a to 800 and credit b to 200 once';
    END IF;

    -- Cumulative excess: 400 against the 50 left on the hold.
    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'xc', 'maker', 'a', 'b', 'MYR', 400);
    IF hp.approve('t', 'xc', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Second capture instruction approval failed';
    END IF;
    outcome := hp.capture('t', 'h-cap', 'xc', 'maker', 'cap-rest');
    IF outcome IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Capturing 400 with 50 left on the hold must be refused, got %', outcome;
    END IF;
    IF (SELECT captured FROM hp.holds WHERE tenant = 't' AND id = 'h-cap') IS DISTINCT FROM 200
       OR hp.available('t', 'a') IS DISTINCT FROM 750 THEN
        RAISE EXCEPTION 'Refused over-capture must not consume more of the hold';
    END IF;
    IF (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 800
       OR (SELECT revision FROM hp.accounts WHERE tenant = 't' AND id = 'a') IS DISTINCT FROM 1
       OR (SELECT balance FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 200
       OR (SELECT revision FROM hp.accounts WHERE tenant = 't' AND id = 'b') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Refused over-capture must preserve the accepted capture state';
    END IF;
    IF (SELECT posted FROM hp.instructions WHERE tenant = 't' AND id = 'xc') IS DISTINCT FROM false
       OR EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND instruction = 'xc')
       OR EXISTS (SELECT 1 FROM hp.journal WHERE tenant = 't' AND instruction = 'xc')
       OR EXISTS (SELECT 1 FROM hp.audit WHERE tenant = 't' AND instruction = 'xc' AND event = 'posted')
       OR EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'xc') THEN
        RAISE EXCEPTION 'Refused over-capture must leave no posting evidence for the second instruction';
    END IF;

    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.holds) IS DISTINCT FROM 1
       OR EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'Exactly one capture may have produced evidence';
    END IF;
END $$;
