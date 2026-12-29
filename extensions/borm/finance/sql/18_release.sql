SET LOCAL search_path = hp, pg_catalog, public;
CREATE FUNCTION hp.release_hold(p_tenant text, p_hold text)
RETURNS text
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
DECLARE
    hold_account text;
    hold_released boolean;
    hold_expires timestamptz;
BEGIN
    IF p_tenant IS NULL OR btrim(p_tenant) = ''
       OR p_hold IS NULL OR btrim(p_hold) = '' THEN
        RETURN 'denied';
    END IF;

    -- Reserve and capture lock the account before the hold, so release has to as well.
    SELECT account INTO hold_account FROM hp.holds
     WHERE tenant = p_tenant AND id = p_hold;
    IF NOT FOUND THEN
        RETURN 'denied';
    END IF;

    PERFORM 1 FROM hp.accounts
     WHERE tenant = p_tenant AND id = hold_account
     FOR UPDATE;

    SELECT released, expires_at INTO hold_released, hold_expires
      FROM hp.holds
     WHERE tenant = p_tenant AND id = p_hold
     FOR UPDATE;
    IF NOT FOUND THEN
        RETURN 'denied';
    END IF;

    IF hold_released IS NOT TRUE AND (hold_expires IS NULL OR hold_expires > clock_timestamp()) THEN
        UPDATE hp.holds
           SET released = true,
               expires_at = clock_timestamp()
         WHERE tenant = p_tenant AND id = p_hold
           AND released IS NOT TRUE
           AND (expires_at IS NULL OR expires_at > clock_timestamp());

        IF FOUND THEN
            RETURN 'released';
        END IF;
    END IF;

    RETURN 'replayed';
END;
$$;
