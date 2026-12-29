SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE hp.redrives (
    tenant text NOT NULL,
    instruction text NOT NULL,
    actor text NOT NULL,
    reason text NOT NULL,
    at_time timestamptz NOT NULL DEFAULT clock_timestamp(),
    PRIMARY KEY (tenant, instruction, actor, at_time),
    FOREIGN KEY (tenant, instruction) REFERENCES hp.instructions (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(instruction) <> '' AND btrim(actor) <> ''),
    CHECK (btrim(reason) <> '')
);

CREATE FUNCTION hp.reject_redrive_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'redrive evidence is immutable';
END;
$$;

CREATE TRIGGER redrives_append_only
BEFORE UPDATE OR DELETE OR TRUNCATE ON hp.redrives
FOR EACH STATEMENT EXECUTE FUNCTION hp.reject_redrive_change();

CREATE FUNCTION hp.redrive(p_tenant text, p_id text, p_operator text, p_reason text)
RETURNS boolean
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
BEGIN
    IF p_tenant IS NULL OR btrim(p_tenant) = ''
       OR p_id IS NULL OR btrim(p_id) = ''
       OR p_operator IS NULL OR btrim(p_operator) = ''
       OR p_reason IS NULL OR btrim(p_reason) = '' THEN
        RETURN false;
    END IF;

    IF hp.authorized(p_tenant, p_operator, 'approve') IS DISTINCT FROM true THEN
        RETURN false;
    END IF;

    -- Clearing the lease forces the next claim to carry a fresh fencing token.
    UPDATE hp.outbox
       SET failures = 0,
           quarantined_at = NULL,
           lease_id = NULL,
           lease_until = NULL,
           available_at = clock_timestamp()
     WHERE tenant = p_tenant AND instruction = p_id
       AND quarantined_at IS NOT NULL;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    INSERT INTO hp.redrives (tenant, instruction, actor, reason, at_time)
    VALUES (p_tenant, p_id, p_operator, p_reason, clock_timestamp());

    RETURN true;
END;
$$;
