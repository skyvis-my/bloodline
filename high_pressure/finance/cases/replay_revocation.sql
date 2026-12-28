-- Authority withdrawn after a confirmed posting: replay and status are both denied
-- without disclosing the receipt, and no posting state may move.
DO $$
DECLARE
    probe text := $q$
        SELECT string_agg(state, '|' ORDER BY state) FROM (
            SELECT 'account:' || id || ':' || balance || ':' || revision AS state
              FROM hp.accounts WHERE tenant = 't'
            UNION ALL
            SELECT 'instruction:' || id || ':' || approved_by || ':' || posted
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
            SELECT 'outbox:' || instruction || ':' || attempts || ':' || (delivered_at IS NULL)
              FROM hp.outbox WHERE tenant = 't'
        ) observed
    $q$;
    posted_state text;
    revoked_state text;
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval before posting';
    END IF;
    IF hp.post('t', 'i', 'maker', 'revoke-1') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Expected the authorized maker to post';
    END IF;
    IF hp.post_status('t', 'i', 'maker', 'revoke-1') IS DISTINCT FROM 'confirmed' THEN
        RAISE EXCEPTION 'Expected the maker receipt to be confirmed before revocation';
    END IF;
    EXECUTE probe INTO posted_state;
    IF posted_state IS NULL THEN
        RAISE EXCEPTION 'Expected a posting state snapshot to compare denials against';
    END IF;

    UPDATE hp.members SET can_post = false WHERE tenant = 't' AND actor = 'maker';
    IF (SELECT count(*) FROM hp.members
        WHERE tenant = 't' AND actor = 'maker' AND NOT can_post) IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected one maker membership row without posting capability';
    END IF;
    IF hp.authorized('t', 'maker', 'post') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Revoked maker must not hold post authority';
    END IF;

    IF hp.post('t', 'i', 'maker', 'revoke-1') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Revoked maker must not replay its own receipt';
    END IF;
    IF hp.post('t', 'i', 'maker', 'revoke-2') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Revoked maker must not post again with a fresh key';
    END IF;
    IF hp.post_status('t', 'i', 'maker', 'revoke-1') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Revoked maker must not read its own receipt status';
    END IF;
    IF hp.post_status('t', 'i', 'maker', 'never-used') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Revoked status lookup must not distinguish a key with a receipt';
    END IF;

    EXECUTE probe INTO revoked_state;
    IF revoked_state IS DISTINCT FROM posted_state THEN
        RAISE EXCEPTION 'Denied attempts moved posting state: % <> %', posted_state, revoked_state;
    END IF;
    IF (SELECT count(*) FROM hp.receipts WHERE tenant = 't') IS DISTINCT FROM 1
       OR (SELECT count(*) FROM hp.journal WHERE tenant = 't') IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.outbox WHERE tenant = 't') IS DISTINCT FROM 1
       OR (SELECT (balance, revision) FROM hp.accounts WHERE tenant = 't' AND id = 'a')
           IS DISTINCT FROM (600::bigint, 1::bigint)
       OR (SELECT (balance, revision) FROM hp.accounts WHERE tenant = 't' AND id = 'b')
           IS DISTINCT FROM (400::bigint, 1::bigint) THEN
        RAISE EXCEPTION 'Revoked attempts must leave exactly one debit of 400 from account a';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.discrepancies WHERE tenant = 't') THEN
        RAISE EXCEPTION 'Revoked attempts must leave the posting evidence complete';
    END IF;

    UPDATE hp.members SET can_post = true WHERE tenant = 't' AND actor = 'maker';
    IF hp.post('t', 'i', 'maker', 'revoke-1') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Restored maker must replay the preserved receipt';
    END IF;
    IF hp.post_status('t', 'i', 'maker', 'revoke-1') IS DISTINCT FROM 'confirmed' THEN
        RAISE EXCEPTION 'Restored maker must confirm the preserved receipt';
    END IF;

    EXECUTE probe INTO revoked_state;
    IF revoked_state IS DISTINCT FROM posted_state THEN
        RAISE EXCEPTION 'Restored replay moved posting state: % <> %', posted_state, revoked_state;
    END IF;
END $$;
