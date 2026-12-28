DO $$
DECLARE
    outcome text;
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Original instruction approval failed';
    END IF;
    IF hp.post('t', 'i', 'maker', 'cap-origin') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Original instruction must post before any correction';
    END IF;

    -- Corrections debit the beneficiary, so without this credit an over-cap retry would merely be unfunded.
    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'credit', 'maker', 'a', 'b', 'MYR', 600);
    IF hp.approve('t', 'credit', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Credit instruction approval failed';
    END IF;
    IF hp.post('t', 'credit', 'maker', 'cap-credit') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Credit instruction must post';
    END IF;

    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount) VALUES
        ('t', 'rv1', 'maker', 'b', 'a', 'MYR', 250),
        ('t', 'rv2', 'maker', 'b', 'a', 'MYR', 200),
        ('t', 'rv3', 'maker', 'b', 'a', 'MYR', 150);

    IF hp.approve('t', 'rv1', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'First correction approval failed';
    END IF;
    IF hp.approve('t', 'rv2', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Second correction approval failed';
    END IF;
    IF hp.approve('t', 'rv3', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Third correction approval failed';
    END IF;

    IF hp.reverse_post('t', 'i', 'rv1', 'maker', 'cap-1') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the first 250 correction to post';
    END IF;
    IF (SELECT count(*) FROM hp.reversals WHERE tenant = 't' AND original = 'i') IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.reversals WHERE tenant = 't' AND original = 'i' AND correction = 'rv1')
          IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected exactly one linked correction after the first reversal';
    END IF;
    IF (SELECT count(*) FROM hp.accounts WHERE tenant = 't' AND revision = 3
        AND (id, balance) IN (('a', 250), ('b', 750))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected a=250 and b=750 at revision 3 after the first correction';
    END IF;

    IF hp.reverse_post('t', 'i', 'rv1', 'maker', 'cap-1') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Identical correction retry must replay';
    END IF;
    IF (SELECT count(*) FROM hp.reversals WHERE tenant = 't' AND original = 'i') IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.receipts WHERE tenant = 't' AND instruction = 'rv1') IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'rv1') IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.accounts WHERE tenant = 't' AND revision = 3) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Correction replay must not add links, receipts, legs or revisions';
    END IF;

    -- 250 + 200 exceeds the 400 original while b still holds 750, so funds are not the blocker.
    outcome := hp.reverse_post('t', 'i', 'rv2', 'maker', 'cap-2');
    IF outcome IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Expected the over-cap correction to be denied, got %', outcome;
    END IF;
    IF (SELECT posted FROM hp.instructions WHERE tenant = 't' AND id = 'rv2') IS DISTINCT FROM false
       OR (SELECT approved_by FROM hp.instructions WHERE tenant = 't' AND id = 'rv2') IS DISTINCT FROM 'checker'
       OR EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND request_id = 'cap-2')
       OR EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND instruction = 'rv2')
       OR EXISTS (SELECT 1 FROM hp.journal WHERE tenant = 't' AND instruction = 'rv2')
       OR EXISTS (SELECT 1 FROM hp.reversals WHERE tenant = 't' AND correction = 'rv2')
       OR EXISTS (SELECT 1 FROM hp.audit WHERE tenant = 't' AND instruction = 'rv2' AND event = 'posted')
       OR EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'rv2') THEN
        RAISE EXCEPTION 'Denied correction must stay approved and leave no posting evidence';
    END IF;
    IF (SELECT count(*) FROM hp.accounts WHERE tenant = 't' AND revision = 3
        AND (id, balance) IN (('a', 250), ('b', 750))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Denied correction must preserve balances and revisions';
    END IF;

    -- The rejected 200 must not have consumed any of the cap: 150 is exactly what remains.
    IF hp.reverse_post('t', 'i', 'rv3', 'maker', 'cap-3') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the remaining 150 of the cap to post after a denied correction';
    END IF;

    IF (SELECT count(*) FROM hp.reversals WHERE tenant = 't' AND original = 'i') IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected two linked corrections for the original';
    END IF;
    IF (SELECT sum(ci.amount) FROM hp.reversals AS r
        JOIN hp.instructions AS ci ON ci.tenant = r.tenant AND ci.id = r.correction
        WHERE r.tenant = 't' AND r.original = 'i') IS DISTINCT FROM 400::bigint THEN
        RAISE EXCEPTION 'Cumulative corrections must total the reversed amount of 400';
    END IF;
    IF (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'rv3'
        AND (account, delta) IN (('b', -150), ('a', 150))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected the final correction legs b=-150 and a=150';
    END IF;
    IF (SELECT count(*) FROM hp.accounts WHERE tenant = 't' AND revision = 4
        AND (id, balance) IN (('a', 400), ('b', 600))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected cumulative 400 reversal leaving a=400 and b=600 at revision 4';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 4
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 8
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 4
       OR (SELECT count(*) FROM hp.audit) IS DISTINCT FROM 9 THEN
        RAISE EXCEPTION 'Expected evidence for exactly four postings and five approvals';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'Expected no reconciliation discrepancies after capped corrections';
    END IF;
END $$;
