SET LOCAL search_path = hp, pg_catalog, public;
-- Committed as SECURITY DEFINER so the guard still reads its evidence when the
-- posting transaction is owned by a restricted runtime role.
CREATE FUNCTION check_posting_evidence() RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = hp, pg_catalog
AS $$
DECLARE
    missing_evidence text;
BEGIN
    IF NOT NEW.posted THEN
        RETURN NULL;
    END IF;

    SELECT min(proof.kind) INTO missing_evidence
    FROM (VALUES
        ('receipt', NOT EXISTS (
            SELECT 1 FROM hp.receipts AS r
            WHERE r.tenant = NEW.tenant AND r.instruction = NEW.id AND r.actor = NEW.maker
        )),
        ('approved audit', NOT EXISTS (
            SELECT 1 FROM hp.audit AS a
            WHERE a.tenant = NEW.tenant AND a.instruction = NEW.id
              AND a.event = 'approved' AND a.actor = NEW.approved_by
        )),
        ('posted audit', NOT EXISTS (
            SELECT 1 FROM hp.audit AS a
            WHERE a.tenant = NEW.tenant AND a.instruction = NEW.id
              AND a.event = 'posted' AND a.actor = NEW.maker
        )),
        ('delivery scheduling', NOT EXISTS (
            SELECT 1 FROM hp.outbox AS o
            WHERE o.tenant = NEW.tenant AND o.instruction = NEW.id
        ))
    ) AS proof (kind, missing)
    WHERE proof.missing;

    IF missing_evidence IS NOT NULL THEN
        RAISE EXCEPTION 'posted instruction % for tenant % is missing % evidence',
            NEW.id, NEW.tenant, missing_evidence USING ERRCODE = '23514';
    END IF;

    RETURN NULL;
END;
$$;

REVOKE ALL ON FUNCTION hp.check_posting_evidence() FROM PUBLIC;

CREATE CONSTRAINT TRIGGER posting_evidence_check
AFTER INSERT OR UPDATE OF posted ON instructions
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW EXECUTE FUNCTION check_posting_evidence();
