SET LOCAL search_path = hp, pg_catalog, public;
-- Membership is the authority source for approval and posting.
-- principal is the canonical identity and is deliberately not unique: distinct
-- actors may resolve to one principal so aliases can be refused by callers.
CREATE TABLE hp.members (
    tenant text NOT NULL,
    actor text NOT NULL,
    can_post boolean NOT NULL DEFAULT false,
    can_approve boolean NOT NULL DEFAULT false,
    active boolean NOT NULL DEFAULT true,
    expires_at timestamptz,
    principal text NOT NULL,
    PRIMARY KEY (tenant, actor),
    CHECK (btrim(tenant) <> '' AND btrim(actor) <> ''),
    CHECK (btrim(principal) <> '')
);

CREATE FUNCTION hp.authorized(p_tenant text, p_actor text, p_cap text)
RETURNS boolean
LANGUAGE plpgsql
SET search_path = hp, pg_catalog
AS $$
DECLARE
    member hp.members%ROWTYPE;
BEGIN
    SELECT * INTO member
      FROM hp.members
     WHERE tenant = p_tenant AND actor = p_actor
     FOR SHARE;

    IF NOT FOUND THEN
        RETURN false;
    END IF;

    IF NOT member.active
       OR (member.expires_at IS NOT NULL AND member.expires_at <= clock_timestamp()) THEN
        RETURN false;
    END IF;

    IF p_cap = 'post' THEN
        RETURN member.can_post;
    END IF;

    IF p_cap = 'approve' THEN
        RETURN member.can_approve;
    END IF;

    RETURN false;
END;
$$;
