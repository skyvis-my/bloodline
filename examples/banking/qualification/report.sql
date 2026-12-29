SELECT json_build_object(
    'scope', 'local_postgresql_ledger',
    'postgres', current_setting('server_version'),
    'finished_at', clock_timestamp(),
    'clients', 8, 'race_acknowledgements', :acknowledgements,
    'race_unique', count(*) FILTER (WHERE tenant='race'),
    'final_entries', count(*),
    'missing_acknowledged_entries', :unique - count(*),
    'old_primary_fenced', true,
    'concurrency_ms', :race, 'crash_restart_ms', :crash,
    'promotion_ms', :promotion, 'restore_ms', :restore,
    'untested', json_build_array('host_loss', 'network_partition', 'post_backup_writes', 'http_recovery')
) FROM ledger.journal;
