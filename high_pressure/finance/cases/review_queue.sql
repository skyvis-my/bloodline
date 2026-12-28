-- hp.pending_review must follow every unposted instruction through awaiting, approved and
-- expired, then drop it from the backlog once it posts.
-- Snapshots are the whole view as "tenant/id=state" so stray or duplicated rows surface too.
DO $$
DECLARE
    snap text;
BEGIN
    -- awaiting: the seeded instruction has no approval evidence yet.
    SELECT string_agg(tenant || '/' || id || '=' || state, ',' ORDER BY tenant, id)
      INTO snap FROM hp.pending_review;
    IF snap IS DISTINCT FROM 't/i=awaiting' THEN
        RAISE EXCEPTION 'Expected the unapproved seed to queue as awaiting, got %', snap;
    END IF;
    IF (SELECT count(*) FROM hp.pending_review
        WHERE tenant = 't' AND id = 'i' AND amount = 400 AND currency = 'MYR')
        IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Awaiting backlog row must carry the instruction amount and currency';
    END IF;

    INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)
    VALUES ('t', 'j', 'maker', 'a', 'b', 'MYR', 400);

    SELECT string_agg(tenant || '/' || id || '=' || state, ',' ORDER BY tenant, id)
      INTO snap FROM hp.pending_review;
    IF snap IS DISTINCT FROM 't/i=awaiting,t/j=awaiting' THEN
        RAISE EXCEPTION 'Expected a second awaiting row for t/j, got %', snap;
    END IF;

    -- approved: an approval that is still inside its validity window.
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval on t/i';
    END IF;

    SELECT state INTO snap FROM hp.pending_review WHERE tenant = 't' AND id = 'i';
    IF snap IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected t/i to queue as approved, got %', snap;
    END IF;
    IF hp.approval_valid('t', 'i') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Backlog state must agree with hp.approval_valid on a fresh approval';
    END IF;
    IF (SELECT string_agg(tenant || '/' || id || '=' || state, ',' ORDER BY tenant, id)
        FROM hp.pending_review) IS DISTINCT FROM 't/i=approved,t/j=awaiting' THEN
        RAISE EXCEPTION 'Approving t/i must not disturb other backlog rows, got %',
            (SELECT string_agg(tenant || '/' || id || '=' || state, ',' ORDER BY tenant, id)
             FROM hp.pending_review);
    END IF;

    -- expired: the approval exists but its window has passed, so it authorizes nothing.
    UPDATE hp.approvals
       SET expires_at = now() - interval '1 second'
     WHERE tenant = 't' AND instruction = 'i';

    SELECT state INTO snap FROM hp.pending_review WHERE tenant = 't' AND id = 'i';
    IF snap IS DISTINCT FROM 'expired' THEN
        RAISE EXCEPTION 'Expected t/i to queue as expired, got %', snap;
    END IF;
    IF hp.approval_valid('t', 'i') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Backlog state must agree with hp.approval_valid on an expired approval';
    END IF;
    IF (SELECT count(*) FROM hp.pending_review
        WHERE tenant = 't' AND id = 'i' AND amount = 400 AND currency = 'MYR')
        IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'An expired entry must stay reviewable with its original amount';
    END IF;

    IF hp.post('t', 'i', 'maker', 'queue-expired') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'An expired backlog entry must not authorize posting';
    END IF;
    IF (SELECT state FROM hp.pending_review WHERE tenant = 't' AND id = 'i')
        IS DISTINCT FROM 'expired' THEN
        RAISE EXCEPTION 'A denied post must leave t/i in the backlog as expired, got %',
            (SELECT state FROM hp.pending_review WHERE tenant = 't' AND id = 'i');
    END IF;
    IF EXISTS (SELECT 1 FROM hp.receipts WHERE tenant = 't' AND instruction = 'i')
       OR EXISTS (SELECT 1 FROM hp.journal WHERE tenant = 't' AND instruction = 'i')
       OR EXISTS (SELECT 1 FROM hp.outbox WHERE tenant = 't' AND instruction = 'i')
       OR EXISTS (SELECT 1 FROM hp.audit
                  WHERE tenant = 't' AND instruction = 'i' AND event = 'posted') THEN
        RAISE EXCEPTION 'Denied post against an expired entry wrote evidence for t/i';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.accounts
               WHERE revision <> 0
                  OR balance <> CASE WHEN id = 'a' THEN 1000 ELSE 0 END) THEN
        RAISE EXCEPTION 'Denied post against an expired entry moved balances';
    END IF;

    -- A stale entry cannot be silently refreshed: the recorded approval is immutable, so the
    -- backlog must keep reporting it as expired for every reviewer.
    IF hp.approve('t', 'i', 'other') IS NOT DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'A new approver revived an expired backlog entry';
    END IF;
    IF (SELECT state FROM hp.pending_review WHERE tenant = 't' AND id = 'i')
        IS DISTINCT FROM 'expired' THEN
        RAISE EXCEPTION 'Re-approval must not change the expired state, got %',
            (SELECT state FROM hp.pending_review WHERE tenant = 't' AND id = 'i');
    END IF;
    IF (SELECT approved_by FROM hp.instructions WHERE tenant = 't' AND id = 'i')
        IS DISTINCT FROM 'checker' THEN
        RAISE EXCEPTION 'Expected checker to remain the only recorded approver for t/i';
    END IF;
    IF (SELECT count(*) FROM hp.audit
        WHERE tenant = 't' AND instruction = 'i' AND event = 'approved') IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Rejected re-approval wrote extra approval evidence for t/i';
    END IF;

    -- posted: a real posting removes the instruction from the backlog entirely.
    IF hp.approve('t', 'j', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected checker approval on t/j';
    END IF;
    IF (SELECT string_agg(tenant || '/' || id || '=' || state, ',' ORDER BY tenant, id)
        FROM hp.pending_review) IS DISTINCT FROM 't/i=expired,t/j=approved' THEN
        RAISE EXCEPTION 'Expected t/j approved alongside the stale t/i, got %',
            (SELECT string_agg(tenant || '/' || id || '=' || state, ',' ORDER BY tenant, id)
             FROM hp.pending_review);
    END IF;

    IF hp.post('t', 'j', 'maker', 'queue-posted') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'Control t/j with a live approval could not post';
    END IF;

    IF EXISTS (SELECT 1 FROM hp.pending_review WHERE tenant = 't' AND id = 'j') THEN
        RAISE EXCEPTION 'Posted instruction t/j is still listed in the review backlog';
    END IF;
    SELECT string_agg(tenant || '/' || id || '=' || state, ',' ORDER BY tenant, id)
      INTO snap FROM hp.pending_review;
    IF snap IS DISTINCT FROM 't/i=expired' THEN
        RAISE EXCEPTION 'Expected only the stale t/i to remain queued, got %', snap;
    END IF;
    IF (SELECT count(*) FROM hp.pending_review)
        IS DISTINCT FROM (SELECT count(*) FROM hp.instructions WHERE NOT posted) THEN
        RAISE EXCEPTION 'Backlog must list each unposted instruction once: % rows for % unposted',
            (SELECT count(*) FROM hp.pending_review),
            (SELECT count(*) FROM hp.instructions WHERE NOT posted);
    END IF;
    IF (SELECT count(*) FROM hp.pending_review
        WHERE state NOT IN ('awaiting', 'approved', 'expired')) IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Backlog reported an unexpected state';
    END IF;
    IF (SELECT string_agg(balance::text, ',' ORDER BY id) FROM hp.accounts WHERE tenant = 't')
        IS DISTINCT FROM '600,400' THEN
        RAISE EXCEPTION 'Expected exactly the t/j transfer of MYR 4.00, got %',
            (SELECT string_agg(balance::text, ',' ORDER BY id) FROM hp.accounts WHERE tenant = 't');
    END IF;
END $$;
