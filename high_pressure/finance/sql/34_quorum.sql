SET LOCAL search_path = hp, pg_catalog, public;

-- Highest version wins for a tenant and currency. Policy installation is
-- administrative. Shared locks allow concurrent voters and posters but keep
-- a policy change from committing in the middle of either decision.
CREATE TABLE hp.approval_policies (
    tenant text NOT NULL CHECK (btrim(tenant) <> ''),
    currency text NOT NULL REFERENCES hp.currencies(code),
    version bigint NOT NULL CHECK (version > 0),
    threshold bigint NOT NULL CHECK (threshold > 0),
    quorum integer NOT NULL CHECK (quorum BETWEEN 1 AND 16),
    lifetime_seconds integer NOT NULL CHECK (lifetime_seconds BETWEEN 1 AND 86400),
    PRIMARY KEY (tenant,currency,version)
);

-- Only approvals already present at upgrade can use the compatibility path.
ALTER TABLE hp.approvals ADD COLUMN legacy boolean NOT NULL DEFAULT true;
ALTER TABLE hp.approvals ALTER COLUMN legacy SET DEFAULT false;

CREATE TABLE hp.approval_votes (
    vote bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tenant text NOT NULL,
    instruction text NOT NULL,
    version bigint NOT NULL,
    actor text NOT NULL,
    principal text NOT NULL,
    maker_principal text NOT NULL,
    voted_at timestamptz NOT NULL,
    expires_at timestamptz NOT NULL CHECK (expires_at > voted_at),
    FOREIGN KEY (tenant,instruction) REFERENCES hp.instructions(tenant,id),
    UNIQUE (tenant,instruction,version,principal),
    CHECK (principal <> maker_principal)
);

-- Preserve exactly the votes used for the decision. Reviving another member
-- later must never silently replace a withdrawn signatory.
CREATE TABLE hp.approval_decisions (
    tenant text NOT NULL,
    instruction text NOT NULL,
    version bigint NOT NULL,
    required integer NOT NULL CHECK (required BETWEEN 1 AND 16),
    votes bigint[] NOT NULL CHECK (cardinality(votes) = required),
    PRIMARY KEY (tenant,instruction),
    FOREIGN KEY (tenant,instruction) REFERENCES hp.approvals(tenant,instruction)
);

CREATE FUNCTION hp.reject_approval_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION 'approval history is immutable' USING ERRCODE='23514';
END;
$$;
REVOKE ALL ON FUNCTION hp.reject_approval_change() FROM PUBLIC;

CREATE TRIGGER immutable_policies BEFORE UPDATE OR DELETE OR TRUNCATE ON hp.approval_policies
FOR EACH STATEMENT EXECUTE FUNCTION hp.reject_approval_change();
CREATE TRIGGER immutable_votes BEFORE UPDATE OR DELETE OR TRUNCATE ON hp.approval_votes
FOR EACH STATEMENT EXECUTE FUNCTION hp.reject_approval_change();
CREATE TRIGGER immutable_decisions BEFORE UPDATE OR DELETE OR TRUNCATE ON hp.approval_decisions
FOR EACH STATEMENT EXECUTE FUNCTION hp.reject_approval_change();

CREATE FUNCTION hp.current_approval_policy(p_tenant text, p_currency text, p_amount bigint)
RETURNS TABLE (revision bigint, needed integer, lifetime integer)
LANGUAGE plpgsql SET search_path = pg_catalog,hp,pg_temp AS $$
DECLARE
    rule hp.approval_policies%ROWTYPE;
BEGIN
    LOCK TABLE hp.approval_policies IN SHARE MODE;
    SELECT * INTO rule FROM hp.approval_policies
    WHERE tenant=p_tenant AND currency=p_currency ORDER BY version DESC LIMIT 1;
    RETURN QUERY SELECT coalesce(rule.version,0::bigint),
        CASE WHEN p_amount >= rule.threshold THEN rule.quorum ELSE 1 END,
        coalesce(rule.lifetime_seconds,86400);
END;
$$;

CREATE FUNCTION hp.live_votes(p_tenant text, p_id text, p_version bigint, p_maker text)
RETURNS TABLE (vote_id bigint, deadline timestamptz)
LANGUAGE sql VOLATILE SET search_path = pg_catalog,hp,pg_temp AS $$
    SELECT v.vote, v.expires_at
    FROM hp.approval_votes v JOIN hp.members m ON m.tenant=v.tenant AND m.actor=v.actor
    WHERE v.tenant=p_tenant AND v.instruction=p_id AND v.version=p_version
      AND v.maker_principal=p_maker AND v.principal=m.principal
      AND m.active AND m.can_approve AND (m.expires_at IS NULL OR m.expires_at > clock_timestamp())
      AND v.expires_at > clock_timestamp()
    ORDER BY v.vote DESC FOR SHARE OF m
$$;

CREATE OR REPLACE FUNCTION hp.approve(p_tenant text, p_id text, p_actor text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,hp,pg_temp AS $$
DECLARE
    item hp.instructions%ROWTYPE;
    maker_id text;
    checker_id text;
    rule record;
    selected bigint[];
    deadline timestamptz;
    instant timestamptz;
BEGIN
    SELECT * INTO item FROM hp.instructions WHERE tenant=p_tenant AND id=p_id FOR UPDATE;
    IF NOT FOUND OR item.approved_by IS NOT NULL OR item.posted THEN RETURN 'denied'; END IF;
    SELECT * INTO rule FROM hp.current_approval_policy(p_tenant,item.currency,item.amount);
    SELECT principal INTO maker_id FROM hp.members
        WHERE tenant=p_tenant AND actor=item.maker FOR SHARE;
    IF maker_id IS NULL OR NOT hp.authorized(p_tenant,p_actor,'approve') THEN RETURN 'denied'; END IF;
    SELECT principal INTO checker_id FROM hp.members WHERE tenant=p_tenant AND actor=p_actor;
    IF checker_id IS NULL OR checker_id=maker_id THEN RETURN 'denied'; END IF;

    instant := clock_timestamp();
    INSERT INTO hp.approval_votes
        (tenant,instruction,version,actor,principal,maker_principal,voted_at,expires_at)
    VALUES (p_tenant,p_id,rule.revision,p_actor,checker_id,maker_id,instant,
            instant + make_interval(secs => rule.lifetime))
    ON CONFLICT (tenant,instruction,version,principal) DO NOTHING;
    IF NOT FOUND THEN RETURN 'denied'; END IF;

    SELECT array_agg(vote_id ORDER BY vote_id), min(v.deadline) INTO selected, deadline
    FROM (SELECT * FROM hp.live_votes(p_tenant,p_id,rule.revision,maker_id)
          ORDER BY vote_id DESC LIMIT rule.needed) v;
    IF coalesce(cardinality(selected),0) < rule.needed THEN RETURN 'pending'; END IF;
    IF hp.approve_internal(p_tenant,p_id,p_actor) IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'approval could not be finalized' USING ERRCODE='23514';
    END IF;
    UPDATE hp.approvals SET expires_at=deadline WHERE tenant=p_tenant AND instruction=p_id;
    INSERT INTO hp.approval_decisions VALUES (p_tenant,p_id,rule.revision,rule.needed,selected);
    RETURN 'approved';
END;
$$;

CREATE OR REPLACE FUNCTION hp.post(p_tenant text, p_id text, p_actor text, p_key text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog,hp,pg_temp AS $$
DECLARE
    item hp.instructions%ROWTYPE;
    maker_id text;
    rule record;
    decision hp.approval_decisions%ROWTYPE;
    valid_count integer;
BEGIN
    IF hp.authorized(p_tenant,p_actor,'post') IS NOT TRUE THEN RETURN 'denied'; END IF;
    SELECT * INTO item FROM hp.instructions WHERE tenant=p_tenant AND id=p_id FOR UPDATE;
    IF NOT FOUND OR item.maker IS DISTINCT FROM p_actor OR item.approved_by IS NULL THEN
        RETURN 'denied';
    END IF;
    SELECT * INTO rule FROM hp.current_approval_policy(p_tenant,item.currency,item.amount);
    SELECT principal INTO maker_id FROM hp.members WHERE tenant=p_tenant AND actor=p_actor;
    SELECT * INTO decision FROM hp.approval_decisions WHERE tenant=p_tenant AND instruction=p_id;
    IF NOT FOUND THEN
        -- An approval recorded before migration 34 has only the original checker.
        IF rule.revision <> 0 OR NOT EXISTS (
            SELECT FROM hp.approvals WHERE tenant=p_tenant AND instruction=p_id AND legacy
        ) OR hp.authorized(p_tenant,item.approved_by,'approve') IS NOT TRUE
           OR NOT EXISTS (SELECT FROM hp.members WHERE tenant=p_tenant
                          AND actor=item.approved_by AND principal <> maker_id) THEN
            RETURN 'denied';
        END IF;
    ELSE
        IF decision.version <> rule.revision OR decision.required <> rule.needed THEN
            RETURN 'denied';
        END IF;
        SELECT count(*) INTO valid_count FROM hp.live_votes(p_tenant,p_id,rule.revision,maker_id)
        WHERE vote_id=ANY(decision.votes);
        IF valid_count <> rule.needed THEN RETURN 'denied'; END IF;
    END IF;
    IF hp.approval_valid(p_tenant,p_id) IS NOT TRUE THEN RETURN 'denied'; END IF;
    RETURN hp.post_internal(p_tenant,p_id,p_actor,p_key);
END;
$$;

REVOKE ALL ON FUNCTION hp.current_approval_policy(text,text,bigint),
    hp.live_votes(text,text,bigint,text) FROM PUBLIC;
GRANT SELECT ON hp.approval_policies, hp.approval_votes, hp.approval_decisions TO hp_auditor;

-- Reviewer-facing state is informational. Posting rechecks the votes under lock.
CREATE OR REPLACE VIEW hp.pending_review AS
SELECT i.tenant, i.id, i.amount, i.currency,
    CASE
        WHEN i.approved_by IS NULL AND tally.n > 0 THEN 'pending'
        WHEN i.approved_by IS NULL THEN 'awaiting'
        WHEN coalesce(d.version,0) <> coalesce(rule.version,0) THEN 'superseded'
        WHEN ap.expires_at IS NULL OR ap.expires_at <= clock_timestamp() THEN 'expired'
        WHEN d.version IS NOT NULL AND tally.n < d.required THEN 'revoked'
        ELSE 'approved'
    END AS state,
    coalesce(rule.version,0) AS policy_version,
    CASE WHEN i.amount >= rule.threshold THEN rule.quorum ELSE 1 END AS required_votes,
    tally.n AS live_votes
FROM hp.instructions i
LEFT JOIN hp.approvals ap ON ap.tenant=i.tenant AND ap.instruction=i.id
LEFT JOIN hp.approval_decisions d ON d.tenant=i.tenant AND d.instruction=i.id
LEFT JOIN LATERAL (
    SELECT * FROM hp.approval_policies p WHERE p.tenant=i.tenant AND p.currency=i.currency
    ORDER BY version DESC LIMIT 1
) rule ON true
CROSS JOIN LATERAL (
    SELECT count(*) AS n FROM hp.approval_votes v
    JOIN hp.members m ON m.tenant=v.tenant AND m.actor=v.actor AND m.principal=v.principal
    JOIN hp.members maker ON maker.tenant=i.tenant AND maker.actor=i.maker AND maker.principal=v.maker_principal
    WHERE v.tenant=i.tenant AND v.instruction=i.id AND v.version=coalesce(rule.version,0)
      AND m.active AND m.can_approve AND (m.expires_at IS NULL OR m.expires_at > clock_timestamp())
      AND v.expires_at > clock_timestamp() AND (d.votes IS NULL OR v.vote=ANY(d.votes))
) tally
WHERE NOT i.posted;

CREATE FUNCTION hp.quorum_ready() RETURNS boolean LANGUAGE sql STABLE
SET search_path = pg_catalog,hp,pg_temp AS $$
    -- BEFORE (2), DELETE (8), UPDATE (16), TRUNCATE (32), statement level.
    SELECT count(*)=3 AND bool_and(t.tgenabled='O' AND t.tgtype=58
        AND t.tgfoid='hp.reject_approval_change()'::regprocedure
        AND NOT has_table_privilege(c.oid,'INSERT,UPDATE,DELETE,TRUNCATE'))
    FROM (VALUES ('approval_policies','immutable_policies'),('approval_votes','immutable_votes'),
                 ('approval_decisions','immutable_decisions')) AS expected(rel,guard)
    JOIN pg_class c ON c.relnamespace='hp'::regnamespace AND c.relname=expected.rel
    JOIN pg_trigger t ON t.tgrelid=c.oid AND t.tgname=expected.guard
$$;
REVOKE ALL ON FUNCTION hp.quorum_ready() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION hp.quorum_ready() TO hp_api;
