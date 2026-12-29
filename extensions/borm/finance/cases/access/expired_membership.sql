DO $$
BEGIN
    INSERT INTO hp.members (tenant, actor, can_post, can_approve, active, expires_at, principal)
    VALUES ('t', 'maker', true, false, true, NULL, 'maker'),
           ('t', 'other', false, true, true, NULL, 'other'),
           ('t', 'checker', false, true, true, now() - interval '1 second', 'checker')
    ON CONFLICT (tenant, actor) DO UPDATE
       SET can_post = excluded.can_post,
           can_approve = excluded.can_approve,
           active = excluded.active,
           expires_at = excluded.expires_at;

    IF hp.authorized('t', 'checker', 'approve') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Expired checker membership must not grant approval authority';
    END IF;
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Approval by an expired checker membership must be denied';
    END IF;
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Repeat approval by an expired checker membership must stay denied';
    END IF;

    IF EXISTS (SELECT 1 FROM receipts) OR EXISTS (SELECT 1 FROM journal)
       OR EXISTS (SELECT 1 FROM audit) OR EXISTS (SELECT 1 FROM outbox)
       OR EXISTS (SELECT 1 FROM instructions WHERE approved_by IS NOT NULL OR posted)
       OR EXISTS (SELECT 1 FROM accounts WHERE revision <> 0
                  OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END) THEN
        RAISE EXCEPTION 'Denied expired approval changed fixture state';
    END IF;
END $$;

DO $$
BEGIN
    UPDATE hp.members SET expires_at = now() + interval '1 hour'
     WHERE tenant = 't' AND actor = 'checker';

    IF hp.authorized('t', 'checker', 'approve') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Unexpired checker membership must grant approval authority';
    END IF;
    IF approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Checker must approve once the membership expiry is lifted';
    END IF;

    IF (SELECT approved_by FROM instructions WHERE tenant = 't' AND id = 'i')
        IS DISTINCT FROM 'checker'
       OR EXISTS (SELECT 1 FROM instructions WHERE posted)
       OR (SELECT count(*) FROM audit WHERE event = 'approved' AND actor = 'checker')
          IS DISTINCT FROM 1
       OR EXISTS (SELECT 1 FROM audit WHERE event = 'posted')
       OR EXISTS (SELECT 1 FROM receipts) OR EXISTS (SELECT 1 FROM journal)
       OR EXISTS (SELECT 1 FROM outbox)
       OR EXISTS (SELECT 1 FROM accounts WHERE revision <> 0
                  OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END) THEN
        RAISE EXCEPTION 'Expected only the checker approval event after reactivation';
    END IF;
END $$;

DO $$
BEGIN
    UPDATE hp.members SET expires_at = now() - interval '1 second'
     WHERE tenant = 't' AND actor = 'checker';

    IF post('t', 'i', 'maker', 'key24') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'Approved instruction must not post while the checker membership is expired';
    END IF;

    IF EXISTS (SELECT 1 FROM receipts) OR EXISTS (SELECT 1 FROM journal)
       OR EXISTS (SELECT 1 FROM outbox)
       OR EXISTS (SELECT 1 FROM instructions WHERE posted)
       OR EXISTS (SELECT 1 FROM accounts WHERE revision <> 0
                  OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END)
       OR (SELECT count(*) FROM audit WHERE event = 'approved') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Posting with an expired checker membership moved money';
    END IF;
END $$;

DO $$
BEGIN
    UPDATE hp.members SET expires_at = NULL WHERE tenant = 't' AND actor = 'checker';

    IF post('t', 'i', 'maker', 'key24') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Denied attempt must leave the maker key available once the checker is live';
    END IF;
    IF post('t', 'i', 'maker', 'key24') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'Maker must be able to replay the receipt';
    END IF;

    IF (SELECT count(*) FROM accounts WHERE tenant = 't' AND revision = 1
        AND (id, balance) IN (('a', 600), ('b', 400))) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected one transfer of 400 minor units from a to b';
    END IF;
    IF (SELECT count(*) FROM receipts) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM journal) IS DISTINCT FROM 2
       OR (SELECT count(*) FROM outbox) IS DISTINCT FROM 1
       OR (SELECT count(*) FROM audit) IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected one receipt, two journal legs, one outbox item and two audit events';
    END IF;
    IF EXISTS (SELECT 1 FROM discrepancies) THEN
        RAISE EXCEPTION 'Expected no posting discrepancies';
    END IF;
END $$;
