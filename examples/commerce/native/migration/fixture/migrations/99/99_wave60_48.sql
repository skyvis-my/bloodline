SET search_path = market, pg_catalog;

-- An invitation grants seats, not one role. Upstream keeps the seat list beside the invite and
-- moves it onto the user when the invite is redeemed, so the single legacy role becomes optional
-- and the seats get their own table shaped like market.user_roles, which is where they land.
ALTER TABLE market.invites ALTER COLUMN role DROP NOT NULL;

-- The window is a property of the invitation rather than of the last send: a resend rotates the
-- token and has to extend the window with it, and an acceptance has one number to compare against.
-- Seven days matches the upstream invite token lifetime, and the table default keeps every writer
-- honest about it, including a resend that only rotates.
ALTER TABLE market.invites
    ADD COLUMN expires_at timestamp with time zone NOT NULL
        DEFAULT CURRENT_TIMESTAMP + interval '7 days',
    ADD COLUMN metadata jsonb;

ALTER TABLE market.invites
    ADD CONSTRAINT invites_window_after_creation
        CHECK (expires_at > created_at),
    ADD CONSTRAINT invites_metadata_object
        CHECK (metadata IS NULL OR jsonb_typeof(metadata) = 'object');

-- A list read walks one tenant's invitations in the order they were sent, which the primary key
-- cannot answer. Digest lookup and single-row redemption already have their own indexes.
CREATE INDEX invites_order_idx ON market.invites (tenant, created_at, id);

-- Seats are named by handle and qualified by scope, exactly as the user seats they become, so an
-- invitation cannot offer a seat the directory would later refuse to record. There is deliberately
-- no id column: the pair (tenant, invite_id) is the identity of the assignment set, and the extra
-- column would advertise this join table as a browsable entity in the admin view registry.
CREATE TABLE market.invite_roles (
    tenant     text    NOT NULL,
    invite_id  text    NOT NULL,
    role       text    NOT NULL,
    scope      text    NOT NULL DEFAULT '',
    scope_id   text    NOT NULL DEFAULT '',
    granted_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, invite_id, scope, scope_id, role),
    FOREIGN KEY (tenant, invite_id) REFERENCES market.invites(tenant, id) ON DELETE CASCADE,
    CHECK (btrim(tenant) <> '' AND btrim(invite_id) <> ''),
    CHECK (octet_length(invite_id) BETWEEN 1 AND 64),
    CHECK (role COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,31}\Z'),
    CHECK (scope = '' OR scope COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,31}\Z'),
    CHECK ((scope = '') = (scope_id = '')),
    CHECK (scope = '' OR (octet_length(scope_id) BETWEEN 1 AND 64
        AND scope_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]*\Z'))
);
