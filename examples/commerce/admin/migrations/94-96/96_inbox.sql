
SET search_path = critical, pg_catalog;

CREATE TABLE critical.inbox (
    tenant     text   NOT NULL,
    consumer   text   NOT NULL,
    event_id   text   NOT NULL,
    digest     bytea  NOT NULL,
    applied_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (tenant, consumer, event_id),
    CHECK (btrim(tenant) <> '' AND btrim(consumer) <> '' AND btrim(event_id) <> ''),
    CHECK (octet_length(tenant) <= 96 AND octet_length(consumer) <= 150 AND octet_length(event_id) <= 150)
);

CREATE INDEX inbox_age_idx ON critical.inbox (applied_at);

CREATE FUNCTION critical.retire_inbox(t text, subscriber text, before_time timestamptz, batch_size integer)
RETURNS integer LANGUAGE plpgsql SET search_path=pg_catalog AS $$
DECLARE removed integer;
BEGIN
    IF before_time IS NULL OR before_time >= statement_timestamp()
       OR batch_size IS NULL OR batch_size NOT BETWEEN 1 AND 1000 THEN
        RAISE EXCEPTION 'invalid inbox retirement window' USING ERRCODE='22023';
    END IF;
    WITH oldest AS (
        SELECT tenant,consumer,event_id FROM critical.inbox
        WHERE tenant=t AND consumer=subscriber AND applied_at<before_time
        ORDER BY applied_at,event_id LIMIT batch_size FOR UPDATE SKIP LOCKED
    )
    DELETE FROM critical.inbox i USING oldest o
    WHERE (i.tenant,i.consumer,i.event_id)=(o.tenant,o.consumer,o.event_id);
    GET DIAGNOSTICS removed = ROW_COUNT;
    RETURN removed;
END $$;
REVOKE ALL ON FUNCTION critical.retire_inbox(text,text,timestamptz,integer) FROM PUBLIC;
