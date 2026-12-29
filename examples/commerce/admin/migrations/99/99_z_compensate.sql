
SET search_path = market, pg_catalog;

CREATE TABLE market.workflow_step_effects (
    tenant       text   NOT NULL,
    workflow_id  text   NOT NULL,
    step_id      text   NOT NULL,
    effect       text   NOT NULL,
    kind         text   NOT NULL CHECK (kind IN ('local', 'external')),
    PRIMARY KEY (tenant, workflow_id, step_id),
    CHECK (tenant ~ '^[A-Za-z0-9._:@-]{1,96}$'),
    CHECK (workflow_id ~ '^[A-Za-z0-9._:@-]{1,150}$'),
    CHECK (step_id ~ '^[A-Za-z0-9._:@-]{1,64}$'),
    CHECK (effect ~ '^[A-Za-z0-9._:@-]{1,64}$')
);

CREATE FUNCTION market.queue_compensations(t text, xid text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    run        market.workflow_executions%ROWTYPE;
    standing   integer;
    undoable   integer;
    highest    integer;
    queued     integer;
    lowest     integer;
    added      integer;
    reason     text;
BEGIN
    IF t IS NULL OR xid IS NULL OR btrim(t) = '' OR btrim(xid) = '' THEN RETURN 'invalid'; END IF;

    SELECT * INTO run FROM market.workflow_executions WHERE tenant = t AND id = xid FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;

    IF run.state <> 'failed' THEN RETURN 'skipped'; END IF;

    SELECT count(*),
        coalesce(count(*) FILTER (WHERE e.kind = 'local'), 0),
        coalesce(max(s.ordinal) FILTER (WHERE e.kind = 'local'), 0)
    INTO standing, undoable, highest
    FROM market.workflow_steps s
    LEFT JOIN market.workflow_step_effects e
        ON e.tenant = s.tenant AND e.workflow_id = run.workflow_id AND e.step_id = s.step_id
    WHERE s.tenant = t AND s.execution_id = xid AND s.compensation = 'pending'
        AND NOT EXISTS (SELECT FROM market.compensations c
            WHERE c.tenant = s.tenant AND c.execution_id = s.execution_id
                AND (c.step_id = s.step_id OR c.ordinal = s.ordinal));

    IF standing = 0 THEN RETURN 'skipped'; END IF;

    SELECT coalesce(count(*), 0), coalesce(min(c.ordinal), 0)
    INTO queued, lowest
    FROM market.compensations c
    WHERE c.tenant = t AND c.execution_id = xid AND c.workflow_id = run.workflow_id;

    IF EXISTS (SELECT FROM market.workflow_steps s
        WHERE s.tenant = t AND s.execution_id = xid AND s.status = 'running') THEN
        reason := 'a step has no reported outcome';
    ELSIF undoable < standing THEN
        reason := 'a standing effect is not a declared local undo';
    ELSIF queued > 0 AND highest >= lowest THEN
        reason := 'a standing effect joins ahead of work already queued';
    ELSIF queued + standing > 32767 THEN
        reason := 'undo plan is too long to number';
    END IF;

    IF reason IS NOT NULL THEN
        IF NOT EXISTS (SELECT FROM market.workflow_step_events e
            WHERE e.tenant = t AND e.execution_id = xid
                AND e.event_type = 'compensation_failed' AND e.step_id IS NULL) THEN
            INSERT INTO market.workflow_step_events(tenant,execution_id,event_type,payload)
            VALUES (t,xid,'compensation_failed',
                jsonb_build_object('reason',reason,'outstanding',standing));
        END IF;
        RETURN 'refused';
    END IF;

    WITH plan AS (
        SELECT s.ordinal, s.step_id, e.effect, row_number() OVER (ORDER BY s.ordinal DESC) AS n
        FROM market.workflow_steps s
        JOIN market.workflow_step_effects e
            ON e.tenant = s.tenant AND e.workflow_id = run.workflow_id AND e.step_id = s.step_id
        WHERE s.tenant = t AND s.execution_id = xid AND s.compensation = 'pending' AND e.kind = 'local'
            AND NOT EXISTS (SELECT FROM market.compensations c
                WHERE c.tenant = s.tenant AND c.execution_id = s.execution_id
                    AND (c.step_id = s.step_id OR c.ordinal = s.ordinal))
    )
    INSERT INTO market.compensations(tenant,workflow_id,execution_id,ordinal,reverse,step_id,effect)
    SELECT t,run.workflow_id,xid,p.ordinal,queued + p.n,p.step_id,p.effect FROM plan p;
    GET DIAGNOSTICS added = ROW_COUNT;

    INSERT INTO market.workflow_step_events(tenant,execution_id,event_type,payload)
    VALUES (t,xid,'compensation_started',jsonb_build_object('queued',added));
    RETURN 'applied';
END $$;

CREATE FUNCTION market.compensation_queue() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
BEGIN
    IF NEW.state = 'failed' THEN
        PERFORM market.queue_compensations(NEW.tenant,NEW.id);
    END IF;
    RETURN NEW;
END $$;
CREATE TRIGGER compensation_queue AFTER UPDATE ON market.workflow_executions
    FOR EACH ROW EXECUTE FUNCTION market.compensation_queue();

REVOKE ALL ON FUNCTION market.queue_compensations(text,text) FROM PUBLIC;
