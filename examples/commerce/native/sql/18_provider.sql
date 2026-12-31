-- A tax provider's own payload is module registration, not store data: the pinned Medusa app
-- resolves it outside the schema, and native/checks/storage.sql keeps the shop namespace free of
-- relations, so the options ride the same shop.* settings family the request scope already uses
-- (02_scope.sql:28). Unset means no provider is registered, which reads back as NULL.
-- Installed and enabled state stays data-driven from the Medusa tax_provider row the admin
-- tax-region lane writes, so no provider id or rate is named here.
CREATE FUNCTION shop.cart_provider_data(provider text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT coalesce(nullif(current_setting('shop.cart_provider_options', true), ''), '{}')::jsonb
        -> provider
    FROM public.tax_provider tp
    WHERE tp.id = provider AND tp.deleted_at IS NULL AND tp.is_enabled
$$;
