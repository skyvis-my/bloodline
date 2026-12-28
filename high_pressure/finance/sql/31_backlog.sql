SET LOCAL search_path = hp, pg_catalog, public;
CREATE VIEW hp.pending_review (tenant, id, amount, currency, state) AS
SELECT i.tenant,
    i.id,
    i.amount,
    i.currency,
    CASE
        -- awaiting matches the hp.approve precondition, so it only means a checker can still act.
        WHEN i.approved_by IS NULL THEN 'awaiting'
        -- Mirrors the expiry test in hp.approval_valid; a lost approvals row is not usable evidence.
        WHEN ap.expires_at > clock_timestamp() THEN 'approved'
        ELSE 'expired'
    END AS state
FROM hp.instructions AS i
LEFT JOIN hp.approvals AS ap ON ap.tenant = i.tenant AND ap.instruction = i.id
WHERE NOT i.posted;

-- Runtime roles are provisioned outside this schema and no file here creates them.
DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = 'hp_auditor') THEN
        EXECUTE 'GRANT SELECT ON hp.pending_review TO hp_auditor';
    END IF;
END;
$$;
