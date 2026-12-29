-- Install once in a transaction as a dedicated, non-login owner.
-- Grant these functions only to trusted services that authorize tenant scope.
CREATE SCHEMA ledger;
REVOKE ALL ON SCHEMA ledger FROM PUBLIC;

CREATE FUNCTION ledger.valid_id(value text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog, pg_temp AS $$
    SELECT value IS NOT NULL AND octet_length(value) BETWEEN 1 AND 128
        AND value COLLATE "C" !~ '[[:space:][:cntrl:]]'
$$;

-- Store the two legs together. Both have the same currency and amount by construction.
CREATE TABLE ledger.journal (
    journal_id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant text COLLATE "C" NOT NULL CHECK (ledger.valid_id(tenant)),
    command_id text COLLATE "C" NOT NULL CHECK (ledger.valid_id(command_id)),
    currency text COLLATE "C" NOT NULL CHECK (currency ~ '^[A-Z]{3}$'),
    debit_account text COLLATE "C" NOT NULL CHECK (ledger.valid_id(debit_account)),
    credit_account text COLLATE "C" NOT NULL CHECK (ledger.valid_id(credit_account)),
    amount bigint NOT NULL CHECK (amount > 0),
    reverses text COLLATE "C",
    posted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    CHECK (debit_account <> credit_account),
    CHECK (reverses <> command_id),
    UNIQUE (tenant, command_id),
    FOREIGN KEY (tenant, reverses) REFERENCES ledger.journal(tenant, command_id)
);
CREATE UNIQUE INDEX one_reversal ON ledger.journal (tenant, reverses) WHERE reverses IS NOT NULL;

CREATE FUNCTION ledger.reject_mutation() RETURNS trigger
LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    RAISE EXCEPTION 'journal is append-only' USING ERRCODE = '55000';
END
$$;
CREATE TRIGGER immutable_journal BEFORE UPDATE OR DELETE OR TRUNCATE ON ledger.journal
    FOR EACH STATEMENT EXECUTE FUNCTION ledger.reject_mutation();

CREATE TABLE ledger.balances (
    tenant text COLLATE "C" NOT NULL,
    currency text COLLATE "C" NOT NULL,
    account text COLLATE "C" NOT NULL,
    balance bigint NOT NULL,
    PRIMARY KEY (tenant, currency, account)
);

-- Private implementation. An insert waits for a competing command to finish.
-- A subsequent statement sees the winner under READ COMMITTED. At stronger
-- isolation levels retry the entire transaction on serialization failure.
CREATE FUNCTION ledger.record_entry(
    p_tenant text, p_command text, p_currency text, p_debit text,
    p_credit text, p_amount bigint, p_reverses text
) RETURNS bigint LANGUAGE plpgsql SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    id bigint;
    prior ledger.journal%ROWTYPE;
BEGIN
    IF NOT ledger.valid_id(p_tenant) OR NOT ledger.valid_id(p_command)
       OR NOT ledger.valid_id(p_debit) OR NOT ledger.valid_id(p_credit)
       OR p_debit COLLATE "C" = p_credit OR p_currency IS NULL
       OR p_currency COLLATE "C" !~ '^[A-Z]{3}$' OR p_amount IS NULL OR p_amount <= 0 THEN
        RAISE EXCEPTION 'invalid ledger posting' USING ERRCODE = '22023';
    END IF;

    INSERT INTO ledger.journal(tenant, command_id, currency, debit_account, credit_account, amount, reverses)
    VALUES (p_tenant, p_command, p_currency, p_debit, p_credit, p_amount, p_reverses)
    ON CONFLICT DO NOTHING RETURNING journal_id INTO id;
    IF NOT FOUND THEN
        SELECT * INTO prior FROM ledger.journal WHERE tenant = p_tenant AND command_id = p_command;
        IF FOUND AND (prior.currency, prior.debit_account, prior.credit_account, prior.amount, prior.reverses)
            IS NOT DISTINCT FROM (p_currency, p_debit, p_credit, p_amount, p_reverses) THEN
            RETURN prior.journal_id;
        END IF;
        RAISE EXCEPTION 'ledger command conflict or already reversed' USING ERRCODE = '23505';
    END IF;

    -- Acquire both rows in byte order even for opposite-direction transfers.
    -- Checked bigint addition aborts the entire posting on either leg's overflow.
    INSERT INTO ledger.balances AS b (tenant, currency, account, balance)
    SELECT p_tenant, p_currency, leg.account, leg.delta
    FROM (VALUES (p_debit, -p_amount), (p_credit, p_amount)) AS leg(account, delta)
    ORDER BY leg.account COLLATE "C"
    ON CONFLICT (tenant, currency, account) DO UPDATE SET balance = b.balance + excluded.balance;
    RETURN id;
END
$$;

CREATE FUNCTION ledger.post(
    tenant text, command_id text, currency text, debit_account text, credit_account text, amount bigint
) RETURNS bigint LANGUAGE sql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
    SELECT ledger.record_entry($1, $2, $3, $4, $5, $6, NULL)
$$;

CREATE FUNCTION ledger.reverse(tenant text, command_id text, original_command_id text)
RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    original ledger.journal%ROWTYPE;
BEGIN
    IF NOT ledger.valid_id($1) OR NOT ledger.valid_id($2) OR NOT ledger.valid_id($3) THEN
        RAISE EXCEPTION 'invalid reversal' USING ERRCODE = '22023';
    END IF;
    SELECT * INTO STRICT original FROM ledger.journal j WHERE j.tenant = $1 AND j.command_id = $3;
    IF original.reverses IS NOT NULL THEN
        RAISE EXCEPTION 'cannot reverse a reversal' USING ERRCODE = '22023';
    END IF;
    RETURN ledger.record_entry($1, $2, original.currency, original.credit_account,
                               original.debit_account, original.amount, $3);
END
$$;

CREATE FUNCTION ledger.balance(tenant text, currency text, account text)
RETURNS bigint LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF NOT ledger.valid_id($1) OR $2 IS NULL OR $2 COLLATE "C" !~ '^[A-Z]{3}$'
       OR NOT ledger.valid_id($3) THEN
        RAISE EXCEPTION 'invalid balance scope' USING ERRCODE = '22023';
    END IF;
    RETURN coalesce((SELECT b.balance FROM ledger.balances b
        WHERE b.tenant = $1 AND b.currency = $2 AND b.account = $3), 0::bigint);
END
$$;

-- One snapshot. Numeric SUM avoids overflow while rebuilding historical totals.
CREATE FUNCTION ledger.reconcile(tenant text)
RETURNS TABLE(currency text, account text, expected numeric, actual bigint)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
BEGIN
    IF NOT ledger.valid_id($1) THEN
        RAISE EXCEPTION 'invalid reconciliation scope' USING ERRCODE = '22023';
    END IF;
    RETURN QUERY
    WITH totals AS (
        SELECT j.currency, leg.account, sum(leg.delta) AS expected
        FROM ledger.journal j
        CROSS JOIN LATERAL (VALUES (j.debit_account, -j.amount), (j.credit_account, j.amount)) leg(account, delta)
        WHERE j.tenant = $1
        GROUP BY j.currency, leg.account
    ), stored AS (
        SELECT b.currency, b.account, b.balance FROM ledger.balances b WHERE b.tenant = $1
    )
    SELECT coalesce(totals.currency, stored.currency), coalesce(totals.account, stored.account),
           totals.expected, stored.balance
    FROM totals FULL JOIN stored USING (currency, account)
    WHERE totals.expected IS DISTINCT FROM stored.balance;
END
$$;

REVOKE ALL ON ALL FUNCTIONS IN SCHEMA ledger FROM PUBLIC;
REVOKE ALL ON ALL TABLES IN SCHEMA ledger FROM PUBLIC;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA ledger FROM PUBLIC;
