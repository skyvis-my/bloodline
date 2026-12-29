SET LOCAL search_path = hp, pg_catalog, public;
-- Reserve funds for a later capture. The balance stays untouched; hp.available accounts
-- for the live hold and the account guard trigger refuses any debit that dips below it.
CREATE FUNCTION hp.reserve(p_tenant text, p_id text, p_account text, p_amount bigint,
                           p_expires_at timestamptz)
RETURNS text
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
DECLARE
    held hp.holds%ROWTYPE;
    account_row hp.accounts%ROWTYPE;
    available_funds bigint;
BEGIN
    IF p_tenant IS NULL OR btrim(p_tenant) = ''
       OR p_account IS NULL OR btrim(p_account) = ''
       OR p_id IS NULL OR p_id !~ '^[a-zA-Z0-9._-]{1,128}$'
       OR p_amount IS NULL OR p_amount <= 0
       OR p_expires_at IS NULL THEN
        RETURN 'denied';
    END IF;

    SELECT * INTO account_row FROM hp.accounts
     WHERE tenant = p_tenant AND id = p_account
     FOR UPDATE;
    IF account_row.id IS NULL THEN
        RETURN 'denied';
    END IF;

    SELECT * INTO held FROM hp.holds
     WHERE tenant = p_tenant AND id = p_id
     FOR UPDATE;

    IF held.id IS NOT NULL THEN
        IF held.released
           OR held.account IS DISTINCT FROM p_account
           OR held.amount IS DISTINCT FROM p_amount
           OR held.expires_at IS NULL
           OR p_expires_at IS DISTINCT FROM held.expires_at THEN
            RETURN 'conflict';
        END IF;
        RETURN 'replayed';
    END IF;

    IF p_expires_at <= clock_timestamp() THEN RETURN 'denied'; END IF;
    available_funds := coalesce(hp.available(p_tenant, p_account), account_row.balance);
    IF available_funds < p_amount THEN
        RETURN 'insufficient';
    END IF;

    INSERT INTO hp.holds (tenant, id, account, amount, captured, released, expires_at)
    VALUES (p_tenant, p_id, p_account, p_amount, 0, false, p_expires_at)
    ON CONFLICT (tenant, id) DO NOTHING;
    IF NOT FOUND THEN
        RETURN 'conflict';
    END IF;

    RETURN 'reserved';
END;
$$;
