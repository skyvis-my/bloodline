-- Run after the paired HTTP trial on a fresh seed with psql -v strict=true or -v strict=false.
\set ON_ERROR_STOP on
BEGIN READ ONLY;
SELECT set_config('commerce_trial.strict', (:'strict')::boolean::text, true) AS trial_mode \gset

DO $$
DECLARE
    strict_mode boolean := current_setting('commerce_trial.strict')::boolean;
    expected_tea bigint := CASE WHEN strict_mode THEN 101 ELSE 107 END;
    expected_unkeyed integer := CASE WHEN strict_mode THEN 0 ELSE 2 END;
    stock_path text := '/admin/products/tea/stock';
    demo_tea bigint;
    second_tea bigint;
    demo_mug bigint;
BEGIN
    SELECT stock INTO demo_tea FROM market.products WHERE tenant='demo' AND id='tea';
    SELECT stock INTO second_tea FROM market.products WHERE tenant='second' AND id='tea';
    SELECT stock INTO demo_mug FROM market.products WHERE tenant='demo' AND id='mug';
    IF demo_tea IS DISTINCT FROM expected_tea OR second_tea IS DISTINCT FROM 5 OR demo_mug IS DISTINCT FROM 1 THEN
        RAISE EXCEPTION 'Stock mismatch. Expected demo tea %, second tea 5, demo mug 1. Found %, %, %.',
            expected_tea, demo_tea, second_tea, demo_mug;
    END IF;

    IF (SELECT count(*) FROM critical.commands WHERE resource LIKE '/admin/products/%/stock') <> 2
       OR (SELECT count(*) FROM critical.commands WHERE request_key IN ('receive-tea','receive-more')) <> 2
       OR (SELECT count(DISTINCT c.request_key)
           FROM critical.commands c JOIN critical.journal j USING (command_id,tenant,subject,operation,resource)
           WHERE c.tenant='demo' AND c.subject='admin' AND c.operation='POST' AND c.resource=stock_path
             AND c.request_key IN ('receive-tea','receive-more')) <> 2
    THEN RAISE EXCEPTION 'Expected one demo admin restock command and matching journal row for each receipt key';
    END IF;

    IF (SELECT count(*) FROM critical.journal WHERE resource LIKE '/admin/products/%/stock') <> 2 + expected_unkeyed
       OR (SELECT count(*) FROM critical.journal WHERE resource=stock_path AND command_id IS NULL
           AND tenant='demo' AND subject='admin' AND operation='POST') <> expected_unkeyed
    THEN RAISE EXCEPTION 'Expected two keyed and % unkeyed restock journal rows', expected_unkeyed;
    END IF;

    RAISE NOTICE 'Verified demo tea stock %, second tenant tea stock 5, demo mug stock 1, and two keyed and % unkeyed restocks',
        demo_tea, expected_unkeyed;
END $$;

COMMIT;
