-- Migration: p01_rbac Admin authorization gate.
--
-- `shop.admin_request` is the one place every Admin operation reaches PostgreSQL: the router
-- hands it the authenticated tenant, the authenticated subject and the persisted operation
-- number. Guarding it puts the role check on the data boundary for the whole Admin surface
-- instead of beside individual handlers, which is where an upstream `authorize([...])`
-- middleware sits. The dispatcher's own source is re-installed with the guard prepended, so
-- request classification, command receipts and the SQLSTATE-to-status mapping are unchanged
-- for every route the map does not name.
--
-- Deny is total for a guarded route: an actor with no seat, a seat pointing at a deleted
-- role, or a route whose grants cannot be resolved all refuse before the handler runs, so no
-- protected row is read and no state changes. A route the map does not name keeps the coarse
-- staff admission Bloodline already applies; `00_policy_map.sql` is the list of routes that
-- have graduated to per-policy checks, and that list is the remaining gap to full parity.

-- Wildcard containment, one grant at a time. `resource:*` covers every operation on that
-- resource and `*:action` covers that operation on every resource, and neither is the
-- all-pairs grant, so a role holding `*:read`, `*:create`, `*:update` and `*:delete` still
-- fails a `*:*` requirement.
CREATE OR REPLACE FUNCTION shop.p01_holds(grants text[], wanted_resource text, wanted_action text)
RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(wanted_resource || ':' || wanted_action = ANY(grants)
        OR wanted_resource || ':*' = ANY(grants)
        OR '*:' || wanted_action = ANY(grants)
        OR '*:*' = ANY(grants), false)
$$;

-- The actor's grants are the union of the seats bound to this tenant and subject only, so a
-- seat issued for another tenant never widens this request. Resolved as definer because the
-- catalog is authorization input: the application's runtime role must read it but never
-- write it, and `native/grants.sql` grants it SELECT alone.
CREATE OR REPLACE FUNCTION shop.p01_refused(t text, who text, route integer, payload text)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    body jsonb;
    held text[];
    denied boolean;
BEGIN
    SELECT EXISTS (SELECT 1 FROM public.rbac_route_policy guarded
        WHERE guarded.route = p01_refused.route) INTO denied;
    IF NOT denied THEN
        RETURN false;
    END IF;
    -- A body the dispatcher would reject as malformed is its decision to make, not this one.
    BEGIN
        body := CASE WHEN payload = '' THEN '{}'::jsonb ELSE payload::jsonb END;
    EXCEPTION WHEN invalid_text_representation THEN
        RETURN false;
    END;
    IF jsonb_typeof(body) <> 'object' THEN
        RETURN false;
    END IF;
    SELECT coalesce(array_agg(DISTINCT grant_.resource || ':' || grant_.action), '{}'::text[])
        INTO held
        FROM public.rbac_actor_role seat
        JOIN public.rbac_role catalog ON catalog.id = seat.role_id AND catalog.deleted_at IS NULL
        JOIN public.rbac_permission grant_ ON grant_.role_id = seat.role_id
        WHERE seat.tenant = p01_refused.t AND seat.subject = p01_refused.who
            AND seat.deleted_at IS NULL;
    SELECT EXISTS (
        SELECT 1 FROM public.rbac_route_policy required
        WHERE required.route = p01_refused.route
            AND (required.when_key = '' OR (jsonb_typeof(body -> required.when_key) = 'array'
                AND jsonb_array_length(body -> required.when_key) > 0))
            AND NOT shop.p01_holds(held, required.grant_resource, required.grant_action)
    ) INTO denied;
    RETURN denied;
END $$;

-- The guard is spliced into the dispatcher's own source instead of living in a second function,
-- because native/checks/routes.sql regex-scans the `prosrc` of `shop.admin_request` for its 440
-- route arms and fails on any other count. The installed source is read back from the catalog and
-- re-created with the guard prepended inside its own block, so request classification, command
-- receipts and the SQLSTATE-to-status mapping run exactly as written, and a fault in the guard
-- cannot be swallowed by the handler's EXCEPTION block. The marker comment makes this idempotent.
DO $p01do$
DECLARE
    shape text := 'shop.admin_request(text,text,integer,text,text,text,text,text,text,text)';
    source text;
BEGIN
    IF to_regprocedure(shape) IS NULL THEN
        RETURN;
    END IF;
    SELECT prosrc INTO source FROM pg_proc WHERE oid = shape::regprocedure;
    IF source IS NULL OR position('p01-rbac-guard' IN source) > 0 THEN
        RETURN;
    END IF;
    -- The dispatcher's source ends with a bare `END`, which terminates a top-level block but is
    -- only a statement once nested, so the nested copy needs its own terminator.
    source := rtrim(source);
    IF right(source, 1) <> ';' THEN
        source := source || ';';
    END IF;
    EXECUTE format($p01wrap$CREATE OR REPLACE FUNCTION shop.admin_request(t text, who text,
        route integer, rid text, sub_id text, third_id text, payload text, pairs text,
        expected text, last_event text) RETURNS text LANGUAGE plpgsql
        SET search_path = pg_catalog AS $p01body$
    BEGIN
        -- p01-rbac-guard
        IF shop.p01_refused(t, who, route, payload) THEN RETURN '403'; END IF;
        %s
    END
    $p01body$
    $p01wrap$, source);
END $p01do$;
