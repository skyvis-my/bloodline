SET LOCAL search_path = hp, pg_catalog, public;
-- Fenced outbox leases. A lease token is issued once and never reused, and every
-- claim advances the row generation so a stale worker can be recognised and refused.
-- Requires the quarantined_at and generation columns from sql/21_recovery.sql.

CREATE TABLE IF NOT EXISTS hp.lease_tokens (
    token text PRIMARY KEY
);

CREATE OR REPLACE FUNCTION hp.claim(p_lease text, p_seconds int)
RETURNS TABLE (tenant text, instruction text)
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
DECLARE
    job hp.outbox%ROWTYPE;
BEGIN
    SELECT * INTO job
    FROM hp.outbox AS o
    WHERE btrim(p_lease) <> '' AND p_seconds BETWEEN 1 AND 3600
      AND o.delivered_at IS NULL
      AND o.quarantined_at IS NULL
      AND o.available_at <= clock_timestamp()
      AND (o.lease_until IS NULL OR o.lease_until <= clock_timestamp())
    ORDER BY o.available_at, o.tenant, o.instruction
    LIMIT 1
    FOR UPDATE SKIP LOCKED;

    IF NOT FOUND THEN
        RETURN;
    END IF;

    -- Consume the token only now that a row is locked, so an idle claim leaves it free.
    -- ON CONFLICT waits for any concurrent issuer of the same token instead of raising.
    INSERT INTO hp.lease_tokens (token) VALUES (p_lease)
    ON CONFLICT (token) DO NOTHING;

    IF NOT FOUND THEN
        RETURN;
    END IF;

    UPDATE hp.outbox AS o
       SET attempts = o.attempts + 1,
           generation = o.generation + 1,
           lease_id = p_lease,
           lease_until = clock_timestamp() + make_interval(secs => p_seconds)
     WHERE o.tenant = job.tenant AND o.instruction = job.instruction;

    RETURN QUERY SELECT job.tenant, job.instruction;
END;
$$;

CREATE OR REPLACE FUNCTION hp.finish(p_tenant text, p_id text, p_lease text)
RETURNS boolean
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
DECLARE
    finished_at timestamptz;
BEGIN
    PERFORM 1
    FROM hp.outbox AS o
    WHERE o.tenant = p_tenant AND o.instruction = p_id
      AND o.delivered_at IS NULL
      AND o.quarantined_at IS NULL
      AND o.lease_id = p_lease
      AND EXISTS (SELECT 1 FROM hp.lease_tokens AS lt WHERE lt.token = p_lease)
    FOR UPDATE;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    finished_at := clock_timestamp();
    UPDATE hp.outbox AS o
       SET delivered_at = finished_at, lease_id = NULL, lease_until = NULL
     WHERE o.tenant = p_tenant AND o.instruction = p_id
       AND o.lease_until > finished_at;

    RETURN FOUND;
END;
$$;
