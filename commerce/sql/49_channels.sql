-- Sales-channel product membership for the market tenant model. Apply after 01_catalog.sql, which creates the
-- market schema pinned below and the products being listed, and after 14_channels.sql, which registers the
-- channels they are sold through. 02_orders.sql is not a prerequisite: no column here names a cart or an
-- order. As in the other migrations, everything is qualified and no grants are declared: provisioning decides
-- which logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per product a channel sells, which is the whole contract: a product is on a channel or it is not.
-- The triple is the key market.channellinks.list reads a channel by and the set market.channellinks.update
-- replaces, so a product is listed once per channel; a second row for the same triple would give one
-- storefront two answers for one listing.
--
-- Both sides are checked against the registry that owns them. A membership naming an unregistered channel or
-- an unlisted product could never be read back through either registry, and an orphan row would be a product
-- on sale somewhere the tenant does not sell. The handle widths restate the parser's own bound, as
-- market.stock_levels does, so a write that reached this table beside market.channellinks still cannot name a
-- handle no path can address; octets, because the parser bounds bytes.
--
-- Nothing here prices or counts a product on a channel: that belongs to market.pricelists and
-- market.stock_levels. Because only the fact of membership is stored, there is no mutable column to update,
-- and removing a channel or a product is restricted rather than cascading, as in 31_levels.sql. A listing
-- that vanished with the product it named is indistinguishable from one an operator corrected.
--
-- created_at records when a product joined the channel. market.channellinks.update writes around it instead of
-- rebuilding the set, so re-sending an unchanged listing leaves each timestamp where it was.
CREATE TABLE market.channel_products (
    tenant     text   NOT NULL,
    channel_id text   NOT NULL,
    product_id text   NOT NULL,
    created_at timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, channel_id, product_id),
    FOREIGN KEY (tenant, channel_id) REFERENCES market.channels(tenant, id),
    FOREIGN KEY (tenant, product_id) REFERENCES market.products(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(channel_id) <> '' AND btrim(product_id) <> ''),
    CHECK (octet_length(channel_id) BETWEEN 1 AND 64 AND octet_length(product_id) BETWEEN 1 AND 64)
);

-- The primary key leads with tenant and orders by channel within it, which is the access path list() reads a
-- channel's membership through and what the check on removing a channel walks. The product side is the one
-- lookup neither key leads with: it answers which channels sell a product, and it is what the check on
-- removing a product has to walk, so it gets its own index.
CREATE INDEX channel_products_product_idx ON market.channel_products (tenant, product_id);
