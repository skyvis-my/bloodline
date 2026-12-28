SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE hp.limits (
    tenant text NOT NULL, actor text NOT NULL,
    max_amount bigint NOT NULL CHECK (max_amount > 0),
    PRIMARY KEY (tenant, actor),
    FOREIGN KEY (tenant, actor) REFERENCES hp.members(tenant,actor)
);

CREATE FUNCTION hp.check_limit() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, hp, pg_temp AS $$
DECLARE
    ceiling bigint;
BEGIN
    SELECT max_amount INTO ceiling FROM hp.limits
    WHERE tenant = NEW.tenant AND actor = NEW.actor FOR SHARE;
    IF FOUND AND EXISTS (SELECT FROM hp.instructions WHERE tenant=NEW.tenant
        AND id=NEW.instruction AND amount > ceiling) THEN
        RAISE EXCEPTION 'instruction exceeds maker limit' USING ERRCODE='23514';
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION hp.check_limit() FROM PUBLIC;
CREATE TRIGGER enforce_limit BEFORE INSERT ON hp.receipts
FOR EACH ROW EXECUTE FUNCTION hp.check_limit();
