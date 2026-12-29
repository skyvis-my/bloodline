
SET search_path = market, pg_catalog;

CREATE TABLE market.customer_removals (
    tenant      text    NOT NULL,
    id          text    NOT NULL,
    subject     text    NOT NULL,
    actor       text    NOT NULL,
    email       text    NOT NULL,
    first_name  text,
    last_name   text,
    phone       text,
    memberships jsonb   NOT NULL DEFAULT '[]',
    detached    bigint  NOT NULL DEFAULT 0 CHECK (detached >= 0),
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(subject) <> ''
        AND btrim(actor) <> '' AND btrim(email) <> ''),
    CHECK (jsonb_typeof(memberships) = 'array')
);

CREATE INDEX customer_removals_subject_idx ON market.customer_removals (tenant, subject, created_at DESC, id);

CREATE FUNCTION market.customer_removals_frozen()
RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'market.customer_removals is append-only' USING ERRCODE = 'check_violation';
END $$;

CREATE TRIGGER customer_removals_frozen BEFORE UPDATE OR DELETE ON market.customer_removals
    FOR EACH ROW EXECUTE FUNCTION market.customer_removals_frozen();
