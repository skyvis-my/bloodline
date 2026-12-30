CREATE SCHEMA IF NOT EXISTS hp;

CREATE TABLE hp.bl_operations (
    tenant text NOT NULL, workspace text NOT NULL, action bigint NOT NULL, root bigint NOT NULL,
    model text NOT NULL, resources text NOT NULL, policy bigint NOT NULL CHECK (policy > 0),
    version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    PRIMARY KEY (tenant, workspace, action, root)
);
CREATE TABLE hp.bl_grants (
    tenant text NOT NULL, workspace text NOT NULL, action bigint NOT NULL, root bigint NOT NULL,
    lock_token bigint NOT NULL DEFAULT 0, actor bigint NOT NULL, lane text NOT NULL CHECK (lane IN ('read','write','deliver','review')),
    policy bigint NOT NULL, ceiling bigint NOT NULL DEFAULT 0 CHECK (ceiling >= 0),
    expires bigint NOT NULL, delegated boolean NOT NULL DEFAULT false, enabled boolean NOT NULL DEFAULT false,
    PRIMARY KEY (tenant,workspace,action,root,actor,lane),
    FOREIGN KEY (tenant,workspace,action,root) REFERENCES hp.bl_operations
);
CREATE TABLE hp.bl_receipts (
    tenant text NOT NULL, workspace text NOT NULL, action bigint NOT NULL, root bigint NOT NULL,
    actor bigint NOT NULL, request_key bigint NOT NULL, business bigint NOT NULL,
    expected bigint NOT NULL, fingerprint text NOT NULL CHECK (length(fingerprint) = 64),
    PRIMARY KEY (tenant,workspace,action,root,actor,request_key),
    UNIQUE (tenant,workspace,action,root,business),
    FOREIGN KEY (tenant,workspace,action,root) REFERENCES hp.bl_operations
);
CREATE TABLE hp.bl_audit (
    tenant text NOT NULL, workspace text NOT NULL, action bigint NOT NULL, root bigint NOT NULL,
    actor bigint NOT NULL, request_key bigint NOT NULL, business bigint NOT NULL,
    version bigint NOT NULL, policy bigint NOT NULL, decision text NOT NULL,
    recorded_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP
);
CREATE INDEX bl_audit_history ON hp.bl_audit(tenant,workspace,action,root,business,recorded_at);
CREATE TABLE hp.bl_outbox (
    tenant text NOT NULL, workspace text NOT NULL, action bigint NOT NULL, root bigint NOT NULL,
    business bigint NOT NULL, payload text NOT NULL, stage text NOT NULL,
    generation bigint NOT NULL DEFAULT 0, due bigint NOT NULL DEFAULT 0, worker bigint NOT NULL DEFAULT 0,
    compensated boolean NOT NULL DEFAULT false, confirmed boolean NOT NULL DEFAULT false,
    PRIMARY KEY (tenant,workspace,action,root,business),
    FOREIGN KEY (tenant,workspace,action,root,business) REFERENCES hp.bl_receipts(tenant,workspace,action,root,business),
    CHECK (stage IN ('ready','pending','confirmed','declined','review')),
    CHECK (NOT (confirmed AND compensated))
);
CREATE INDEX bl_due ON hp.bl_outbox(tenant,workspace,action,root,due,business)
    WHERE stage IN ('ready','pending');
CREATE INDEX bl_review ON hp.bl_outbox(tenant,workspace,action,root,stage,business) WHERE stage='review';
