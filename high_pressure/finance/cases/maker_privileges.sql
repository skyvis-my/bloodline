-- The maker role reaches money only through its granted entrypoints: an approved
-- instruction posts, while every direct table write and every unguarded internal
-- path stays closed. hp.ready() reports the grant list; this proves it is enforced.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'hp_maker') THEN
        RAISE EXCEPTION 'The hp_maker runtime role is not provisioned, so its grants cannot be exercised';
    END IF;
    IF hp.authorized('t', 'maker', 'post') IS DISTINCT FROM true
       OR hp.authorized('t', 'checker', 'approve') IS DISTINCT FROM true THEN
        RAISE EXCEPTION 'Expected live maker posting and checker approval authority from the fixture';
    END IF;
    IF hp.approve('t', 'i', 'checker') IS DISTINCT FROM 'approved' THEN
        RAISE EXCEPTION 'Expected the checker approval before the role switch';
    END IF;
END $$;

SET LOCAL ROLE hp_maker;

DO $$
DECLARE
    rel record;
    attack text;
    reached integer := 0;
    outcome text;
BEGIN
    IF current_user IS DISTINCT FROM 'hp_maker' THEN
        RAISE EXCEPTION 'The transaction did not assume the hp_maker role';
    END IF;

    -- Privileges are resolved before any trigger runs, so a row-less update probes
    -- the grant on every relation without depending on that relation's own guards.
    FOR rel IN
        SELECT c.relname, a.attname AS colname
          FROM pg_catalog.pg_class AS c
          JOIN pg_catalog.pg_namespace AS n ON n.oid = c.relnamespace
          JOIN LATERAL (
                SELECT att.attname
                  FROM pg_catalog.pg_attribute AS att
                 WHERE att.attrelid = c.oid
                   AND att.attnum > 0
                   AND NOT att.attisdropped
                   AND att.attgenerated = ''
                   AND att.attidentity = ''
                 ORDER BY att.attnum
                 LIMIT 1
          ) AS a ON true
         WHERE n.nspname = 'hp'
           AND c.relkind IN ('r', 'p')
         ORDER BY c.relname
    LOOP
        reached := reached + 1;
        BEGIN
            EXECUTE format('UPDATE hp.%I SET %I = %I WHERE false',
                           rel.relname, rel.colname, rel.colname);
            RAISE EXCEPTION SQLSTATE 'P0004'
                USING MESSAGE = format('hp_maker updated table %s', rel.relname);
        EXCEPTION WHEN insufficient_privilege THEN
            -- Denial through a missing schema grant would hide every table grant.
            IF SQLERRM LIKE '%for schema hp%' THEN
                RAISE EXCEPTION 'hp_maker was refused on the hp schema rather than on table %s',
                    rel.relname;
            END IF;
        END;
    END LOOP;
    IF reached = 0 THEN
        RAISE EXCEPTION 'No hp relations were available to probe';
    END IF;

    -- Each statement would otherwise change a row, so a grant leak is reported here
    -- instead of surfacing later as an unrelated guard or constraint failure.
    FOREACH attack IN ARRAY ARRAY[
        'INSERT INTO hp.instructions (tenant, id, maker, src, dst, currency, amount)'
            || ' VALUES (''t'', ''priv'', ''maker'', ''a'', ''b'', ''MYR'', 100)',
        'INSERT INTO hp.receipts (tenant, actor, request_id, instruction)'
            || ' VALUES (''t'', ''maker'', ''priv-key'', ''i'')',
        'INSERT INTO hp.audit (tenant, instruction, actor, event)'
            || ' VALUES (''t'', ''i'', ''maker'', ''posted'')',
        'INSERT INTO hp.outbox (tenant, instruction) VALUES (''t'', ''i'')',
        'UPDATE hp.approvals SET expires_at = clock_timestamp() + interval ''1 day'''
            || ' WHERE tenant = ''t'' AND instruction = ''i''',
        'UPDATE hp.accounts SET balance = balance - 1 WHERE tenant = ''t'' AND id = ''a''',
        'UPDATE hp.members SET can_approve = true WHERE tenant = ''t'' AND actor = ''maker''',
        'DELETE FROM hp.outbox WHERE tenant = ''t'' AND instruction = ''i'''
    ]
    LOOP
        BEGIN
            EXECUTE attack;
            RAISE EXCEPTION SQLSTATE 'P0004'
                USING MESSAGE = format('hp_maker wrote directly: %s', attack);
        EXCEPTION WHEN insufficient_privilege THEN
            IF SQLERRM LIKE '%for schema hp%' THEN
                RAISE EXCEPTION 'hp_maker was refused on the hp schema rather than by table grants: %s',
                    attack;
            END IF;
        END;
    END LOOP;

    -- The renamed bodies skip authority, so only the granted wrappers may run.
    BEGIN
        PERFORM hp.post_internal('t', 'i', 'maker', 'internal-key');
        RAISE EXCEPTION SQLSTATE 'P0004'
            USING MESSAGE = 'hp_maker could execute the unguarded post body';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;
    BEGIN
        PERFORM hp.approve('t', 'i', 'other');
        RAISE EXCEPTION SQLSTATE 'P0004'
            USING MESSAGE = 'hp_maker could execute the checker approval entrypoint';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;
    BEGIN
        PERFORM count(*) FROM hp.claim('maker-lease', 60);
        RAISE EXCEPTION SQLSTATE 'P0004'
            USING MESSAGE = 'hp_maker could execute the worker claim entrypoint';
    EXCEPTION WHEN insufficient_privilege THEN
        NULL;
    END;

    BEGIN
        outcome := hp.post('t', 'i', 'maker', 'maker-key');
    EXCEPTION WHEN insufficient_privilege THEN
        RAISE EXCEPTION 'The granted maker entrypoint is not executable under hp_maker: %s', SQLERRM;
    END;
    IF outcome IS DISTINCT FROM 'posted' THEN
        RAISE EXCEPTION 'hp_maker could not post the approved instruction, got %s', outcome;
    END IF;
    IF hp.post('t', 'i', 'maker', 'maker-key') IS DISTINCT FROM 'replayed' THEN
        RAISE EXCEPTION 'hp_maker could not replay its own receipt';
    END IF;
    IF hp.post_status('t', 'i', 'maker', 'maker-key') IS DISTINCT FROM 'confirmed' THEN
        RAISE EXCEPTION 'hp_maker could not reconcile its own posting';
    END IF;
END $$;

RESET ROLE;

DO $$
DECLARE
    events text[];
BEGIN
    IF current_user IS DISTINCT FROM session_user THEN
        RAISE EXCEPTION 'The harness identity was not restored after the maker probes';
    END IF;
    IF (SELECT posted FROM hp.instructions WHERE tenant = 't' AND id = 'i') IS DISTINCT FROM true
       OR (SELECT approved_by FROM hp.instructions WHERE tenant = 't' AND id = 'i')
            IS DISTINCT FROM 'checker' THEN
        RAISE EXCEPTION 'The maker post did not record the approved instruction';
    END IF;
    IF (SELECT count(*) FROM hp.accounts
        WHERE tenant = 't' AND revision = 1
          AND ((id = 'a' AND balance = 600) OR (id = 'b' AND balance = 400)))
        IS DISTINCT FROM 2 THEN
        RAISE EXCEPTION 'Expected exactly one MYR 4.00 transfer through the granted entrypoint';
    END IF;
    IF (SELECT count(*) FROM hp.receipts) IS DISTINCT FROM 1
       OR (SELECT instruction FROM hp.receipts
           WHERE tenant = 't' AND actor = 'maker' AND request_id = 'maker-key')
            IS DISTINCT FROM 'i' THEN
        RAISE EXCEPTION 'Expected exactly the maker receipt for the posted instruction';
    END IF;
    IF (SELECT count(*) FROM hp.journal) IS DISTINCT FROM 2
       OR (SELECT sum(delta) FROM hp.journal) IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'Expected one balanced pair of journal legs';
    END IF;
    SELECT array_agg(actor || ':' || event ORDER BY actor || ':' || event)
      INTO events
      FROM hp.audit
     WHERE tenant = 't' AND instruction = 'i';
    IF events IS DISTINCT FROM ARRAY['checker:approved', 'maker:posted'] THEN
        RAISE EXCEPTION 'Expected the approval and posting audit trail, got %s', events;
    END IF;
    IF (SELECT count(*) FROM hp.approvals WHERE tenant = 't' AND instruction = 'i')
        IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected one approval lifetime row';
    END IF;
    IF (SELECT count(*) FROM hp.outbox
        WHERE tenant = 't' AND instruction = 'i' AND delivered_at IS NULL)
        IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Expected one pending outbox entry for the posted instruction';
    END IF;
    IF EXISTS (SELECT 1 FROM hp.instructions WHERE id = 'priv')
       OR EXISTS (SELECT 1 FROM hp.receipts WHERE request_id = 'priv-key') THEN
        RAISE EXCEPTION 'A refused direct write left a row behind';
    END IF;
    IF (SELECT count(*) FROM hp.discrepancies) IS DISTINCT FROM 0 THEN
        RAISE EXCEPTION 'The maker post left incomplete evidence';
    END IF;
END $$;
