SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE journal (
    tenant text NOT NULL,
    instruction text NOT NULL,
    account text NOT NULL,
    delta bigint NOT NULL CHECK (delta <> 0),
    PRIMARY KEY (tenant, instruction, account),
    FOREIGN KEY (tenant, instruction) REFERENCES instructions (tenant, id),
    FOREIGN KEY (tenant, account) REFERENCES accounts (tenant, id)
);

CREATE FUNCTION reject_journal_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'journal entries are immutable' USING ERRCODE = '23514';
END;
$$;

CREATE TRIGGER journal_immutable
BEFORE UPDATE OR DELETE OR TRUNCATE ON journal
FOR EACH STATEMENT EXECUTE FUNCTION reject_journal_change();

CREATE FUNCTION check_journal_legs() RETURNS trigger
LANGUAGE plpgsql SET search_path = hp, pg_catalog AS $$
DECLARE
    instruction_id text;
BEGIN
    IF TG_TABLE_NAME = 'journal' THEN
        instruction_id := NEW.instruction;
    ELSE
        instruction_id := NEW.id;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM instructions i
        LEFT JOIN journal j ON j.tenant = i.tenant AND j.instruction = i.id
        WHERE i.tenant = NEW.tenant AND i.id = instruction_id
        GROUP BY i.tenant, i.id
        HAVING CASE WHEN i.posted THEN
            count(j.account) <> 2
            OR count(*) FILTER (WHERE j.account = i.src AND j.delta = -i.amount) <> 1
            OR count(*) FILTER (WHERE j.account = i.dst AND j.delta = i.amount) <> 1
        ELSE count(j.account) <> 0 END
    ) THEN
        RAISE EXCEPTION 'journal does not match instruction % for tenant %', instruction_id, NEW.tenant
            USING ERRCODE = '23514';
    END IF;
    RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER journal_check_insert
AFTER INSERT ON journal
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION check_journal_legs();

CREATE CONSTRAINT TRIGGER journal_check_posting
AFTER INSERT OR UPDATE OF posted ON instructions
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION check_journal_legs();
