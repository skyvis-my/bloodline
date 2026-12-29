-- Admin notification queue for the market schema. Apply after 01_catalog.sql, which creates the market
-- schema itself; nothing here reads a catalog or an order row, so staff can queue notices before the first
-- product is published. As in the other migrations here, everything is qualified and the search_path is
-- pinned, and no grants are declared: provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per notification an operator queued for the tenant. id is issued by market.notifications and
-- never rewritten, so a notice stays addressable after newer ones arrive; because the writer mints it, two
-- posts of the same text are two rows rather than an overwrite of text somebody may already be reading.
-- A row is never updated: the queue carries no read marker and no delivery state, which is what makes list
-- the newest rows rather than an unread set, and what makes retiring a notice an aging-out, not a write.
--
-- The text bounds mirror the ones market.notifications.parse applies, restated here so a writer that skips
-- the module cannot grow a row past what one read of the window returns, and btrim holds the non-blank rule
-- for every login: an empty notice is the one thing a listing cannot recover once the row exists.
CREATE TABLE market.notifications (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    title      text   NOT NULL CHECK (octet_length(title) <= 256),
    message    text   NOT NULL CHECK (octet_length(message) <= 1024),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(title) <> '' AND btrim(message) <> '')
);

-- The queue is read as the newest window for one tenant. The primary key answers the lookup by id and
-- nothing else, so without this access path every list read sorts the tenant's whole history.
CREATE INDEX notifications_recent_idx ON market.notifications (tenant, created_at DESC, id DESC);
