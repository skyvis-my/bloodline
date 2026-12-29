SET LOCAL search_path = hp, pg_catalog, public;
-- Approval lifetime is tracked apart from the instruction so an approval can expire without rewriting immutable details.
CREATE TABLE approvals (
    tenant text NOT NULL,
    instruction text NOT NULL,
    approved_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    expires_at timestamptz NOT NULL DEFAULT clock_timestamp() + interval '1 day',
    PRIMARY KEY (tenant, instruction),
    FOREIGN KEY (tenant, instruction) REFERENCES instructions (tenant, id)
);

CREATE FUNCTION record_approval_expiry() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF (TG_OP = 'INSERT' AND NEW.approved_by IS NOT NULL)
        OR (TG_OP = 'UPDATE' AND NEW.approved_by IS NOT NULL AND OLD.approved_by IS NULL) THEN
        INSERT INTO hp.approvals (tenant, instruction)
        VALUES (NEW.tenant, NEW.id)
        ON CONFLICT (tenant, instruction) DO NOTHING;
    END IF;
    RETURN NULL;
END;
$$;

CREATE TRIGGER record_approval_expiry
AFTER INSERT OR UPDATE ON instructions
FOR EACH ROW EXECUTE FUNCTION record_approval_expiry();

CREATE FUNCTION hp.approval_valid(p_tenant text, p_id text)
RETURNS boolean
LANGUAGE plpgsql
AS $$
DECLARE
    approved_until timestamptz;
BEGIN
    SELECT expires_at INTO approved_until
      FROM hp.approvals
     WHERE tenant = p_tenant AND instruction = p_id
     FOR SHARE;
    RETURN approved_until IS NOT NULL AND approved_until > clock_timestamp();
END;
$$;
