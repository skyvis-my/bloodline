CREATE INDEX CONCURRENTLY IF NOT EXISTS outbox_pending
    ON hp.outbox (tenant, request_key) WHERE NOT delivered;
