-- Existing rows with no event identity require explicit reconciliation before dispatch.
ALTER TABLE hp.outbox
    ADD COLUMN event_id text UNIQUE CHECK (length(event_id) = 32),
    ADD COLUMN generation bigint NOT NULL DEFAULT 0 CHECK (generation >= 0),
    ADD COLUMN lease_until bigint NOT NULL DEFAULT 0 CHECK (lease_until >= 0),
    ADD COLUMN quarantined boolean NOT NULL DEFAULT false,
    ADD CHECK (NOT (delivered AND quarantined));
CREATE INDEX hp_delivery_pending ON hp.outbox (delivered, quarantined, lease_until, event_id);
