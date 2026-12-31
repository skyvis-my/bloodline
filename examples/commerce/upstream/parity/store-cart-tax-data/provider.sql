-- The pinned integration app installs this provider only for the tax-data suite.
INSERT INTO public.tax_provider (id) VALUES ('tax-data-provider') ON CONFLICT (id) DO NOTHING;

-- Upstream keeps the module's geographic breakdown options in its app config, outside the schema,
-- so this lane registers them as the store role's login default for this database rather than
-- adding a relation to the shop namespace (native/checks/storage.sql). The server starts after
-- this file, so it reads them through shop.cart_provider_data; every other database, and a
-- production install that never runs this fixture, leaves the options unset and the payload NULL.
DO $$
BEGIN
    EXECUTE format(
        'ALTER ROLE shop IN DATABASE %I SET shop.cart_provider_options = %L',
        current_database(),
        '{"tax-data-provider": {"state_rate": 4.0, "county_rate": 3.0, "city_rate": 1.9}}'
    );
END $$;
