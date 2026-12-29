-- Existing receipts retain their original bytewise fingerprint.
ALTER TABLE critical.commands ADD COLUMN semantic_version smallint NOT NULL DEFAULT 0,
    ADD COLUMN command_id bigint GENERATED ALWAYS AS IDENTITY UNIQUE;
ALTER TABLE critical.journal ADD COLUMN command_id bigint UNIQUE REFERENCES critical.commands(command_id);

-- Inspect json before converting to jsonb, which silently drops duplicate keys.
CREATE FUNCTION critical.unique_fields(doc json) RETURNS boolean
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
BEGIN
    IF json_typeof(doc)='object' THEN
        RETURN (SELECT count(*)=count(DISTINCT key) AND coalesce(bool_and(critical.unique_fields(value)),true)
                FROM json_each(doc));
    ELSIF json_typeof(doc)='array' THEN
        RETURN (SELECT coalesce(bool_and(critical.unique_fields(value)),true) FROM json_array_elements(doc));
    END IF;
    RETURN true;
END $$;

CREATE FUNCTION critical.fingerprint(payload text, revision integer) RETURNS bytea
LANGUAGE plpgsql IMMUTABLE STRICT AS $$
BEGIN
    IF revision=0 OR payload='' THEN RETURN sha256(convert_to(payload,'UTF8')); END IF;
    IF revision=1 AND json_typeof(payload::json)='object' AND critical.unique_fields(payload::json) THEN
        RETURN sha256(convert_to(payload::jsonb::text,'UTF8'));
    END IF;
    RETURN NULL;
EXCEPTION WHEN data_exception THEN RETURN NULL;
END $$;

CREATE FUNCTION critical.journal_command() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    INSERT INTO critical.journal(tenant,subject,operation,resource,command_id)
    VALUES(NEW.tenant,NEW.subject,NEW.operation,NEW.resource,NEW.command_id);
    RETURN NEW;
END $$;
CREATE TRIGGER command_evidence AFTER INSERT ON critical.commands
FOR EACH ROW EXECUTE FUNCTION critical.journal_command();
