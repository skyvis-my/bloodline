SET LOCAL search_path = hp, pg_catalog, public;
CREATE VIEW discrepancies AS
SELECT i.tenant, i.id AS instruction, evidence.reason
FROM instructions AS i
CROSS JOIN LATERAL (VALUES
    ('journal', NOT EXISTS (
        SELECT 1 FROM journal AS j
        WHERE j.tenant = i.tenant AND j.instruction = i.id
          AND j.account = i.src AND j.delta = -i.amount
    ) OR NOT EXISTS (
        SELECT 1 FROM journal AS j
        WHERE j.tenant = i.tenant AND j.instruction = i.id
          AND j.account = i.dst AND j.delta = i.amount
    )),
    ('receipt', NOT EXISTS (
        SELECT 1 FROM receipts AS r
        WHERE r.tenant = i.tenant AND r.instruction = i.id AND r.actor = i.maker
    )),
    ('audit', NOT EXISTS (
        SELECT 1 FROM audit AS a
        WHERE a.tenant = i.tenant AND a.instruction = i.id
          AND a.event = 'approved' AND a.actor = i.approved_by
    ) OR NOT EXISTS (
        SELECT 1 FROM audit AS a
        WHERE a.tenant = i.tenant AND a.instruction = i.id
          AND a.event = 'posted' AND a.actor = i.maker
    )),
    ('outbox', NOT EXISTS (
        SELECT 1 FROM outbox AS o
        WHERE o.tenant = i.tenant AND o.instruction = i.id
    ))
) AS evidence(reason, missing)
WHERE i.posted AND evidence.missing;
