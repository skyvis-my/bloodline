-- These tables exercise the Critical and Borm helpers on the disposable database.
BEGIN;

CREATE TABLE critical.demo_rows (
    tenant text NOT NULL,
    id text NOT NULL,
    version bigint NOT NULL,
    PRIMARY KEY (tenant, id)
);
CREATE TABLE critical.demo_links (
    tenant text NOT NULL,
    owner_id text NOT NULL,
    item_id text NOT NULL,
    PRIMARY KEY (tenant, owner_id, item_id)
);
GRANT SELECT, INSERT, UPDATE (version), DELETE ON critical.demo_rows TO shop;
GRANT SELECT, INSERT, DELETE ON critical.demo_links TO shop;

CREATE SCHEMA qualification;
GRANT USAGE ON SCHEMA qualification TO shop;
CREATE TABLE qualification.compensations (
    tenant text NOT NULL,
    workflow_id text NOT NULL,
    execution_id text NOT NULL,
    ordinal smallint NOT NULL CHECK (ordinal > 0),
    reverse smallint NOT NULL CHECK (reverse > 0),
    step_id text NOT NULL,
    effect text NOT NULL,
    state text NOT NULL DEFAULT 'pending' CHECK (state IN ('pending', 'running', 'undone', 'refused')),
    last_error text,
    attempts integer NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    PRIMARY KEY (tenant, execution_id, reverse),
    UNIQUE (tenant, execution_id, step_id),
    UNIQUE (tenant, execution_id, ordinal),
    UNIQUE (tenant, execution_id, step_id, effect)
);
CREATE TABLE qualification.compensation_effects (
    tenant text NOT NULL,
    execution_id text NOT NULL,
    step_id text NOT NULL,
    effect text NOT NULL,
    applied_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, execution_id, step_id, effect),
    FOREIGN KEY (tenant, execution_id, step_id, effect)
        REFERENCES qualification.compensations (tenant, execution_id, step_id, effect)
);
GRANT SELECT (tenant, workflow_id, execution_id, ordinal, reverse, step_id, effect, state, attempts, version),
    INSERT (tenant, workflow_id, execution_id, ordinal, reverse, step_id, effect),
    UPDATE (state, attempts, version) ON qualification.compensations TO shop;
GRANT SELECT (tenant, execution_id, step_id, effect),
    INSERT (tenant, execution_id, step_id, effect) ON qualification.compensation_effects TO shop;

COMMIT;
