SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE outbox (
    tenant text NOT NULL,
    instruction text NOT NULL,
    attempts bigint NOT NULL DEFAULT 0 CHECK (attempts >= 0),
    available_at timestamptz NOT NULL DEFAULT now(),
    lease_until timestamptz,
    lease_id text,
    delivered_at timestamptz,
    PRIMARY KEY (tenant, instruction),
    FOREIGN KEY (tenant, instruction) REFERENCES instructions (tenant, id)
);
