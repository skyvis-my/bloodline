DO $$
BEGIN
    IF controls.propose('t','m','missing','src','dest',1,1,'GBP') IS NOT FALSE
       OR controls.propose('t','m','invalid','src','dest',1,0,'USD') IS NOT FALSE
       OR controls.propose('t','m','empty','src',NULL,1,1,'USD') IS NOT FALSE THEN
        RAISE EXCEPTION 'Missing policy or invalid intent admitted';
    END IF;
    IF EXISTS (SELECT FROM controls.requests) OR EXISTS (SELECT FROM controls.audit) THEN
        RAISE EXCEPTION 'Rejected intent left durable state';
    END IF;
    IF controls.propose('t', 'm', 'lim-over', 'src', 'dest', 1, 1001, 'USD') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Proposal above the per-transfer limit must be denied';
    END IF;

    IF controls.propose('t', 'm', 'lim1', 'src', 'dest', 1, 1000, 'USD') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Proposal at the per-transfer limit must succeed';
    END IF;
    IF controls.approve('t', 'c', 'lim1') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Approval before tightening the limit must succeed';
    END IF;

    UPDATE controls.limits SET per_transfer = 999
    WHERE tenant = 't' AND source = 'src' AND currency = 'USD';
    IF controls.consume('t', 'm', 'lim1', 'src', 'dest', 1, 1000, 'USD') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Consumption must enforce the tightened per-transfer limit';
    END IF;
    UPDATE controls.limits SET per_transfer = 1000
    WHERE tenant = 't' AND source = 'src' AND currency = 'USD';

    IF controls.propose('t', 'm', 'lim2', 'src', 'dest', 1, 1000, 'USD') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'First daily transfer proposal must succeed';
    END IF;
    IF controls.approve('t', 'c', 'lim2') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'First daily transfer approval must succeed';
    END IF;
    IF controls.consume('t', 'm', 'lim2', 'src', 'dest', 1, 1000, 'USD') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Consumption below the daily limit must succeed';
    END IF;

    IF controls.propose('t', 'm', 'lim3', 'src', 'dest', 1, 500, 'USD') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Daily boundary proposal must succeed';
    END IF;
    IF controls.approve('t', 'c', 'lim3') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Daily boundary approval must succeed';
    END IF;
    IF controls.consume('t', 'm', 'lim3', 'src', 'dest', 1, 500, 'USD') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Consumption exactly at the daily limit must succeed';
    END IF;

    IF controls.propose('t', 'm', 'lim4', 'src', 'dest', 1, 1, 'USD') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Proposal within the per-transfer limit must succeed at full daily usage';
    END IF;
    IF controls.approve('t', 'c', 'lim4') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Approval at full daily usage must succeed';
    END IF;
    IF controls.consume('t', 'm', 'lim4', 'src', 'dest', 1, 1, 'USD') IS DISTINCT FROM false THEN
        RAISE EXCEPTION 'Consumption one unit above the daily limit must be denied';
    END IF;
END;
$$;
