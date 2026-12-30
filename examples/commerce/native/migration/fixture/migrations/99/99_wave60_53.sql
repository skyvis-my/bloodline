
SET search_path = market, pg_catalog;

-- Admin order transfers are stored as one transfer change per request with a
-- single TRANSFER_CUSTOMER action. 99_wave60_52.sql already owns the
-- market.order_change_actions identifier as a function over market.edits, so
-- these relations keep transfer-specific names. The presented accept token is
-- held only as a digest, so the readable action document never carries the
-- credential that grants the transfer.
CREATE TABLE IF NOT EXISTS market.transfer_changes (
    tenant text NOT NULL,
    id text NOT NULL DEFAULT 'och_'||replace(gen_random_uuid()::text,'-',''),
    order_id text NOT NULL,
    change_type text NOT NULL DEFAULT 'transfer'
        CHECK (change_type IN ('transfer')),
    status text NOT NULL DEFAULT 'requested'
        CHECK (status IN ('requested','confirmed','declined','cancelled')),
    description text NOT NULL DEFAULT '' CHECK (octet_length(description) <= 1024),
    internal_note text NOT NULL DEFAULT '' CHECK (octet_length(internal_note) <= 1024),
    update_order_email boolean NOT NULL DEFAULT false,
    requested_by text NOT NULL,
    created_by text NOT NULL,
    confirmed_by text,
    confirmed_at timestamp with time zone,
    declined_by text,
    declined_at timestamp with time zone,
    cancelled_at timestamp with time zone,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant,id),
    CHECK (btrim(tenant) <> '' AND btrim(order_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(order_id) BETWEEN 1 AND 64),
    CHECK (btrim(requested_by) <> '' AND btrim(created_by) <> ''
        AND octet_length(requested_by) BETWEEN 1 AND 150
        AND octet_length(created_by) BETWEEN 1 AND 150),
    CHECK (confirmed_by IS NULL OR (btrim(confirmed_by) <> ''
        AND octet_length(confirmed_by) BETWEEN 1 AND 150)),
    CHECK (declined_by IS NULL OR (btrim(declined_by) <> ''
        AND octet_length(declined_by) BETWEEN 1 AND 150)),
    CHECK ((status <> 'confirmed' OR (confirmed_at IS NOT NULL AND confirmed_by IS NOT NULL))
        AND (status <> 'declined' OR (declined_at IS NOT NULL AND declined_by IS NOT NULL))
        AND (status <> 'cancelled' OR cancelled_at IS NOT NULL)),
    FOREIGN KEY (tenant,order_id) REFERENCES market.orders(tenant,id)
);

CREATE UNIQUE INDEX IF NOT EXISTS transfer_changes_open ON market.transfer_changes (tenant,order_id)
    WHERE change_type = 'transfer' AND status = 'requested';
CREATE INDEX IF NOT EXISTS transfer_changes_order ON market.transfer_changes (tenant,order_id,created_at);

CREATE TABLE IF NOT EXISTS market.transfer_actions (
    tenant text NOT NULL,
    id text NOT NULL DEFAULT 'oca_'||replace(gen_random_uuid()::text,'-',''),
    change_id text NOT NULL,
    order_id text NOT NULL,
    version bigint NOT NULL DEFAULT 2 CHECK (version > 0),
    action text NOT NULL CHECK (action = 'TRANSFER_CUSTOMER'),
    reference text NOT NULL CHECK (reference = 'customer'),
    reference_id text NOT NULL,
    details jsonb NOT NULL DEFAULT '{}'::jsonb
        CHECK (jsonb_typeof(details) = 'object' AND octet_length(details::text) <= 2048
            AND (details -> 'token') IS NULL AND (details -> 'token_digest') IS NULL),
    token_digest bytea,
    applied_at timestamp with time zone,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant,id),
    UNIQUE (tenant,change_id,action,reference_id),
    CHECK (btrim(tenant) <> '' AND btrim(change_id) <> '' AND btrim(order_id) <> ''
        AND btrim(reference_id) <> ''),
    CHECK (octet_length(id) BETWEEN 1 AND 64 AND octet_length(change_id) BETWEEN 1 AND 64
        AND octet_length(order_id) BETWEEN 1 AND 64
        AND octet_length(reference_id) BETWEEN 1 AND 150),
    CHECK (details ->> 'original_email' IS NOT NULL
        AND details ->> 'new_email' IS NOT NULL),
    FOREIGN KEY (tenant,change_id) REFERENCES market.transfer_changes(tenant,id) ON DELETE CASCADE,
    FOREIGN KEY (tenant,order_id) REFERENCES market.orders(tenant,id)
);

CREATE UNIQUE INDEX IF NOT EXISTS transfer_action_token ON market.transfer_actions
    (tenant,token_digest) WHERE token_digest IS NOT NULL;
