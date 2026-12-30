
SET search_path = market, pg_catalog;

CREATE TABLE market.workflow_executions (
    tenant          text   NOT NULL,
    id              text   NOT NULL,
    workflow_id     text   NOT NULL,
    transaction_id  text   NOT NULL,
    state           text   NOT NULL
                CHECK (state IN ('pending', 'running', 'waiting', 'compensating',
                                 'succeeded', 'compensated', 'cancelled', 'failed')),
    end_state       text   CHECK (end_state IN ('compensated', 'cancelled')),
    order_id        text,
    input           jsonb  NOT NULL,
    context         jsonb  NOT NULL,
    output          jsonb,
    last_error      text,
    version         bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    created_at      timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at      timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    finished_at     timestamp with time zone,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, workflow_id, transaction_id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(workflow_id) <> ''
        AND btrim(transaction_id) <> ''),
    CHECK (order_id IS NULL OR btrim(order_id) <> ''),
    CHECK (last_error IS NULL OR btrim(last_error) <> ''),
    CHECK (state NOT IN ('succeeded', 'compensated', 'cancelled', 'failed')
        OR finished_at IS NOT NULL),
    CHECK (state IN ('succeeded', 'compensated', 'cancelled', 'failed') OR finished_at IS NULL),
    CHECK (state <> 'succeeded' OR output IS NOT NULL),
    CHECK (state <> 'waiting' OR output IS NULL),
    CHECK (state <> 'failed' OR last_error IS NOT NULL),
    CHECK (end_state IS NULL OR state = 'failed')
);

CREATE INDEX workflow_executions_recent ON market.workflow_executions (tenant, created_at DESC, id);
CREATE INDEX workflow_executions_pair ON market.workflow_executions (tenant, workflow_id, transaction_id);
CREATE INDEX workflow_executions_order ON market.workflow_executions (tenant, order_id)
    WHERE order_id IS NOT NULL;

CREATE TABLE market.workflow_steps (
    tenant               text   NOT NULL,
    execution_id         text   NOT NULL,
    ordinal              smallint NOT NULL CHECK (ordinal > 0),
    step_id              text   NOT NULL,
    awaits               boolean NOT NULL,
    status               text   NOT NULL
                     CHECK (status IN ('pending', 'running', 'waiting', 'done', 'failed')),
    output               jsonb,
    error                text,
    compensation         text   NOT NULL
                     CHECK (compensation IN ('none', 'pending', 'failed', 'done')),
    compensation_error   text,
    invoke_attempts      integer NOT NULL DEFAULT 0 CHECK (invoke_attempts >= 0),
    compensate_attempts  integer NOT NULL DEFAULT 0 CHECK (compensate_attempts >= 0),
    updated_at           timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, execution_id, ordinal),
    UNIQUE (tenant, execution_id, step_id),
    CHECK (btrim(step_id) <> ''),
    CHECK (status <> 'waiting' OR awaits),
    CHECK (status <> 'failed' OR error IS NOT NULL),
    CHECK (status = 'failed' OR error IS NULL),
    CHECK (status <> 'done' OR output IS NOT NULL),
    CHECK (status = 'done' OR output IS NULL),
    CHECK (compensation <> 'failed' OR compensation_error IS NOT NULL),
    CHECK (compensation = 'none' OR status = 'done'),
    CHECK (compensation <> 'done' OR compensate_attempts > 0),
    CHECK (compensation = 'none' OR compensation = 'pending' OR compensate_attempts > 0),
    FOREIGN KEY (tenant, execution_id) REFERENCES market.workflow_executions(tenant, id)
);

CREATE TABLE market.workflow_step_events (
    seq          bigserial PRIMARY KEY,
    tenant       text   NOT NULL,
    execution_id text   NOT NULL,
    event_type   text   NOT NULL
                 CHECK (event_type IN ('run_started', 'step_started', 'step_waiting', 'step_completed',
                                       'step_failed', 'compensation_started', 'compensation_completed',
                                       'compensation_failed', 'run_finished')),
    step_id      text,
    payload      jsonb,
    created_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (btrim(tenant) <> '' AND btrim(execution_id) <> '' AND btrim(event_type) <> ''),
    CHECK (step_id IS NULL OR btrim(step_id) <> ''),
    FOREIGN KEY (tenant, execution_id) REFERENCES market.workflow_executions(tenant, id)
);

CREATE INDEX workflow_step_events_run ON market.workflow_step_events (tenant, execution_id, seq);

CREATE TABLE market.workflow_reviews (
    tenant        text   NOT NULL,
    execution_id  text   NOT NULL,
    order_id      text   NOT NULL,
    stage         text   NOT NULL CHECK (stage IN ('open', 'decided')),
    decision      text   CHECK (decision IN ('approved', 'rejected')),
    based_on      text,
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    decided_at    timestamp with time zone,
    PRIMARY KEY (tenant, execution_id),
    CHECK (btrim(tenant) <> '' AND btrim(order_id) <> ''),
    CHECK (based_on IS NULL OR btrim(based_on) <> ''),
    CHECK (based_on IS NULL OR based_on <> execution_id),
    CHECK ((stage = 'decided') = (decision IS NOT NULL)),
    CHECK ((stage = 'decided') = (decided_at IS NOT NULL)),
    FOREIGN KEY (tenant, execution_id) REFERENCES market.workflow_executions(tenant, id),
    FOREIGN KEY (tenant, order_id) REFERENCES market.orders(tenant, id)
);

CREATE UNIQUE INDEX workflow_reviews_open ON market.workflow_reviews (tenant, order_id)
    WHERE stage = 'open';
CREATE UNIQUE INDEX workflow_reviews_standing ON market.workflow_reviews (tenant, order_id)
    WHERE stage = 'decided';
