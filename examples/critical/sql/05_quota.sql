-- Durable quota ledgers. A blank subject is the tenant aggregate row, so one transaction charges the
-- aggregate and the principal it belongs to. Lane 0 is submission and lane 1 is the reserved status
-- capacity; the anonymous health lane stays process-local and is never persisted.
CREATE TABLE hp.quota (
    tenant    text   NOT NULL,
    subject   text   NOT NULL DEFAULT '',
    lane      bigint NOT NULL CHECK (lane = 0 OR lane = 1),
    window_id bigint NOT NULL CHECK (window_id >= 0),
    used      bigint NOT NULL CHECK (used >= 0),
    version   bigint NOT NULL DEFAULT 1 CHECK (version >= 1),
    PRIMARY KEY (tenant, subject, lane),
    CHECK (btrim(tenant) <> '')
);
