INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','j','maker','a','b','MYR',100);
INSERT INTO hp.approval_policies VALUES ('t','MYR',1,400,2,600);
DO $$
BEGIN
    IF hp.approve('t','i','checker') IS DISTINCT FROM 'pending'
       OR hp.approve('t','j','checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'failed to stage policy change';
    END IF;
    INSERT INTO hp.approval_policies VALUES ('t','MYR',2,100,2,600);
    IF hp.post('t','j','maker','old') IS DISTINCT FROM 'denied'
       OR (SELECT state FROM hp.pending_review WHERE id='j') IS DISTINCT FROM 'superseded' THEN
        RAISE EXCEPTION 'superseded final approval was honored';
    END IF;
    IF hp.approve('t','i','other') IS DISTINCT FROM 'pending' THEN
        RAISE EXCEPTION 'earlier version contributed to current quorum';
    END IF;
    IF hp.approve('t','i','checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'fresh vote under new policy refused';
    END IF;
    IF EXISTS (SELECT FROM hp.approval_decisions d JOIN hp.approval_votes v ON v.vote=ANY(d.votes)
               WHERE d.instruction='i' AND v.version <> 2) THEN
        RAISE EXCEPTION 'decision includes old votes';
    END IF;
    BEGIN
        DELETE FROM hp.approval_votes WHERE version=1;
        RAISE EXCEPTION 'approval history could be erased';
    EXCEPTION WHEN check_violation THEN NULL;
    END;
    IF hp.post('t','i','maker','new') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'current decision failed';
    END IF;
END;
$$;
