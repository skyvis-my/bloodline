DO $$
BEGIN
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Approval before revocation failed';
    END IF;
    IF hp.authorized('t', 'maker', 'post') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Expected the seeded maker to hold post authority';
    END IF;

    UPDATE hp.members SET active = false WHERE tenant = 't' AND actor = 'maker';
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Expected a seeded membership row for t/maker';
    END IF;
    IF hp.post('t', 'i', 'maker', 'maker-key') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Inactive maker posted an approved instruction';
    END IF;

    UPDATE hp.members SET active = true, can_post = false
     WHERE tenant = 't' AND actor = 'maker';
    IF hp.post('t', 'i', 'maker', 'maker-key') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Maker without the post capability posted an approved instruction';
    END IF;

    UPDATE hp.members SET can_post = true, expires_at = clock_timestamp() - interval '1 hour'
     WHERE tenant = 't' AND actor = 'maker';
    IF hp.post('t', 'i', 'maker', 'maker-key') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Maker with an expired membership posted an approved instruction';
    END IF;

    IF hp.approval_valid('t', 'i') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Revoking the maker must not invalidate the checker approval';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.receipts)
       OR EXISTS (SELECT 1 FROM hp.journal)
       OR EXISTS (SELECT 1 FROM hp.outbox)
       OR EXISTS (SELECT 1 FROM hp.audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM hp.instructions WHERE tenant = 't' AND id = 'i' AND posted)
       OR (SELECT count(*) FROM hp.audit
           WHERE tenant = 't' AND instruction = 'i' AND event = 'approved') IS DISTINCT FROM 1
       OR EXISTS (SELECT 1 FROM hp.accounts
                  WHERE tenant = 't'
                    AND (revision <> 0 OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END)) THEN
        RAISE EXCEPTION 'Denied posting by a revoked maker left evidence or changed balances';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM hp.instructions
                   WHERE tenant = 't' AND id = 'i' AND approved_by = 'checker' AND posted IS FALSE) THEN
        RAISE EXCEPTION 'Revoked maker must leave the instruction approved and pending';
    END IF;

    UPDATE hp.members SET expires_at = NULL, active = true, can_post = true
     WHERE tenant = 't' AND actor = 'maker';
    IF hp.post('t', 'i', 'maker', 'maker-key') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Restored maker must post with the key no denial consumed';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1
       OR (SELECT instruction FROM hp.receipts
           WHERE tenant = 't' AND actor = 'maker' AND request_id = 'maker-key') IS DISTINCT FROM 'i'
       OR (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM hp.outbox) IS DISTINCT FROM 1
       OR NOT EXISTS (SELECT 1 FROM hp.accounts WHERE tenant = 't' AND id = 'a'
                      AND balance = 600 AND revision = 1)
       OR NOT EXISTS (SELECT 1 FROM hp.accounts WHERE tenant = 't' AND id = 'b'
                      AND balance = 400 AND revision = 1) THEN
        RAISE EXCEPTION 'Expected exactly one posting after the maker was restored';
    END IF;
END $$;
