-- Critical binds the trusted If-Match value for this transaction. Zero means absent.
CREATE FUNCTION shop.orders_expected() RETURNS integer
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT nullif(nullif(current_setting('shop.expected', true), '')::integer, 0)
$$;
