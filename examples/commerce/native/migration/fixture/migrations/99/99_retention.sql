BEGIN;
LOCK TABLE critical.commands IN SHARE ROW EXCLUSIVE MODE;

CREATE TABLE critical.receipt_keys (
    command_id  bigint PRIMARY KEY,
    UNIQUE (tenant, command_id, subject),
    UNIQUE (command_id, tenant, subject, operation, request_key),
    tenant      text   NOT NULL,
    subject     text   NOT NULL,
    operation   text   NOT NULL,
    request_key text   NOT NULL,
    recorded_at timestamp with time zone NOT NULL,
    archived_at timestamp with time zone,
    UNIQUE (tenant, subject, operation, request_key),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(operation) <> ''
        AND btrim(request_key) <> ''),
    CHECK (archived_at IS NULL OR archived_at >= recorded_at)
);

CREATE TABLE critical.receipt_archive (
    command_id       bigint NOT NULL,
    tenant           text   NOT NULL,
    subject          text   NOT NULL,
    operation        text   NOT NULL,
    request_key      text   NOT NULL,
    resource         text   NOT NULL,
    expected         bigint NOT NULL,
    semantic         bytea  NOT NULL,
    semantic_version smallint NOT NULL,
    recorded_at      timestamp with time zone NOT NULL,
    archived_at      timestamp with time zone NOT NULL,
    PRIMARY KEY (tenant, subject, operation, request_key),
    UNIQUE (command_id),
    FOREIGN KEY (command_id, tenant, subject, operation, request_key)
        REFERENCES critical.receipt_keys(command_id, tenant, subject, operation, request_key),
    CHECK (btrim(tenant) <> '' AND btrim(subject) <> '' AND btrim(operation) <> ''
        AND btrim(request_key) <> ''),
    CHECK (operation = 'checkout'),
    CHECK (archived_at >= recorded_at)
);

CREATE INDEX receipt_keys_age_idx ON critical.commands (recorded_at, command_id)
    WHERE operation = 'checkout';

INSERT INTO critical.receipt_keys
    (command_id, tenant, subject, operation, request_key, recorded_at)
SELECT command_id, tenant, subject, operation, request_key, recorded_at FROM critical.commands;

ALTER TABLE critical.evidence DROP CONSTRAINT evidence_tenant_command_id_fkey;
ALTER TABLE critical.evidence ADD CONSTRAINT evidence_key_fk
    FOREIGN KEY (tenant,command_id,actor) REFERENCES critical.receipt_keys(tenant,command_id,subject);
DROP INDEX critical.command_tenant;
ALTER TABLE critical.journal DROP CONSTRAINT journal_command_id_fkey;
ALTER TABLE ONLY critical.journal
    ADD CONSTRAINT journal_command_key_fk FOREIGN KEY (command_id)
    REFERENCES critical.receipt_keys(command_id);

CREATE OR REPLACE FUNCTION critical.journal_command() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = critical, pg_catalog AS $$
BEGIN
    INSERT INTO critical.journal (tenant, subject, operation, resource, command_id)
    VALUES (NEW.tenant, NEW.subject, NEW.operation, NEW.resource, NEW.command_id);
    RETURN NEW;
END $$;

CREATE FUNCTION critical.receipt_key_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = critical, pg_catalog AS $$
BEGIN
    INSERT INTO critical.receipt_keys
        (command_id, tenant, subject, operation, request_key, recorded_at)
    VALUES (NEW.command_id, NEW.tenant, NEW.subject, NEW.operation, NEW.request_key, NEW.recorded_at)
    ON CONFLICT (tenant, subject, operation, request_key) DO NOTHING;
    IF NOT FOUND THEN
        PERFORM 1 FROM critical.commands c
        WHERE c.tenant = NEW.tenant AND c.subject = NEW.subject
          AND c.operation = NEW.operation AND c.request_key = NEW.request_key
        FOR KEY SHARE;
        IF NOT FOUND THEN RETURN NULL; END IF;
    END IF;
    RETURN NEW;
END $$;

CREATE TRIGGER receipt_key_guard BEFORE INSERT ON critical.commands
FOR EACH ROW EXECUTE FUNCTION critical.receipt_key_guard();

CREATE FUNCTION critical.receipt_retention_archive(p_retention_days integer, p_batch integer)
RETURNS TABLE(moved bigint, archived_bytes bigint)
LANGUAGE plpgsql SET search_path = critical, pg_catalog AS $$
DECLARE
    v_now timestamptz;
    v_cutoff timestamptz;
    v_ids bigint[];
    v_bytes bigint;
    v_stamp bigint;
BEGIN
    IF NOT COALESCE((SELECT bool_and(pg_has_role(current_user, c.relowner, 'USAGE')) FROM pg_class c
        WHERE c.oid IN ('critical.commands'::regclass, 'critical.receipt_keys'::regclass,
                        'critical.receipt_archive'::regclass)), false) THEN
        RAISE EXCEPTION 'receipt retention archival is owner-only' USING ERRCODE = '42501';
    END IF;
    IF p_retention_days IS NULL OR p_retention_days < 7 OR p_retention_days > 3650 THEN
        RAISE EXCEPTION 'receipt retention window must be between 7 and 3650 days'
            USING ERRCODE = '22023';
    END IF;
    IF p_batch IS NULL OR p_batch < 1 OR p_batch > 200 THEN
        RAISE EXCEPTION 'receipt retention batch must be between 1 and 200 rows'
            USING ERRCODE = '22023';
    END IF;

    v_now := clock_timestamp();
    v_cutoff := v_now - make_interval(days => p_retention_days);

    SELECT array_agg(picked.command_id) INTO v_ids FROM (
        SELECT c.command_id FROM critical.commands c
        JOIN critical.receipt_keys k ON k.command_id = c.command_id
        WHERE c.operation = 'checkout' AND k.archived_at IS NULL
          AND c.recorded_at < v_cutoff
          AND NOT EXISTS (
              SELECT FROM critical.responses r
              WHERE (r.tenant,r.subject,r.operation,r.request_key) =
                    (c.tenant,c.subject,c.operation,c.request_key)
                AND r.recorded_at + r.retention_seconds * interval '1 second' > v_now
          )
        ORDER BY c.recorded_at, c.command_id
        FOR UPDATE OF c SKIP LOCKED
        LIMIT p_batch
    ) picked;

    IF v_ids IS NULL OR cardinality(v_ids) = 0 THEN
        RETURN QUERY SELECT 0::bigint, 0::bigint;
        RETURN;
    END IF;

    SELECT coalesce(sum(octet_length(semantic) + octet_length(resource) + octet_length(tenant)
        + octet_length(subject) + octet_length(operation) + octet_length(request_key)), 0)
    INTO v_bytes FROM critical.commands WHERE command_id = ANY (v_ids);

    INSERT INTO critical.receipt_archive (command_id, tenant, subject, operation, request_key,
        resource, expected, semantic, semantic_version, recorded_at, archived_at)
    SELECT command_id, tenant, subject, operation, request_key,
        resource, expected, semantic, semantic_version, recorded_at, v_now
    FROM critical.commands WHERE command_id = ANY (v_ids);

    UPDATE critical.receipt_keys SET archived_at = v_now
    WHERE command_id = ANY (v_ids) AND archived_at IS NULL;
    GET DIAGNOSTICS v_stamp = ROW_COUNT;
    IF v_stamp <> cardinality(v_ids) THEN
        RAISE EXCEPTION 'retirement stamping diverged from the archived batch'
            USING ERRCODE = 'XX000';
    END IF;

    DELETE FROM critical.commands WHERE command_id = ANY (v_ids);

    RETURN QUERY SELECT cardinality(v_ids)::bigint, v_bytes::bigint;
END $$;

CREATE FUNCTION critical.receipt_retention_storage(p_quota_bytes bigint DEFAULT 0)
RETURNS TABLE(command_rows bigint, command_bytes bigint, command_dead bigint,
    archive_rows bigint, archive_bytes bigint, ledger_rows bigint,
    oldest_seconds bigint, database_bytes bigint, quota_bytes bigint)
LANGUAGE plpgsql SET search_path = critical, pg_catalog AS $$
DECLARE
    v_command oid;
    v_archive oid;
    v_ledger oid;
BEGIN
    IF NOT COALESCE((SELECT bool_and(pg_has_role(current_user, c.relowner, 'USAGE')) FROM pg_class c
        WHERE c.oid IN ('critical.commands'::regclass, 'critical.receipt_keys'::regclass,
                        'critical.receipt_archive'::regclass)), false) THEN
        RAISE EXCEPTION 'receipt retention storage monitoring is owner-only' USING ERRCODE = '42501';
    END IF;
    IF p_quota_bytes IS NULL OR p_quota_bytes < 0 THEN
        RAISE EXCEPTION 'receipt retention storage quota must not be negative'
            USING ERRCODE = '22023';
    END IF;

    v_command := 'critical.commands'::regclass;
    v_archive := 'critical.receipt_archive'::regclass;
    v_ledger := 'critical.receipt_keys'::regclass;

    SELECT greatest(c.reltuples::bigint, 0), pg_total_relation_size(v_command)
    INTO command_rows, command_bytes FROM pg_class c WHERE c.oid = v_command;
    SELECT coalesce(s.n_dead_tup, 0) INTO command_dead
    FROM pg_stat_user_tables s WHERE s.relid = v_command;

    SELECT greatest(a.reltuples::bigint, 0), pg_total_relation_size(v_archive)
    INTO archive_rows, archive_bytes FROM pg_class a WHERE a.oid = v_archive;
    SELECT greatest(k.reltuples::bigint, 0) INTO ledger_rows FROM pg_class k WHERE k.oid = v_ledger;

    SELECT coalesce(floor(EXTRACT(EPOCH FROM clock_timestamp() - min(c.recorded_at)))::bigint, 0)
    INTO oldest_seconds FROM critical.commands c WHERE c.operation = 'checkout';

    RETURN QUERY SELECT command_rows, command_bytes, coalesce(command_dead, 0),
        archive_rows, archive_bytes, ledger_rows, coalesce(oldest_seconds, 0),
        pg_database_size(current_database())::bigint, p_quota_bytes;
END $$;

REVOKE ALL ON TABLE critical.receipt_keys, critical.receipt_archive FROM PUBLIC;
REVOKE ALL ON FUNCTION critical.receipt_retention_archive(integer, integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION critical.receipt_retention_storage(bigint) FROM PUBLIC;

CREATE VIEW critical.command_history AS
SELECT tenant,subject,operation,request_key,resource,expected,semantic,semantic_version FROM critical.commands
UNION ALL
SELECT tenant,subject,operation,request_key,resource,expected,semantic,semantic_version FROM critical.receipt_archive;
CREATE OR REPLACE VIEW market.receipts AS
SELECT tenant,subject,request_key,resource AS cart_id,expected
FROM critical.command_history WHERE operation='checkout';

CREATE INDEX responses_expiry ON critical.responses (recorded_at);
CREATE FUNCTION critical.purge_responses(batch_size integer) RETURNS bigint
LANGUAGE sql SET search_path = pg_catalog AS $$
    WITH expired AS (
        SELECT ctid FROM critical.responses
        WHERE recorded_at + retention_seconds * interval '1 second' <= now()
        ORDER BY recorded_at LIMIT greatest(0,least(coalesce(batch_size,0),200))
        FOR UPDATE SKIP LOCKED
    ), removed AS (
        DELETE FROM critical.responses WHERE ctid IN (SELECT ctid FROM expired) RETURNING 1
    ) SELECT count(*) FROM removed
$$;
REVOKE ALL ON FUNCTION critical.purge_responses(integer) FROM PUBLIC;
REVOKE ALL ON FUNCTION critical.journal_command(), critical.receipt_key_guard() FROM PUBLIC;
COMMIT;
