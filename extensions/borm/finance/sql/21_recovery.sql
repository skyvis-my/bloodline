SET LOCAL search_path = hp, pg_catalog, public;
-- Delivery recovery: each recorded failure doubles the wait, and the fifth one removes the item from rotation.
ALTER TABLE hp.outbox ADD COLUMN failures integer NOT NULL DEFAULT 0 CHECK (failures >= 0);
ALTER TABLE hp.outbox ADD COLUMN quarantined_at timestamptz;
ALTER TABLE hp.outbox ADD COLUMN generation bigint NOT NULL DEFAULT 0 CHECK (generation >= 0);

-- The failing lease is discarded, so the same token can never finish or fail the item twice.
CREATE FUNCTION hp.fail_delivery(p_tenant text, p_id text, p_lease text)
RETURNS boolean
LANGUAGE plpgsql
AS $$
DECLARE
    stamp timestamptz;
BEGIN
    PERFORM FROM hp.outbox WHERE tenant=p_tenant AND instruction=p_id AND lease_id=p_lease FOR UPDATE;
    IF NOT FOUND THEN RETURN false; END IF;
    stamp := clock_timestamp();

    UPDATE hp.outbox AS o
       SET failures = o.failures + 1,
           quarantined_at = CASE WHEN o.failures + 1 >= 5 THEN stamp END,
           available_at = CASE
                              WHEN o.failures + 1 >= 5 THEN stamp
                              ELSE stamp + CASE o.failures
                                                WHEN 0 THEN interval '1 second'
                                                WHEN 1 THEN interval '2 seconds'
                                                WHEN 2 THEN interval '4 seconds'
                                                WHEN 3 THEN interval '8 seconds'
                                                ELSE interval '16 seconds'
                                            END
                          END,
           lease_id = NULL,
           lease_until = NULL
     WHERE o.tenant = p_tenant AND o.instruction = p_id
       AND o.delivered_at IS NULL
       AND o.quarantined_at IS NULL
       AND o.lease_id = p_lease
       AND o.lease_until > stamp;

    RETURN FOUND;
END;
$$;
