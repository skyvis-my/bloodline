SET LOCAL search_path = hp, pg_catalog, public;
-- Runtime authorisation. roles.sql provisions the four NOLOGIN roles before any migration
-- runs, and an absent role aborts this file instead of shipping a deployment with partial
-- grants. Nothing here creates or alters a role.

-- Close default execution before granting individual entrypoints.
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA hp FROM PUBLIC;
GRANT USAGE ON SCHEMA hp TO hp_maker, hp_checker, hp_worker, hp_auditor;

-- The granted entrypoints reach the ledger as the schema owner, which is what lets the runtime
-- roles hold no table privilege at all. The pinned path keeps a temporary relation from
-- shadowing a ledger name inside the definer body.
ALTER FUNCTION hp.post(text, text, text, text) SECURITY DEFINER;
ALTER FUNCTION hp.post(text, text, text, text) SET search_path = pg_catalog, hp, pg_temp;
ALTER FUNCTION hp.post_status(text, text, text, text) SECURITY DEFINER;
ALTER FUNCTION hp.post_status(text, text, text, text) SET search_path = pg_catalog, hp, pg_temp;
ALTER FUNCTION hp.approve(text, text, text) SECURITY DEFINER;
ALTER FUNCTION hp.approve(text, text, text) SET search_path = pg_catalog, hp, pg_temp;
ALTER FUNCTION hp.claim(text, integer) SECURITY DEFINER;
ALTER FUNCTION hp.claim(text, integer) SET search_path = pg_catalog, hp, pg_temp;
ALTER FUNCTION hp.finish(text, text, text) SECURITY DEFINER;
ALTER FUNCTION hp.finish(text, text, text) SET search_path = pg_catalog, hp, pg_temp;
ALTER FUNCTION hp.fail_delivery(text, text, text) SECURITY DEFINER;
ALTER FUNCTION hp.fail_delivery(text, text, text) SET search_path = pg_catalog, hp, pg_temp;

-- A deferred constraint check runs at its caller's COMMIT, once the entrypoint's definer
-- context has been left, so the journal guard needs the owner's identity as well.
ALTER FUNCTION hp.check_journal_legs() SECURITY DEFINER;
ALTER FUNCTION hp.check_journal_legs() SET search_path = pg_catalog, hp, pg_temp;

-- The renamed post and approve bodies stay ungranted: they skip authority, so holding the
-- wrapper must not make the unguarded path reachable.
GRANT EXECUTE ON FUNCTION hp.post(text, text, text, text),
                               hp.post_status(text, text, text, text) TO hp_maker;
GRANT EXECUTE ON FUNCTION hp.approve(text, text, text) TO hp_checker;
GRANT EXECUTE ON FUNCTION hp.claim(text, integer), hp.finish(text, text, text),
                               hp.fail_delivery(text, text, text) TO hp_worker;

-- Evidence is read through views, which are evaluated as their owner, so hp_auditor answers
-- reconciliation questions without holding a privilege on any live table.
GRANT SELECT ON hp.discrepancies, hp.balance_drift, hp.delivery_health,
                hp.reconciliation TO hp_auditor;
