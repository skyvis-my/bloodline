-- Return reasons for the market schema. Apply after 01_catalog.sql, which creates the
-- market schema itself; nothing here depends on the catalog tables. A reason is read to be
-- quoted on a later return, so it is a tenant's own list of choices and never a row another
-- tenant can reach.

SET search_path = market, pg_catalog;

-- id is the handle a client sends back, so it is generated once and never rewritten; value
-- is the short machine name a return carries. Lengths and the character whitelist for value
-- stay with market.reasons, which refuses a draft before a row is written, so the checks
-- here only fence off anything that reached the table by another route.
CREATE TABLE market.reasons (
    tenant      text    NOT NULL,
    id          text    NOT NULL,
    value       text    NOT NULL,
    label       text    NOT NULL,
    description text    NOT NULL DEFAULT '',
    created_at  timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(value) <> '' AND btrim(label) <> ''),
    -- One name per tenant: a return that says which reason it means must resolve to exactly
    -- one row. The pair doubles as the access path for a list read in value order.
    UNIQUE (tenant, value)
);
