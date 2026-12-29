-- Original Admin store document, from Medusa v2.25.6
-- packages/modules/store/src/models/store.ts and packages/medusa/src/api/admin/stores.
-- See ../upstream/LICENSE and ../upstream/check.mjs for provenance.
-- Stores carry supported_currencies and default_sales_channel_id. A store keeps no country of its
-- own in that shape, so country becomes optional while currency stays NOT NULL: the promo option
-- list in 69_promorules.sql reads DISTINCT currency from market.stores.
ALTER TABLE market.stores ALTER COLUMN country DROP NOT NULL;

ALTER TABLE market.stores ADD COLUMN default_sales_channel_id text
    CHECK (default_sales_channel_id COLLATE "C" ~ '^[a-z0-9][a-z0-9_-]{0,63}\Z');

CREATE TABLE market.store_currencies (
    tenant text NOT NULL,
    store_id text NOT NULL,
    currency_code text NOT NULL CHECK(currency_code COLLATE "C" ~ '^[a-z]{3}\Z'),
    is_default boolean NOT NULL DEFAULT false,
    position integer NOT NULL CHECK (position BETWEEN 1 AND 100),
    PRIMARY KEY (tenant,store_id,currency_code),
    UNIQUE (tenant,store_id,position),
    FOREIGN KEY (tenant,store_id) REFERENCES market.stores(tenant,id) ON DELETE CASCADE,
    FOREIGN KEY (currency_code) REFERENCES market.currency_catalog(code)
);
CREATE UNIQUE INDEX store_currencies_one_default ON market.store_currencies(tenant,store_id)
    WHERE is_default;

-- Stores created through the legacy five-member body only carry a single currency.
INSERT INTO market.store_currencies (tenant,store_id,currency_code,is_default,position)
SELECT s.tenant,s.id,s.currency,true,1 FROM market.stores s
WHERE EXISTS (SELECT FROM market.currency_catalog c WHERE c.code=s.currency)
ON CONFLICT (tenant,store_id,currency_code) DO NOTHING;

CREATE FUNCTION market.supported_currencies(t text, shop text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, market AS $$
    SELECT coalesce(jsonb_agg(jsonb_build_object('currency_code',currency_code,'is_default',is_default)
        ORDER BY position),'[]'::jsonb)
    FROM market.store_currencies WHERE tenant=t AND store_id=shop
$$;

-- A function rather than a view: storefront/sql/runtime_grants.sql hands shop the tables it lists
-- and names its views one by one, and a new view would need a line there.
CREATE FUNCTION market.store_document(t text, shop text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog, market AS $$
    SELECT (to_jsonb(s)-'tenant')||jsonb_build_object(
        'default_currency_code',s.currency,
        'supported_currencies',market.supported_currencies(s.tenant,s.id),
        'supported_locales',market.supported_locales(s.tenant,s.id))
    FROM market.stores s WHERE s.tenant=t AND s.id=shop
$$;
