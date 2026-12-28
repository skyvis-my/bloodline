-- Status scope for one maker that owns two instructions: an unused key stays
-- unresolved, the key that posted confirms its own instruction, the same key read
-- against the sibling instruction conflicts, and an actor who is not the maker is
-- denied without disclosing which keys carry receipts. Probing must not move state.
DO $$
DECLARE
    probe text := $q$
        SELECT string_agg(state, '|' ORDER BY state) FROM (
            SELECT 'account:' || id || ':' || balance || ':' || revision AS state
              FROM hp.accounts WHERE tenant = 't'
            UNION ALL
            SELECT 'instruction:' || id || ':' || COALESCE(approved_by, '-') || ':' || posted::text
              FROM hp.instructions WHERE tenant = 't'
            UNION ALL
            SELECT 'receipt:' || actor || ':' || request_id || ':' || instruction
              FROM hp.receipts WHERE tenant = 't'
            UNION ALL
            SELECT 'journal:' || instruction || ':' || account || ':' || delta
              FROM hp.journal WHERE tenant = 't'
            UNION ALL
            SELECT 'audit:' || actor || ':' || event
              FROM hp.audit WHERE tenant = 't'
            UNION ALL
            SELECT 'outbox:' || instruction || ':' || attempts || ':' || (delivered_at IS NULL)::text
              FROM hp.outbox WHERE tenant = 't'
        ) observed
    $q$;
    posted_state text;
    probe_state text;
BEGIN
    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'j', 'maker', 'a', 'b', 'MYR', 400);

    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected approval for the first instruction';
    END IF;
    IF hp.approve('t', 'j', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected approval for the second instruction';
    END IF;

    IF hp.post_status('t', 'i', 'maker', 'scope-1') IS DISTINCT FROM 'unresolved' THEN
        RAISE EXCEPTION 'Expected unresolved status before either instruction posted';
    END IF;
    IF hp.post_status('t', 'j', 'maker', 'scope-1') IS DISTINCT FROM 'unresolved' THEN
        RAISE EXCEPTION 'Expected unresolved status for the second instruction before posting';
    END IF;

    -- Maker binding resolves before any receipt is read, so an approved instruction is
    -- still unreadable by an actor that does not own it.
    IF hp.post_status('t', 'i', 'maker2', 'scope-1') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'A second maker must not read another maker status';
    END IF;
    IF hp.post_status('t', 'i', 'checker', 'scope-1') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'A checker must not read status it cannot post';
    END IF;

    IF hp.post('t', 'i', 'maker', 'scope-1') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the maker to post the first instruction';
    END IF;
    EXECUTE probe INTO posted_state;

    IF hp.post_status('t', 'i', 'maker', 'scope-1') IS DISTINCT FROM 'confirmed' THEN
        RAISE EXCEPTION 'Expected the posting key to confirm its own instruction';
    END IF;
    IF hp.post_status('t', 'j', 'maker', 'scope-1') IS DISTINCT FROM 'conflict' THEN
        RAISE EXCEPTION 'Expected the posting key to conflict on the sibling instruction';
    END IF;
    IF hp.post_status('t', 'i', 'maker', 'scope-2') IS DISTINCT FROM 'unresolved' THEN
        RAISE EXCEPTION 'An unused key must stay unresolved after the instruction posted';
    END IF;
    IF hp.post_status('t', 'i', 'maker2', 'scope-1') IS DISTINCT FROM 'denied'
       OR hp.post_status('t', 'i', 'maker2', 'scope-2') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'A denied probe must not distinguish a key that carries a receipt';
    END IF;

    EXECUTE probe INTO probe_state;
    IF probe_state IS DISTINCT FROM posted_state THEN
        RAISE EXCEPTION 'Status probes moved posting state: % <> %', posted_state, probe_state;
    END IF;

    IF hp.post('t', 'j', 'maker', 'scope-2') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the maker to post the second instruction';
    END IF;
    EXECUTE probe INTO posted_state;

    IF hp.post_status('t', 'j', 'maker', 'scope-2') IS DISTINCT FROM 'confirmed' THEN
        RAISE EXCEPTION 'Expected the second posting key to confirm its own instruction';
    END IF;
    IF hp.post_status('t', 'i', 'maker', 'scope-2') IS DISTINCT FROM 'conflict' THEN
        RAISE EXCEPTION 'Expected the second posting key to conflict on the first instruction';
    END IF;
    IF hp.post_status('t', 'i', 'maker', 'scope-1') IS DISTINCT FROM 'confirmed' THEN
        RAISE EXCEPTION 'The first receipt must stay confirmed for its own instruction';
    END IF;
    IF hp.post_status('t', 'j', 'maker', 'scope-1') IS DISTINCT FROM 'conflict' THEN
        RAISE EXCEPTION 'The first key must keep conflicting on the second instruction';
    END IF;
    IF hp.post_status('t', 'j', 'other', 'scope-2') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'An unrelated member must not read the maker receipt';
    END IF;

    EXECUTE probe INTO probe_state;
    IF probe_state IS DISTINCT FROM posted_state THEN
        RAISE EXCEPTION 'Repeated status probes moved posting state: % <> %', posted_state, probe_state;
    END IF;

    IF (SELECT count(*) FROM hp.receipts WHERE tenant = 't') IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.journal WHERE tenant = 't') IS DISTINCT FROM 4
       OR (SELECT count(*) FROM hp.outbox WHERE tenant = 't') IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.instructions WHERE tenant = 't' AND posted) IS DISTINCT FROM 2
       OR (SELECT (balance, revision) FROM hp.accounts WHERE tenant = 't' AND id = 'a')
           IS DISTINCT FROM (200::bigint, 2::bigint)
       OR (SELECT (balance, revision) FROM hp.accounts WHERE tenant = 't' AND id = 'b')
           IS DISTINCT FROM (800::bigint, 2::bigint) THEN
        RAISE EXCEPTION 'Expected exactly two scoped postings of 400 minor units each';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.discrepancies WHERE tenant = 't') THEN
        RAISE EXCEPTION 'Expected complete posting evidence for both instructions';
    END IF;
END $$;
