SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE instructions (
    tenant text NOT NULL,
    id text NOT NULL,
    maker text NOT NULL,
    src text NOT NULL,
    dst text NOT NULL,
    currency text NOT NULL,
    amount bigint NOT NULL CHECK (amount > 0),
    approved_by text,
    posted boolean NOT NULL DEFAULT false,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, src) REFERENCES accounts (tenant, id),
    FOREIGN KEY (tenant, dst) REFERENCES accounts (tenant, id),
    CHECK (src <> dst),
    CHECK (approved_by <> maker),
    CHECK (NOT posted OR approved_by IS NOT NULL)
);

CREATE FUNCTION guard_instruction() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Instructions cannot be deleted' USING ERRCODE = '23514';
    END IF;
    IF (NEW.tenant, NEW.id, NEW.maker, NEW.src, NEW.dst, NEW.currency, NEW.amount)
        IS DISTINCT FROM
       (OLD.tenant, OLD.id, OLD.maker, OLD.src, OLD.dst, OLD.currency, OLD.amount) THEN
        RAISE EXCEPTION 'Instruction details are immutable' USING ERRCODE = '23514';
    END IF;
    IF OLD.approved_by IS NOT NULL AND NEW.approved_by IS DISTINCT FROM OLD.approved_by THEN
        RAISE EXCEPTION 'Instruction approval is immutable' USING ERRCODE = '23514';
    END IF;
    IF OLD.posted AND NOT NEW.posted THEN
        RAISE EXCEPTION 'Instruction posting is irreversible' USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER guard_instruction
BEFORE UPDATE OR DELETE ON instructions
FOR EACH ROW EXECUTE FUNCTION guard_instruction();
