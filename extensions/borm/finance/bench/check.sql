SELECT json_build_object(
    'posted', (SELECT count(*) FROM hp.instructions WHERE posted),
    'receipts', (SELECT count(*) FROM hp.receipts WHERE request_id = 'k-' || instruction),
    'legs', (SELECT count(*) FROM hp.journal),
    'audit', (SELECT count(*) FROM hp.audit WHERE event = 'posted'),
    'pending', (SELECT pending FROM hp.delivery_health WHERE tenant='t'),
    'oldest_ms', (SELECT round(extract(epoch FROM clock_timestamp()-oldest_pending)*1000)
                  FROM hp.delivery_health WHERE tenant='t'),
    'credited', (SELECT sum(balance) FROM hp.accounts WHERE id LIKE 'b%'),
    'debited', (SELECT sum(100000-balance) FROM hp.accounts WHERE id LIKE 'a%'),
    'drift', (SELECT count(*) FROM hp.reconciliation),
    'deadlocks', (SELECT deadlocks FROM pg_stat_database WHERE datname=current_database())
);
