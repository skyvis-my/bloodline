-- Payment collections and sessions for the market schema. Apply after 02_orders.sql.
-- Nothing here depends on the orders tables, but a promise to pay is only meaningful in a schema
-- where an order exists to record one, so the checkout migrations run first. What is depended on
-- is market.carts from 01_catalog.sql: a collection quotes the tenant/id pair and the version and
-- quote columns that migration owns. Everything is qualified and the search_path is pinned, so a
-- stray public schema on the migration login cannot redirect a write. No grants are declared here:
-- provisioning decides which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per (cart, version) the store priced. The version, currency and amount are copied out
-- of market.carts by the inserting statement and never supplied by the caller, so a collection is
-- a promise about one particular quote rather than a running balance: it says what was owed at the
-- version it names, and it is never rewritten to follow the cart forward. version repeats
-- the cart's own so the comparison that decides whether a promise is still current reads one row
-- instead of trusting the cart to be where it was.
--
-- The unique triple is what makes a replayed request return the collection that already priced
-- that version rather than open a second claim on the same quote. Like a checkout receipt, a
-- collection is evidence of what was agreed, so it does not cascade from the cart it names.
CREATE TABLE market.payment_collections (
    tenant     text   NOT NULL,
    id         text   NOT NULL,
    cart_id    text   NOT NULL,
    version    bigint NOT NULL CHECK (version >= 1),
    currency   text   NOT NULL,
    amount     bigint NOT NULL CHECK (amount >= 0),
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, cart_id, version),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(cart_id) <> ''),
    -- The same three lower-case letters market.region.valid accepts for an application. A stored
    -- currency outside that domain is not a payment in another currency, it is a row that was
    -- never quoted by anything.
    CHECK (currency ~ '^[a-z]{3}$'),
    FOREIGN KEY (tenant, cart_id) REFERENCES market.carts(tenant, id)
);

-- One row per provider asked to move the money a collection pinned. status carries exactly the
-- wire labels market.payment.label produces, so a stored status and the JSON reporting it cannot
-- drift apart by capitalisation. The surface that opens these rows has no issuer wiring, so it
-- writes 'pending' and nothing else; the domain is wider than that because a settlement workflow
-- that did speak to one is what would move a row.
--
-- The last check is that wiring stated as a row constraint: an offline payment was never
-- submitted to anyone, so no later pass may report it authorized. A row can only leave 'pending'
-- by way of a provider that is not the offline one.
--
-- The unique triple replays one provider's intent per collection instead of opening a second
-- session for it, and it is the access path the collection read takes, so no separate index is
-- declared. A session is a sub-resource of the collection that quoted it, so it goes with it.
CREATE TABLE market.payment_sessions (
    tenant        text    NOT NULL,
    id            text    NOT NULL,
    collection_id text    NOT NULL,
    provider      text    NOT NULL,
    status        text    NOT NULL DEFAULT 'pending'
                  CHECK (status IN ('pending', 'authorized', 'declined')),
    created_at    timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, id),
    UNIQUE (tenant, collection_id, provider),
    CHECK (btrim(tenant) <> '' AND btrim(id) <> '' AND btrim(collection_id) <> ''
        AND btrim(provider) <> ''),
    CHECK (status <> 'authorized' OR provider <> 'offline'),
    FOREIGN KEY (tenant, collection_id) REFERENCES market.payment_collections(tenant, id)
        ON DELETE CASCADE
);
