SET LOCAL search_path = hp, pg_catalog, public;
-- Authorized posting status probe. Reads committed evidence for one
-- idempotency key and never mutates the ledger.
CREATE FUNCTION hp.post_status(p_tenant text, p_id text, p_actor text, p_key text)
RETURNS text
LANGUAGE plpgsql
SET search_path = pg_catalog, hp, pg_temp
AS $$
DECLARE
    item_maker text;
    item_posted boolean;
    recorded_id text;
BEGIN
    -- Denials resolve before any evidence is read, so a withdrawn identity
    -- cannot learn whether a receipt exists.
    IF p_tenant IS NULL OR btrim(p_tenant) = ''
       OR p_id IS NULL OR btrim(p_id) = ''
       OR p_actor IS NULL OR btrim(p_actor) = ''
       OR p_key IS NULL OR p_key !~ '^[a-zA-Z0-9._-]{1,128}$' THEN
        RETURN 'denied';
    END IF;

    SELECT maker, posted INTO item_maker, item_posted FROM hp.instructions
     WHERE tenant = p_tenant AND id = p_id
     FOR SHARE;

    IF item_maker IS NULL OR item_maker IS DISTINCT FROM p_actor
       OR hp.authorized(p_tenant, p_actor, 'post') IS DISTINCT FROM true THEN
        RETURN 'denied';
    END IF;

    -- Receipts resolve only for this tenant and actor. A receipt recorded by
    -- another actor is neither read nor reported.
    SELECT instruction INTO recorded_id FROM hp.receipts
     WHERE tenant = p_tenant AND actor = p_actor AND request_id = p_key;

    IF recorded_id IS NULL THEN
        RETURN 'unresolved';
    END IF;

    IF recorded_id IS DISTINCT FROM p_id THEN
        RETURN 'conflict';
    END IF;

    IF NOT item_posted THEN
        RETURN 'unresolved';
    END IF;

    RETURN 'confirmed';
END;
$$;

REVOKE ALL ON FUNCTION hp.post_status(text, text, text, text) FROM PUBLIC;
