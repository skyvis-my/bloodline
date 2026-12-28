-- A posted instruction is corrected by a linked, separately approved opposite instruction, and repeating that call must not reverse twice.
DO $$
DECLARE
    outcome text;
    retry_outcome text;
BEGIN
    IF NOT EXISTS (SELECT 1 FROM hp.instructions
                   WHERE tenant = 't' AND id = 'i' AND maker = 'maker'
                     AND src = 'a' AND dst = 'b' AND currency = 'MYR'
                     AND amount = 400 AND NOT posted) THEN
        RAISE EXCEPTION 'Seed instruction i is missing from the fixture';
    END IF;

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval for the original instruction';
    END IF;
    IF hp.post('t', 'i', 'maker', 'post-i') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the original instruction to post';
    END IF;

    -- The correction mirrors the original direction and is approved on its own.
    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'rev', 'maker', 'b', 'a', 'MYR', 400);
    IF hp.approve('t', 'rev', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval for the correction';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.reversals) THEN
        RAISE EXCEPTION 'A reversal link existed before reverse_post was called';
    END IF;

    outcome := hp.reverse_post('t', 'i', 'rev', 'maker', 'rev-1');
    IF outcome IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the full reversal to succeed, got %', outcome;
    END IF;

    IF (SELECT posted AND approved_by = 'checker' FROM hp.instructions
        WHERE tenant = 't' AND id = 'rev') IS DISTINCT FROM TRUE THEN
        RAISE EXCEPTION 'Expected the correction to be posted with checker approval';
    END IF;
    IF (SELECT count(*) FROM hp.reversals) IS DISTINCT FROM 1
       OR NOT EXISTS (SELECT 1 FROM hp.reversals
                      WHERE tenant = 't' AND original = 'i' AND correction = 'rev') THEN
        RAISE EXCEPTION 'Expected exactly one link from the original to the correction';
    END IF;
    IF (SELECT sum(r.amount)::bigint
          FROM hp.reversals AS v
          JOIN hp.instructions AS r ON r.tenant = v.tenant AND r.id = v.correction
         WHERE v.tenant = 't' AND v.original = 'i') IS DISTINCT FROM 400 THEN
        RAISE EXCEPTION 'Expected the whole MYR 4.00 to be linked against the original';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.instructions
                   WHERE tenant = 't' AND id = 'i' AND posted AND amount = 400
                     AND src = 'a' AND dst = 'b') THEN
        RAISE EXCEPTION 'A reversal must not edit the posted original';
    END IF;
    IF (SELECT count(*) FROM hp.accounts
        WHERE tenant = 't' AND revision = 2
          AND (id, balance) IN (('a', 1000), ('b', 0))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected the full reversal to restore a=1000 and b=0 at revision 2';
    END IF;
    IF (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 4
       OR (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'i'
           AND (account, delta) IN (('a', -400), ('b', 400))) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.journal WHERE tenant = 't' AND instruction = 'rev'
           AND (account, delta) IN (('b', -400), ('a', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected the correction to journal opposite legs beside the original';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 2
       OR (SELECT instruction FROM hp.receipts
           WHERE tenant = 't' AND actor = 'maker' AND request_id = 'rev-1') IS DISTINCT FROM 'rev' THEN
        RAISE EXCEPTION 'Expected one reversal receipt bound to the correction';
    END IF;
    IF (SELECT count(*) FROM hp.audit) IS DISTINCT FROM 4
       OR (SELECT count(*) FROM hp.audit WHERE tenant = 't' AND instruction = 'rev'
           AND event = 'posted' AND actor = 'maker') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected approval and posting evidence for both instructions';
    END IF;
    IF (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 2
       OR NOT EXISTS (SELECT 1 FROM hp.outbox
                      WHERE tenant = 't' AND instruction = 'rev' AND delivered_at IS NULL) THEN
        RAISE EXCEPTION 'Expected one undelivered outbox item for the correction';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.discrepancies) THEN
        RAISE EXCEPTION 'A full reversal must leave complete posting evidence';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.balance_drift) THEN
        RAISE EXCEPTION 'A full reversal must return balances to their journaled projection';
    END IF;

    retry_outcome := hp.reverse_post('t', 'i', 'rev', 'maker', 'rev-1');
    IF retry_outcome IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Identical reversal retry reported % instead of the completed reversal', retry_outcome;
    END IF;
    IF (SELECT count(*) FROM hp.reversals) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 4
       OR (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.audit) IS DISTINCT FROM 4
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Identical reversal retry duplicated reversal evidence';
    END IF;
    IF (SELECT count(*) FROM hp.accounts
        WHERE tenant = 't' AND revision = 2
          AND (id, balance) IN (('a', 1000), ('b', 0))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Identical reversal retry must preserve balances and revisions';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.discrepancies) OR EXISTS (SELECT 1 FROM hp.balance_drift) THEN
        RAISE EXCEPTION 'Identical reversal retry left the ledger unreconciled';
    END IF;
END $$;
