-- Campaign-to-promotion links for the market tenant model. Apply after 01_catalog.sql, which creates the market
-- schema pinned below, after 19_campaigns.sql, which owns the campaigns, and after 24_pricerules.sql, which owns
-- the promotion codes; the series is applied in file order, so all three are in place before this one runs.
-- 02_orders.sql is not a prerequisite: no column here names a cart or an order. As in the other migrations,
-- everything is qualified and the search_path is pinned, and no grants are declared: provisioning decides which
-- logins reach these tables.

SET search_path = market, pg_catalog;

-- One row per campaign and one code it runs, which is the whole fact: a code is attached to a campaign or it is
-- not, and nothing here prices, counts or times a redemption. The triple is the key market.campaignlinks.list
-- reads a campaign's set by and the pair market.campaignlinks.apply settles, so a code is attached once per
-- campaign; a second row for the same triple would give one campaign two answers for the same set.
--
-- Both ends are checked against the registry that owns them. A link naming an unregistered campaign or an unfiled
-- code could never be read back through either registry, and an orphan row would be a discount running under a
-- campaign nobody put up. The widths restate the parser's own bound, as 49_channels.sql does, so a write that
-- reached this table beside market.campaignlinks still cannot name a code no path can address; octets, because the
-- parser bounds bytes. The shape of a code -- letters, digits and the two separators -- is deliberately not
-- restated: market.price_rules already holds it and the foreign key below will not accept a key it does not match,
-- while market.campaigns states no such rule of its own, so the width is the one bound that has to be carried
-- here for the campaign side to stay addressable.
--
-- A campaign is the reason a link exists, so retiring one takes its set with it: a row left behind would name a
-- campaign nothing reads back, and market.campaigns.remove retires the row without naming the links around it. A
-- code runs the other way -- it outlives every campaign that ran it, and dropping it quietly from all of them
-- would correct campaigns nobody asked about -- so removing a filed code is restricted to a writer that has
-- unlinked it first, as in 48_cataloglinks.sql.
--
-- created_at records when a code joined the campaign. market.campaignlinks.apply writes around the rows it leaves
-- alone instead of rebuilding the set, so a batch that changes nothing takes each timestamp where it was and a
-- replayed intent reads back the set it first produced.
CREATE TABLE market.campaign_promotions (
    tenant       text   NOT NULL,
    campaign_id  text   NOT NULL,
    promotion_id text   NOT NULL,
    created_at   timestamp with time zone NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant, campaign_id, promotion_id),
    FOREIGN KEY (tenant, campaign_id) REFERENCES market.campaigns(tenant, id)
        ON DELETE CASCADE,
    FOREIGN KEY (tenant, promotion_id) REFERENCES market.price_rules(tenant, id),
    CHECK (btrim(tenant) <> '' AND btrim(campaign_id) <> '' AND btrim(promotion_id) <> ''),
    CHECK (octet_length(campaign_id) BETWEEN 1 AND 32 AND octet_length(promotion_id) BETWEEN 1 AND 32)
);

-- The primary key leads with tenant and orders by campaign inside it, which is the access path list() reads a
-- campaign's set through and what the cascade above walks when a campaign is retired. The code side is the lookup
-- neither of those leads with: it answers which campaigns run a code, and it is what the restricted foreign key on
-- removing a code has to walk, so it gets its own index.
CREATE INDEX campaign_promotions_code_idx ON market.campaign_promotions (tenant, promotion_id);
