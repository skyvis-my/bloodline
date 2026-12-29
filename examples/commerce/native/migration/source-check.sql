\set ON_ERROR_STOP on

BEGIN READ ONLY;
SET LOCAL search_path = pg_catalog;
DO $$
BEGIN
    IF EXISTS (SELECT FROM critical.tasks WHERE state <> 'done') THEN
        RAISE EXCEPTION 'Resolve every unfinished or quarantined legacy Critical task before snapshotting';
    END IF;
END $$;

SELECT 'command receipts' AS legacy_history,count(*) FROM critical.commands
UNION ALL SELECT 'archived receipt keys',count(*) FROM critical.receipt_keys
UNION ALL SELECT 'journal entries',count(*) FROM critical.journal
UNION ALL SELECT 'task records',count(*) FROM critical.tasks
UNION ALL SELECT 'outbox entries',count(*) FROM market.outbox;
COMMIT;
