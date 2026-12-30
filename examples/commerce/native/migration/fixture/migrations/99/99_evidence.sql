
SET search_path = critical, pg_catalog;

CREATE FUNCTION critical.evidence_value(field text, value jsonb) RETURNS boolean
LANGUAGE sql IMMUTABLE AS $$
    SELECT octet_length(value::text) <= 512 AND jsonb_typeof(value) IN ('null', CASE
        WHEN field = 'completed' THEN 'boolean'
        WHEN field IN ('stock','quantity','unit_price','amount') THEN 'number'
        WHEN field IN ('status','currency','email','locale','location') THEN 'string'
        ELSE 'unset' END)
$$;

CREATE UNIQUE INDEX command_tenant ON critical.commands (tenant, command_id);

CREATE TABLE critical.evidence (
    id           bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant       text    NOT NULL,
    command_id   bigint  NOT NULL,
    field        text    NOT NULL,
    before_value jsonb   NOT NULL,
    after_value  jsonb   NOT NULL,
    reason       text    NOT NULL,
    actor        text    NOT NULL,
    correlation  text    NOT NULL,
    recorded_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    UNIQUE (command_id, field),
    FOREIGN KEY (tenant, command_id) REFERENCES critical.commands (tenant, command_id),
    CHECK (field IN ('status','completed','stock','quantity','unit_price','amount','currency','email',
        'locale','location')),
    CHECK (critical.evidence_value(field,before_value)),
    CHECK (critical.evidence_value(field,after_value)),
    CHECK (octet_length(tenant) BETWEEN 1 AND 96 AND tenant COLLATE "C" ~ '^[A-Za-z0-9._@~:-]+$'),
    CHECK (octet_length(actor) BETWEEN 1 AND 150 AND actor COLLATE "C" ~ '^[A-Za-z0-9._@~:-]+$'),
    CHECK (octet_length(correlation) BETWEEN 1 AND 128 AND correlation COLLATE "C" ~ '^[A-Za-z0-9._-]+$'),
    CHECK (octet_length(reason) BETWEEN 1 AND 64 AND reason COLLATE "C" ~ '^[a-z0-9_]+$')
);

CREATE INDEX evidence_command ON critical.evidence (tenant, command_id);

CREATE FUNCTION critical.evidence_immutable() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE exception 'critical.evidence is append only'
        USING HINT = 'file a new row for the later reading instead';
    RETURN NULL;
END $$;

CREATE TRIGGER evidence_append_only BEFORE UPDATE OR DELETE ON critical.evidence
FOR EACH ROW EXECUTE FUNCTION critical.evidence_immutable();
