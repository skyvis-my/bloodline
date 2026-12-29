\set ON_ERROR_STOP on

DO $$
BEGIN
    IF pg_is_in_recovery() THEN
        RAISE EXCEPTION 'durability check requires a primary server';
    ELSIF current_setting('fsync') <> 'on' THEN
        RAISE EXCEPTION 'durability check requires fsync = on';
    ELSIF current_setting('full_page_writes') <> 'on' THEN
        RAISE EXCEPTION 'durability check requires full_page_writes = on';
    ELSIF current_setting('synchronous_commit') NOT IN ('local', 'on', 'remote_write', 'remote_apply') THEN
        RAISE EXCEPTION 'durability check requires synchronous_commit to wait for local WAL flush';
    ELSIF current_setting('wal_level') NOT IN ('replica', 'logical') THEN
        RAISE EXCEPTION 'durability check requires wal_level = replica or logical';
    END IF;
END
$$;
