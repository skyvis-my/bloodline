SET LOCAL search_path = hp, pg_catalog, public;
CREATE TABLE hp.captures (
    tenant text NOT NULL,
    instruction text NOT NULL,
    hold_id text NOT NULL,
    PRIMARY KEY (tenant, instruction),
    FOREIGN KEY (tenant, instruction) REFERENCES hp.instructions(tenant, id),
    FOREIGN KEY (tenant, hold_id) REFERENCES hp.holds(tenant, id)
);

CREATE FUNCTION hp.capture(p_tenant text, p_hold text, p_id text, p_actor text, p_key text)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
    item        hp.instructions%ROWTYPE;
    account_row hp.accounts%ROWTYPE;
    hold_row    hp.holds%ROWTYPE;
    result      text;
BEGIN
    IF p_key IS NULL OR p_key !~ '^[a-zA-Z0-9._-]{1,128}$' THEN
        RETURN 'denied';
    END IF;

    SELECT * INTO item FROM hp.instructions
     WHERE tenant = p_tenant AND id = p_id
       FOR UPDATE;

    IF item.id IS NULL THEN
        RETURN 'denied';
    END IF;

    -- A matching instruction receipt alone does not identify the consumed hold.
    IF EXISTS (SELECT FROM hp.receipts WHERE tenant=p_tenant AND actor=p_actor AND request_id=p_key) THEN
        result := hp.post(p_tenant, p_id, p_actor, p_key);
        IF result = 'replayed' AND NOT EXISTS (
            SELECT FROM hp.captures WHERE tenant=p_tenant AND instruction=p_id AND hold_id=p_hold
        ) THEN RETURN 'conflict'; END IF;
        RETURN result;
    END IF;

    IF item.posted THEN
        RETURN 'denied';
    END IF;

    -- Both accounts, in the order hp.post locks them, so a reverse-direction
    -- capture cannot deadlock against the posting transaction below.
    FOR account_row IN
        SELECT * FROM hp.accounts
         WHERE tenant = p_tenant AND id IN (item.src, item.dst)
         ORDER BY id FOR UPDATE
    LOOP
        IF account_row.id = item.src AND account_row.currency IS DISTINCT FROM item.currency THEN
            RETURN 'denied';
        END IF;
    END LOOP;

    SELECT * INTO hold_row FROM hp.holds
     WHERE tenant = p_tenant AND id = p_hold
       FOR UPDATE;

    IF hold_row.id IS NULL
       OR hold_row.account IS DISTINCT FROM item.src
       OR hold_row.released IS DISTINCT FROM FALSE
       OR hold_row.expires_at <= clock_timestamp()
       OR hold_row.amount - hold_row.captured < item.amount THEN
        RETURN 'denied';
    END IF;

    -- The hold has to shrink first: the account guard refuses a debit that would
    -- dip below a live hold, and the captured part is no longer reserved.
    UPDATE hp.holds SET captured = captured + item.amount
     WHERE tenant = p_tenant AND id = p_hold
       AND captured + item.amount <= amount;

    IF NOT FOUND THEN
        RETURN 'denied';
    END IF;

    result := hp.post(p_tenant, p_id, p_actor, p_key);

    IF result IS DISTINCT FROM 'posted' THEN
        UPDATE hp.holds SET captured = captured - item.amount
         WHERE tenant = p_tenant AND id = p_hold;
        RETURN result;
    END IF;

    INSERT INTO hp.captures VALUES (p_tenant, p_id, p_hold);
    RETURN 'captured';
END;
$$;
