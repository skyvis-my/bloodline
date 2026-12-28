SET LOCAL search_path = hp, pg_catalog, public;
-- Migration 13 renamed the original posting body. Keep its restricted ACL and
-- replace it in place so previously migrated databases receive the race fix.
CREATE OR REPLACE FUNCTION hp.post_internal(p_tenant text, p_id text, p_actor text, p_key text)
RETURNS text
LANGUAGE plpgsql
AS $$
DECLARE
    item hp.instructions%ROWTYPE;
    account_row hp.accounts%ROWTYPE;
    prior_id text;
    available bigint;
BEGIN
    SELECT * INTO item FROM hp.instructions
     WHERE tenant = p_tenant AND id = p_id
       FOR UPDATE;

    IF item.id IS NULL OR item.maker IS DISTINCT FROM p_actor OR item.approved_by IS NULL
       OR p_key IS NULL OR p_key !~ '^[a-zA-Z0-9._-]{1,128}$' THEN
        RETURN 'denied';
    END IF;
    SELECT instruction INTO prior_id FROM hp.receipts
     WHERE tenant = p_tenant AND actor = p_actor AND request_id = p_key;
    IF FOUND THEN
        RETURN CASE WHEN prior_id = p_id THEN 'replayed' ELSE 'conflict' END;
    END IF;

    IF item.posted THEN
        RETURN 'denied';
    END IF;

    FOR account_row IN
        SELECT * FROM hp.accounts
         WHERE tenant = p_tenant AND id IN (item.src, item.dst)
         ORDER BY id FOR UPDATE
    LOOP
        IF account_row.currency IS DISTINCT FROM item.currency THEN
            RETURN 'denied';
        END IF;
        IF account_row.id = item.src THEN
            available := hp.available(p_tenant, item.src);
        END IF;
    END LOOP;

    IF available < item.amount THEN
        -- A concurrent request can commit while we wait for account locks.
        -- Its receipt takes precedence over the resulting shortfall. The
        -- funded path already resolves this race through ON CONFLICT.
        IF EXISTS (SELECT FROM hp.receipts WHERE tenant = p_tenant
                   AND actor = p_actor AND request_id = p_key) THEN
            RETURN 'conflict';
        END IF;
        RETURN 'insufficient';
    END IF;

    INSERT INTO hp.receipts (tenant, actor, request_id, instruction)
    VALUES (p_tenant, p_actor, p_key, p_id)
    ON CONFLICT (tenant, actor, request_id) DO NOTHING;
    IF NOT FOUND THEN
        RETURN 'conflict';
    END IF;

    UPDATE hp.accounts
       SET balance = balance + CASE WHEN id = item.src THEN -item.amount ELSE item.amount END,
           revision = revision + 1
     WHERE tenant = p_tenant AND id IN (item.src, item.dst);

    INSERT INTO hp.journal (tenant, instruction, account, delta)
    VALUES (p_tenant, p_id, item.src, -item.amount),
           (p_tenant, p_id, item.dst, item.amount);

    UPDATE hp.instructions SET posted = true
     WHERE tenant = p_tenant AND id = p_id;

    INSERT INTO hp.audit (tenant, instruction, actor, event)
    VALUES (p_tenant, p_id, p_actor, 'posted');

    INSERT INTO hp.outbox (tenant, instruction) VALUES (p_tenant, p_id);
    RETURN 'posted';
END;
$$;
