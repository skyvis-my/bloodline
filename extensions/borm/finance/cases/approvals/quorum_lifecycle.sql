INSERT INTO hp.approval_policies VALUES ('t','MYR',1,400,2,3600);
INSERT INTO hp.instructions (tenant,id,maker,src,dst,currency,amount)
VALUES ('t','refund','maker','b','a','MYR',400);
DO $$
BEGIN
    IF hp.reserve('t','h','a',400,clock_timestamp()+interval '1 hour') IS DISTINCT FROM 'reserved' THEN
        RAISE EXCEPTION 'hold fixture failed';
    END IF;
    IF hp.approve('t','i','checker') IS DISTINCT FROM 'pending' THEN
        RAISE EXCEPTION 'first capture vote did not wait';
    END IF;
    IF hp.capture('t','h','i','maker','capture') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'premature capture accepted';
    END IF;
    IF (SELECT captured FROM hp.holds WHERE id='h') IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'pending vote allowed hold consumption';
    END IF;
    IF hp.approve('t','i','other') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'capture quorum failed';
    END IF;
    IF hp.capture('t','h','i','maker','capture') IS DISTINCT FROM 'captured' THEN
        RAISE EXCEPTION 'approved capture failed';
    END IF;
    IF hp.approve('t','refund','other') IS DISTINCT FROM 'pending' THEN
        RAISE EXCEPTION 'first reversal vote did not wait';
    END IF;
    IF hp.reverse_post('t','i','refund','maker','undo') IS DISTINCT FROM 'denied' THEN
        RAISE EXCEPTION 'premature reversal accepted';
    END IF;
    IF EXISTS (SELECT FROM hp.reversals) THEN
        RAISE EXCEPTION 'pending reversal recorded a link';
    END IF;
    IF hp.approve('t','refund','checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'reversal quorum failed';
    END IF;
    IF hp.reverse_post('t','i','refund','maker','undo') IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'approved reversal failed';
    END IF;
    IF (SELECT balance FROM hp.accounts WHERE id='a') IS DISTINCT FROM 1000 THEN
        RAISE EXCEPTION 'reversal did not restore balance';
    END IF;
END;
$$;
