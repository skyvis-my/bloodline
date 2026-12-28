INSERT INTO hp.approval_policies VALUES ('t','MYR',1,400,2,120);
INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','small','maker','a','b','MYR',399);
INSERT INTO hp.members (tenant,actor,principal,can_approve) VALUES ('t','alias','c',true);

SET LOCAL ROLE hp_checker;
DO $$
BEGIN
    IF hp.approve('t','small','checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'below-threshold instruction needs one checker';
    END IF;
    IF hp.approve('t','i','checker') IS DISTINCT FROM 'pending' THEN
        RAISE EXCEPTION 'exact threshold did not require quorum';
    END IF;
    IF hp.approve('t','i','alias') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'alias counted as an independent checker';
    END IF;
END;
$$;
RESET ROLE;
DO $$
BEGIN
    IF NOT EXISTS (SELECT FROM hp.pending_review WHERE id='i' AND state='pending'
          AND live_votes=1 AND required_votes=2 AND policy_version=1)
       OR hp.post('t','i','maker','k') IS DISTINCT FROM 'denied'
       OR EXISTS (SELECT FROM hp.audit WHERE instruction='i')
       OR EXISTS (SELECT FROM hp.receipts) THEN
        RAISE EXCEPTION 'incomplete quorum finalized approval or posting';
    END IF;
    IF hp.approve('t','i','other') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'second principal did not complete quorum';
    END IF;
    IF NOT EXISTS (SELECT FROM hp.approval_decisions WHERE instruction='i'
                   AND version=1 AND required=2 AND cardinality(votes)=2)
       OR (SELECT expires_at FROM hp.approvals WHERE instruction='i') IS DISTINCT FROM
          (SELECT min(voted_at)+interval '120 seconds' FROM hp.approval_votes WHERE instruction='i') THEN
        RAISE EXCEPTION 'decision omitted policy or extended the first vote';
    END IF;
    UPDATE hp.members SET active=false WHERE tenant='t' AND actor='checker';
    IF hp.post('t','i','maker','k') IS DISTINCT FROM 'denied'
       OR (SELECT state FROM hp.pending_review WHERE id='i') IS DISTINCT FROM 'revoked' THEN
        RAISE EXCEPTION 'revoked first checker still counted';
    END IF;
    UPDATE hp.members SET active=true WHERE tenant='t' AND actor='checker';
    IF hp.post_verified('t','i','fixture','subject-1','k') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'restored quorum could not post';
    END IF;
    UPDATE hp.members SET principal='new' WHERE tenant='t' AND actor='checker';
    IF hp.post_verified('t','i','fixture','subject-1','k') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'reassigned checker still counted on replay';
    END IF;
END;
$$;
