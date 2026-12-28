SET LOCAL search_path = hp, pg_catalog, public;

-- Provisioned by the institution. Issuer and subject are opaque, case-sensitive
-- identifiers. A binding cannot silently follow an actor to another principal.
CREATE TABLE hp.identity_bindings (
    tenant text NOT NULL,
    issuer text NOT NULL CHECK (btrim(issuer) <> ''),
    subject text NOT NULL CHECK (btrim(subject) <> ''),
    actor text NOT NULL,
    principal text NOT NULL CHECK (btrim(principal) <> ''),
    active boolean NOT NULL DEFAULT true,
    expires_at timestamptz,
    PRIMARY KEY (tenant, issuer, subject),
    FOREIGN KEY (tenant, actor) REFERENCES hp.members(tenant, actor)
);

CREATE FUNCTION hp.bound_actor(p_tenant text, p_issuer text, p_subject text)
RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog, hp, pg_temp AS $$
DECLARE
    binding hp.identity_bindings%ROWTYPE;
    member hp.members%ROWTYPE;
BEGIN
    SELECT * INTO binding FROM hp.identity_bindings
    WHERE tenant=p_tenant AND issuer=p_issuer AND subject=p_subject FOR SHARE;
    IF NOT FOUND OR NOT binding.active THEN RETURN NULL; END IF;
    SELECT * INTO member FROM hp.members
    WHERE tenant=p_tenant AND actor=binding.actor FOR SHARE;
    IF NOT FOUND OR member.principal IS DISTINCT FROM binding.principal
       OR NOT member.active OR NOT member.can_post
       OR member.expires_at <= clock_timestamp()
       OR binding.expires_at <= clock_timestamp() THEN
        RETURN NULL;
    END IF;
    RETURN member.actor;
END;
$$;

CREATE FUNCTION hp.post_verified(p_tenant text, p_id text, p_issuer text, p_subject text, p_key text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, hp, pg_temp AS $$
DECLARE
    actor_id text := hp.bound_actor(p_tenant,p_issuer,p_subject);
BEGIN
    IF actor_id IS NULL THEN RETURN 'denied'; END IF;
    RETURN hp.post(p_tenant,p_id,actor_id,p_key);
END;
$$;

CREATE FUNCTION hp.status_verified(p_tenant text, p_id text, p_issuer text, p_subject text, p_key text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, hp, pg_temp AS $$
DECLARE
    actor_id text := hp.bound_actor(p_tenant,p_issuer,p_subject);
BEGIN
    IF actor_id IS NULL THEN RETURN 'denied'; END IF;
    RETURN hp.post_status(p_tenant,p_id,actor_id,p_key);
END;
$$;

-- Evaluate grants as the runtime login. A combined maker/API login could skip
-- the external binding, so the generated service refuses that configuration.
CREATE FUNCTION hp.api_ready() RETURNS boolean LANGUAGE sql STABLE
SET search_path = pg_catalog, hp, pg_temp AS $$
    SELECT hp.ready()
       AND to_regclass('hp.identity_bindings') IS NOT NULL
       AND has_function_privilege('hp.post_verified(text,text,text,text,text)','EXECUTE')
       AND has_function_privilege('hp.status_verified(text,text,text,text,text)','EXECUTE')
       AND NOT has_function_privilege('hp.post(text,text,text,text)','EXECUTE')
       AND NOT has_function_privilege('hp.post_status(text,text,text,text)','EXECUTE')
       AND NOT has_function_privilege('hp.bound_actor(text,text,text)','EXECUTE')
       AND NOT has_table_privilege('hp.identity_bindings','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
       AND NOT has_table_privilege('hp.members','INSERT,UPDATE,DELETE,TRUNCATE')
$$;

REVOKE ALL ON FUNCTION hp.bound_actor(text,text,text), hp.api_ready(),
    hp.post_verified(text,text,text,text,text), hp.status_verified(text,text,text,text,text) FROM PUBLIC;
GRANT USAGE ON SCHEMA hp TO hp_api;
GRANT EXECUTE ON FUNCTION hp.api_ready(), hp.ready(), hp.post_verified(text,text,text,text,text),
    hp.status_verified(text,text,text,text,text) TO hp_api;
