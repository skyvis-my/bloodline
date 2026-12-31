CREATE SCHEMA shop;
CREATE FUNCTION shop.raw(amount numeric) RETURNS jsonb LANGUAGE sql IMMUTABLE STRICT
AS $$ SELECT jsonb_build_object('value', trim_scale(amount)::text, 'precision', 20) $$;
CREATE FUNCTION shop.uid(prefix text) RETURNS text LANGUAGE sql VOLATILE STRICT
AS $$ SELECT prefix || replace(gen_random_uuid()::text, '-', '') $$;
CREATE FUNCTION shop.pid(t text, external_id text) RETURNS text LANGUAGE sql IMMUTABLE STRICT
AS $$ SELECT CASE WHEN t = 'demo' THEN external_id ELSE t || ':' || external_id END $$;
CREATE FUNCTION shop.reject(status integer) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION USING ERRCODE = 'BC' || status::text, MESSAGE = 'Commerce command refused';
END $$;

-- Domain validators may include user input in their detail. Keep it out of
-- database errors and let the HTTP adapter choose the public message.
CREATE FUNCTION shop.api_error(status integer, kind text, detail text) RETURNS void
LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.reject(status)
$$;

-- A validator that already holds the exact public wording raises here instead of shop.reject, so
-- the adapter can quote it back. Only the routes that own each phrase surface it, and the callers
-- that reach it send an id or a field name they supplied themselves, never stored data.
CREATE FUNCTION shop.refuse(kind text, message text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    RAISE EXCEPTION USING ERRCODE = CASE kind WHEN 'not_found' THEN 'BC461' ELSE 'BC460' END,
        MESSAGE = message;
END $$;

-- Quote previews run on a read-only Borm connection. Mutations use the
-- same scope predicate while taking the row lock before testing completion.
CREATE FUNCTION shop.cart_access(c public.cart, t text, who text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
      AND coalesce(c.metadata->>'store_key','') = coalesce(current_setting('shop.store_key',true),'')
      AND (c.metadata->>'store_key' IS NULL OR nullif(current_setting('shop.channels',true),'')::jsonb ? c.sales_channel_id)
      AND c.deleted_at IS NULL
$$;

CREATE FUNCTION shop.owned_read(t text, who text, rid text) RETURNS public.cart
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE found_cart public.cart;
BEGIN
    SELECT * INTO found_cart FROM public.cart c WHERE c.id = rid AND shop.cart_access(c, t, who);
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF found_cart.completed_at IS NOT NULL THEN PERFORM shop.reject(409); END IF;
    RETURN found_cart;
END $$;

CREATE FUNCTION shop.owned(t text, who text, rid text) RETURNS public.cart
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE found_cart public.cart;
BEGIN
    SELECT * INTO found_cart FROM public.cart c WHERE c.id = rid AND shop.cart_access(c, t, who) FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF found_cart.completed_at IS NOT NULL THEN PERFORM shop.reject(409); END IF;
    RETURN found_cart;
END $$;
