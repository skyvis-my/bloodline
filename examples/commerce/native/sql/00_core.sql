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

CREATE FUNCTION shop.owned(t text, who text, rid text) RETURNS public.cart
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE found_cart public.cart;
BEGIN
    SELECT * INTO found_cart FROM public.cart
    WHERE id = rid AND metadata->>'tenant' = t AND metadata->>'subject' = who
      AND coalesce(metadata->>'store_key','') = coalesce(current_setting('shop.store_key',true),'')
      AND (metadata->>'store_key' IS NULL OR current_setting('shop.channels',true)::jsonb ? sales_channel_id)
      AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF found_cart.completed_at IS NOT NULL THEN PERFORM shop.reject(409); END IF;
    RETURN found_cart;
END $$;
