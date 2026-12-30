
SET search_path = market, pg_catalog;

CREATE UNIQUE INDEX execution_workflow_scope ON market.workflow_executions(tenant,id,workflow_id);
CREATE UNIQUE INDEX execution_step_scope ON market.workflow_steps(tenant,execution_id,ordinal,step_id);

CREATE TABLE market.compensations (
    tenant          text   NOT NULL,
    workflow_id     text   NOT NULL,
    execution_id    text   NOT NULL,
    ordinal         smallint NOT NULL CHECK (ordinal > 0),
    reverse         smallint NOT NULL CHECK (reverse > 0),
    step_id         text   NOT NULL,
    effect          text   NOT NULL,
    state           text   NOT NULL DEFAULT 'pending'
                CHECK (state IN ('pending', 'running', 'undone', 'refused')),
    last_error      text,
    attempts        integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    version         bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at      timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at      timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, execution_id, reverse),
    UNIQUE (tenant, execution_id, step_id),
    UNIQUE (tenant, execution_id, ordinal),
    CHECK (btrim(tenant) <> '' AND btrim(workflow_id) <> '' AND btrim(execution_id) <> ''
        AND btrim(step_id) <> '' AND btrim(effect) <> ''),
    CHECK (attempts > 0 OR state = 'pending'),
    CHECK (state <> 'refused' OR last_error IS NOT NULL),
    CHECK (last_error IS NULL OR (btrim(last_error) <> '' AND length(last_error) <= 512)),
    UNIQUE (tenant,execution_id,step_id,effect),
    FOREIGN KEY (tenant,execution_id,workflow_id) REFERENCES market.workflow_executions(tenant,id,workflow_id),
    FOREIGN KEY (tenant,execution_id,ordinal,step_id) REFERENCES market.workflow_steps(tenant,execution_id,ordinal,step_id)
);

CREATE INDEX compensations_open ON market.compensations (tenant, execution_id, reverse)
    WHERE state <> 'undone';

CREATE FUNCTION market.compensations_pin() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.tenant IS DISTINCT FROM OLD.tenant
        OR NEW.workflow_id IS DISTINCT FROM OLD.workflow_id
        OR NEW.execution_id IS DISTINCT FROM OLD.execution_id
        OR NEW.ordinal IS DISTINCT FROM OLD.ordinal
        OR NEW.reverse IS DISTINCT FROM OLD.reverse
        OR NEW.step_id IS DISTINCT FROM OLD.step_id
        OR NEW.effect IS DISTINCT FROM OLD.effect THEN
        RAISE EXCEPTION 'compensation identity changed' USING ERRCODE = 'check_violation';
    END IF;
    IF NEW.version <> OLD.version + 1 OR NOT (
        (OLD.state IN ('pending','refused') AND NEW.state='running' AND NEW.attempts=OLD.attempts+1)
        OR (OLD.state='running' AND NEW.state IN ('undone','refused') AND NEW.attempts=OLD.attempts)
    ) THEN RAISE EXCEPTION 'invalid compensation transition' USING ERRCODE='23514'; END IF;
    IF NEW.state='running' AND EXISTS (
        SELECT FROM market.compensations c WHERE c.tenant=NEW.tenant
        AND c.execution_id=NEW.execution_id AND c.reverse<NEW.reverse AND c.state<>'undone'
    ) THEN RAISE EXCEPTION 'earlier compensation outstanding' USING ERRCODE='23514'; END IF;
    IF NEW.state='undone' AND NOT EXISTS (
        SELECT FROM market.compensation_effects e WHERE e.tenant=NEW.tenant
        AND e.execution_id=NEW.execution_id AND e.step_id=NEW.step_id AND e.effect=NEW.effect
    ) THEN RAISE EXCEPTION 'compensation missing effect' USING ERRCODE='23514'; END IF;
    IF NEW.state<>'refused' THEN NEW.last_error := NULL; END IF;
    NEW.updated_at := CURRENT_TIMESTAMP;
    RETURN NEW;
END $$;
CREATE TRIGGER compensations_pin BEFORE UPDATE ON market.compensations
    FOR EACH ROW EXECUTE FUNCTION market.compensations_pin();

CREATE TABLE market.compensation_effects (
    tenant        text   NOT NULL,
    execution_id  text   NOT NULL,
    step_id       text   NOT NULL,
    effect        text   NOT NULL,
    applied_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, execution_id, step_id, effect),
    CHECK (btrim(tenant) <> '' AND btrim(execution_id) <> '' AND btrim(step_id) <> ''
        AND btrim(effect) <> ''),
    FOREIGN KEY (tenant, execution_id, step_id, effect)
        REFERENCES market.compensations(tenant, execution_id, step_id, effect)
);
