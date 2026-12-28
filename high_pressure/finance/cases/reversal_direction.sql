DO $$
DECLARE
    outcome text;
    attempt record;
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Original instruction approval failed';
    END IF;
    IF hp.post('t', 'i', 'maker', 'dir-origin') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Original instruction must post before any correction';
    END IF;

    INSERT INTO hp.accounts (tenant, id, currency) VALUES ('t', 'c', 'MYR');

    -- 'same' repeats the original direction and 'divert' debits the right account but
    -- credits a third one. Both are funded, so only direction can refuse them.
    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount) VALUES
        ('t', 'same', 'maker', 'a', 'b', 'MYR', 400),
        ('t', 'divert', 'maker', 'b', 'c', 'MYR', 400);

    IF hp.approve('t', 'same', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Forward-facing correction approval failed';
    END IF;
    IF hp.approve('t', 'divert', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Diverting correction approval failed';
    END IF;

    FOR attempt IN
        SELECT id, request_key
        FROM (VALUES ('same', 'dir-same'), ('divert', 'dir-divert')) AS attempts (id, request_key)
    LOOP
        outcome := hp.reverse_post('t', 'i', attempt.id, 'maker', attempt.request_key);
        IF outcome IS DISTINCT FROM 'denied' THEN
            RAISE EXCEPTION 'Expected the wrongly directed % correction to be denied, got %',
                attempt.id, outcome;
        END IF;
        IF (SELECT posted FROM hp.instructions WHERE tenant = 't' AND id = attempt.id)
               IS DISTINCT FROM false
           OR (SELECT approved_by FROM hp.instructions WHERE tenant = 't' AND id = attempt.id)
               IS DISTINCT FROM 'checker'
           OR EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND request_id = attempt.request_key)
           OR EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND instruction = attempt.id)
           OR EXISTS (SELECT 1 FROM hp.journal WHERE tenant = 't' AND instruction = attempt.id)
           OR EXISTS (SELECT 1 FROM hp.reversals WHERE tenant = 't' AND correction = attempt.id)
           OR EXISTS (SELECT 1 FROM hp.audit WHERE tenant = 't' AND instruction = attempt.id
                      AND event = 'posted')
           OR EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = attempt.id) THEN
            RAISE EXCEPTION 'Wrongly directed % correction must stay approved and leave no posting evidence',
                attempt.id;
        END IF;
        IF (SELECT count(*) FROM hp.accounts WHERE tenant = 't' AND revision = 1
            AND (id, balance) IN (('a', 600), ('b', 400))) IS DISTINCT FROM 2
           OR EXISTS (SELECT 1 FROM hp.accounts WHERE tenant = 't' AND id = 'c' AND revision > 0) THEN
            RAISE EXCEPTION 'Wrongly directed % correction must preserve balances and revisions',
                attempt.id;
        END IF;
    END LOOP;

    IF hp.reverse_post('t', 'i', 'same', 'maker', 'dir-same') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Repeating a direction refusal with the same key must stay denied';
    END IF;
    IF (SELECT approved_by FROM hp.instructions WHERE tenant = 't' AND id = 'i')
           IS DISTINCT FROM 'checker'
       OR (SELECT posted FROM hp.instructions WHERE tenant = 't' AND id = 'i') IS DISTINCT FROM true
       OR EXISTS (SELECT 1 FROM hp.reversals WHERE tenant = 't' AND original = 'i') THEN
        RAISE EXCEPTION 'Direction refusals must leave the original posted and unlinked';
    END IF;

    -- The refusals may not have consumed any of the original: the full 400 still reverses.
    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'rv', 'maker', 'b', 'a', 'MYR', 400);
    IF hp.approve('t', 'rv', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Opposite correction approval failed';
    END IF;
    IF hp.reverse_post('t', 'i', 'rv', 'maker', 'dir-rv') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the opposite correction to post after the refused ones';
    END IF;
    IF hp.reverse_post('t', 'i', 'rv', 'maker', 'dir-rv') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Identical correction retry must replay';
    END IF;

    IF (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'rv'
        AND (account, delta) IN (('b', -400), ('a', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected the opposite correction legs b=-400 and a=400';
    END IF;
    IF (SELECT count(*) FROM hp.accounts WHERE tenant = 't' AND revision = 2
        AND (id, balance) IN (('a', 1000), ('b', 0))) IS DISTINCT FROM 2
       OR NOT EXISTS (SELECT 1 FROM hp.accounts WHERE tenant = 't' AND id = 'c'
                      AND balance = 0 AND revision = 0) THEN
        RAISE EXCEPTION 'Expected the posted correction to restore a=1000 and b=0 at revision 2';
    END IF;
    IF (SELECT count(*) FROM hp.reversals WHERE tenant = 't' AND original = 'i' AND correction = 'rv')
           IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected exactly one link from the original to the opposite correction';
    END IF;
    IF (SELECT count(*) FROM hp.reversals) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 4
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.audit WHERE tenant = 't' AND event = 'posted') IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.audit WHERE tenant = 't'
           AND instruction IN ('same', 'divert')) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.instructions WHERE tenant = 't' AND posted) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected evidence for the two postings plus the unposted refused corrections';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'Expected no reconciliation discrepancies after a direction refusal';
    END IF;
END $$;
