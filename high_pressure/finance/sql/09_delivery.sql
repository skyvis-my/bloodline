SET LOCAL search_path = hp, pg_catalog, public;
CREATE FUNCTION claim(p_lease text, p_seconds int)
RETURNS TABLE (tenant text, instruction text)
LANGUAGE sql AS $$
    WITH due AS (
        SELECT o.tenant, o.instruction
        FROM hp.outbox AS o
        WHERE btrim(p_lease) <> '' AND p_seconds BETWEEN 1 AND 3600
          AND o.delivered_at IS NULL
          AND o.available_at <= clock_timestamp()
          AND (o.lease_until IS NULL OR o.lease_until <= clock_timestamp())
        ORDER BY o.available_at, o.tenant, o.instruction
        LIMIT 1 FOR UPDATE SKIP LOCKED
    )
    UPDATE hp.outbox AS o
    SET attempts = o.attempts + 1,
        lease_id = p_lease,
        lease_until = clock_timestamp() + make_interval(secs => p_seconds)
    FROM due
    WHERE o.tenant = due.tenant AND o.instruction = due.instruction
    RETURNING o.tenant, o.instruction;
$$;

CREATE FUNCTION finish(p_tenant text, p_id text, p_lease text)
RETURNS boolean
LANGUAGE plpgsql AS $$
DECLARE
    finished_at timestamptz;
BEGIN
    PERFORM 1 FROM hp.outbox
    WHERE tenant = p_tenant AND instruction = p_id
      AND delivered_at IS NULL AND lease_id = p_lease
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN false;
    END IF;

    finished_at := clock_timestamp();
    UPDATE hp.outbox
    SET delivered_at = finished_at, lease_id = NULL, lease_until = NULL
    WHERE tenant = p_tenant AND instruction = p_id
      AND lease_until > finished_at;
    RETURN FOUND;
END;
$$;
