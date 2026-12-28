SET LOCAL search_path = hp, pg_catalog, public;
-- Journal the balance each account started with so projections can be rebuilt from postings.
CREATE TABLE hp.openings (
    tenant text NOT NULL,
    account text NOT NULL,
    amount bigint NOT NULL,
    PRIMARY KEY (tenant, account),
    FOREIGN KEY (tenant, account) REFERENCES hp.accounts (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(account) <> '')
);

CREATE FUNCTION hp.reject_opening_change() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'openings are immutable' USING ERRCODE = '23514';
END;
$$;

CREATE TRIGGER openings_immutable
BEFORE UPDATE OR DELETE OR TRUNCATE ON hp.openings
FOR EACH STATEMENT EXECUTE FUNCTION hp.reject_opening_change();

CREATE FUNCTION hp.record_opening_balance() RETURNS trigger
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
BEGIN
    INSERT INTO hp.openings (tenant, account, amount)
    VALUES (NEW.tenant, NEW.id, NEW.balance)
    ON CONFLICT (tenant, account) DO NOTHING;
    RETURN NEW;
END;
$$;

CREATE TRIGGER accounts_record_opening
AFTER INSERT ON hp.accounts
FOR EACH ROW EXECUTE FUNCTION hp.record_opening_balance();

-- Accounts created before the opening journal keep the balance postings cannot explain.
INSERT INTO hp.openings (tenant, account, amount)
SELECT a.tenant, a.id, a.balance - COALESCE(sum(j.delta)::bigint, 0)
FROM hp.accounts AS a
LEFT JOIN hp.journal AS j ON j.tenant = a.tenant AND j.account = a.id
WHERE NOT EXISTS (
    SELECT 1 FROM hp.openings AS o
    WHERE o.tenant = a.tenant AND o.account = a.id
)
GROUP BY a.tenant, a.id, a.balance;

CREATE VIEW hp.balance_drift AS
WITH movements AS (
    SELECT j.tenant, j.account, sum(j.delta)::bigint AS delta
    FROM hp.journal AS j
    GROUP BY j.tenant, j.account
)
SELECT a.tenant,
       a.id AS account,
       a.balance AS actual,
       COALESCE(o.amount, 0) + COALESCE(m.delta, 0) AS expected
FROM hp.accounts AS a
LEFT JOIN hp.openings AS o ON o.tenant = a.tenant AND o.account = a.id
LEFT JOIN movements AS m ON m.tenant = a.tenant AND m.account = a.id
WHERE a.balance IS DISTINCT FROM COALESCE(o.amount, 0) + COALESCE(m.delta, 0);
