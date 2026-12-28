SET LOCAL search_path = hp, pg_catalog, public;
CREATE VIEW hp.delivery_health (tenant, pending, leased, quarantined, delivered, oldest_pending) AS
WITH classified AS (
    SELECT o.tenant,
        CASE
            WHEN o.delivered_at IS NOT NULL THEN 'delivered'
            WHEN o.quarantined_at IS NOT NULL THEN 'quarantined'
            -- Mirrors the lease test in hp.claim, so pending counts only rows a worker can take.
            WHEN o.lease_until IS NOT NULL AND o.lease_until > clock_timestamp() THEN 'leased'
            ELSE 'pending'
        END AS state,
        o.available_at
    FROM hp.outbox AS o
)
SELECT i.tenant,
    count(*) FILTER (WHERE classified.state = 'pending') AS pending,
    count(*) FILTER (WHERE classified.state = 'leased') AS leased,
    count(*) FILTER (WHERE classified.state = 'quarantined') AS quarantined,
    count(*) FILTER (WHERE classified.state = 'delivered') AS delivered,
    min(classified.available_at) FILTER (WHERE classified.state = 'pending') AS oldest_pending
FROM (SELECT DISTINCT tenant FROM hp.instructions) AS i
LEFT JOIN classified ON classified.tenant = i.tenant
GROUP BY i.tenant;

CREATE VIEW hp.reconciliation (tenant, resource, reason) AS
SELECT drift.tenant, drift.account AS resource, 'balance_drift'::text AS reason
FROM hp.balance_drift AS drift
-- Drift reports accounts and discrepancies report instructions, so the reason token keeps the rows distinct.
UNION ALL
SELECT evidence.tenant, evidence.instruction AS resource, evidence.reason
FROM hp.discrepancies AS evidence;
