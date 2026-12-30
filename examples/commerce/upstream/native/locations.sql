-- The demo seed and earlier payment suite both provision stock locations.
UPDATE public.stock_location l SET deleted_at = now() WHERE shop.catalog_location_owned(l, 'demo');
\ir ../locations/providers.sql
