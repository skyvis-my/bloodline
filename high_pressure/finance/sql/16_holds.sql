SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE holds (
    tenant text NOT NULL,
    id text NOT NULL,
    account text NOT NULL,
    amount bigint NOT NULL CHECK (amount > 0),
    captured bigint NOT NULL DEFAULT 0 CHECK (captured >= 0 AND captured <= amount),
    released boolean NOT NULL DEFAULT false,
    expires_at timestamptz,
    PRIMARY KEY (tenant, id),
    FOREIGN KEY (tenant, account) REFERENCES accounts (tenant, id)
);

CREATE INDEX holds_account ON holds (tenant, account) WHERE NOT released;

-- Live remaining holds: unreleased, unexpired and not yet captured.
CREATE FUNCTION hp.held(p_tenant text, p_account text)
RETURNS bigint
LANGUAGE sql
AS $$
    SELECT CAST(COALESCE(sum(h.amount - h.captured), 0) AS bigint)
    FROM hp.holds AS h
    WHERE h.tenant = p_tenant
      AND h.account = p_account
      AND NOT h.released
      AND (h.expires_at IS NULL OR h.expires_at > clock_timestamp());
$$;

CREATE FUNCTION hp.available(p_tenant text, p_account text)
RETURNS bigint
LANGUAGE sql
AS $$
    SELECT COALESCE((SELECT a.balance FROM hp.accounts AS a
                     WHERE a.tenant = p_tenant AND a.id = p_account), 0)
         - hp.held(p_tenant, p_account);
$$;

CREATE FUNCTION guard_held_balance()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
    held_total bigint;
BEGIN
    held_total := hp.held(NEW.tenant, NEW.id);
    IF NEW.balance < held_total THEN
        RAISE EXCEPTION 'account % for tenant % would fall below % held', NEW.id, NEW.tenant, held_total
            USING ERRCODE = '23514';
    END IF;
    RETURN NEW;
END;
$$;

CREATE TRIGGER guard_held_balance
BEFORE UPDATE OF balance ON accounts
FOR EACH ROW EXECUTE FUNCTION guard_held_balance();
