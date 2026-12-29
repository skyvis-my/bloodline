-- Emit one record per poll, including a heartbeat when the queue is empty.
-- Keep amounts, tenant and payment identifiers out of monitoring streams.
SELECT json_build_object(
    'observed_at', statement_timestamp(),
    'unresolved', count(*),
    'unresolved_30s', count(*) FILTER (WHERE age >= interval '30 seconds'),
    'escalated', count(*) FILTER (WHERE escalated),
    'expired_reviews', count(*) FILTER (WHERE claim_until <= statement_timestamp()),
    'oldest_seconds', coalesce(max(extract(epoch FROM age)), 0)
) FROM provider_payment.reconciliation;
