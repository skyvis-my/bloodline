SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE audit (
    tenant text NOT NULL,
    instruction text NOT NULL,
    actor text NOT NULL,
    event text NOT NULL CHECK (event IN ('approved', 'posted')),
    at_time timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, instruction, event),
    FOREIGN KEY (tenant, instruction) REFERENCES instructions (tenant, id)
);

CREATE FUNCTION reject_audit_mutation() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'audit is append-only';
END;
$$;

CREATE TRIGGER audit_append_only
BEFORE UPDATE OR DELETE OR TRUNCATE ON audit
FOR EACH STATEMENT EXECUTE FUNCTION reject_audit_mutation();
