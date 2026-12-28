SET LOCAL search_path = hp, pg_catalog, public;
CREATE FUNCTION hp.approve(p_tenant text, p_id text, p_actor text)
RETURNS text
LANGUAGE plpgsql
AS $$
BEGIN
    IF p_actor IS NULL OR btrim(p_actor) = '' THEN RETURN 'denied'; END IF;
    UPDATE hp.instructions
       SET approved_by = p_actor
     WHERE tenant = p_tenant AND id = p_id
       AND maker <> p_actor
       AND approved_by IS NULL
       AND NOT posted;

    IF NOT FOUND THEN
        RETURN 'denied';
    END IF;

    INSERT INTO hp.audit (tenant, instruction, actor, event)
    VALUES (p_tenant, p_id, p_actor, 'approved');

    RETURN 'approved';
END;
$$;
