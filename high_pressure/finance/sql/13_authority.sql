SET LOCAL search_path = hp, pg_catalog, public;
-- Authority is decided at the entrypoint, not inside the mutation. The original
-- bodies keep their lock order and results as *_internal; the wrappers refuse a
-- caller whose live membership or approval no longer holds, replay included.
ALTER FUNCTION hp.approve(text, text, text) RENAME TO approve_internal;
ALTER FUNCTION hp.post(text, text, text, text) RENAME TO post_internal;

-- The renamed bodies skip every authority check, so they are closed here rather than
-- left callable until sql/27_roles.sql runs.
REVOKE ALL ON FUNCTION hp.approve_internal(text, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION hp.post_internal(text, text, text, text) FROM PUBLIC;

CREATE FUNCTION hp.approve(p_tenant text, p_id text, p_actor text)
RETURNS text
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
DECLARE
    maker_actor text;
    actor_principal text;
    maker_principal text;
BEGIN
    IF hp.authorized(p_tenant, p_actor, 'approve') IS NOT TRUE THEN
        RETURN 'denied';
    END IF;

    SELECT maker INTO maker_actor
      FROM hp.instructions
     WHERE tenant = p_tenant AND id = p_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RETURN 'denied';
    END IF;

    SELECT principal INTO actor_principal
      FROM hp.members
     WHERE tenant = p_tenant AND actor = p_actor;

    SELECT principal INTO maker_principal
      FROM hp.members
     WHERE tenant = p_tenant AND actor = maker_actor
     FOR SHARE;

    -- Aliases are one principal under two names, and a principal that cannot be
    -- resolved proves no independence.
    IF actor_principal IS NULL OR maker_principal IS NULL
       OR actor_principal = maker_principal THEN
        RETURN 'denied';
    END IF;

    RETURN hp.approve_internal(p_tenant, p_id, p_actor);
END;
$$;

CREATE FUNCTION hp.post(p_tenant text, p_id text, p_actor text, p_key text)
RETURNS text
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
DECLARE
    maker_actor text;
    checker_actor text;
    maker_principal text;
    checker_principal text;
BEGIN
    IF hp.authorized(p_tenant, p_actor, 'post') IS NOT TRUE THEN
        RETURN 'denied';
    END IF;

    -- The instruction roots every posting lock, so nothing is read before it.
    SELECT maker, approved_by INTO maker_actor, checker_actor
      FROM hp.instructions
     WHERE tenant = p_tenant AND id = p_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RETURN 'denied';
    END IF;

    -- A saved result is re-read under live authority, so a revoked checker
    -- cannot be bypassed by replaying the maker's receipt.
    IF maker_actor IS DISTINCT FROM p_actor OR checker_actor IS NULL
       OR hp.authorized(p_tenant, checker_actor, 'approve') IS NOT TRUE THEN
        RETURN 'denied';
    END IF;

    SELECT principal INTO maker_principal
      FROM hp.members
     WHERE tenant = p_tenant AND actor = maker_actor;

    SELECT principal INTO checker_principal
      FROM hp.members
     WHERE tenant = p_tenant AND actor = checker_actor;

    IF maker_principal IS NULL OR checker_principal IS NULL
       OR maker_principal = checker_principal THEN
        RETURN 'denied';
    END IF;

    IF hp.approval_valid(p_tenant, p_id) IS NOT TRUE THEN
        RETURN 'denied';
    END IF;

    RETURN hp.post_internal(p_tenant, p_id, p_actor, p_key);
END;
$$;
