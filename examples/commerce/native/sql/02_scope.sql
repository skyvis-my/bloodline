-- Resolve the public handle without granting the application role access to key material.
CREATE FUNCTION shop.enter_scope(t text, who text, handle text, cart_key text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog AS $$
DECLARE
    allowed jsonb := '[]';
    held public.cart;
BEGIN
    IF handle <> '' THEN
        IF handle !~ '^pk_[0-9a-f]{32}$' OR NOT EXISTS (
            SELECT FROM public.api_key k WHERE k.id=shop.pid(t,handle)
              AND k.type='publishable' AND k.deleted_at IS NULL
              AND (k.revoked_at IS NULL OR k.revoked_at>statement_timestamp())
        ) THEN RETURN '403'; END IF;
        SELECT coalesce(jsonb_agg(c.id ORDER BY c.id),'[]') INTO allowed
        FROM public.publishable_api_key_sales_channel link
        JOIN public.sales_channel c ON c.id=link.sales_channel_id
        WHERE link.publishable_key_id=shop.pid(t,handle) AND link.deleted_at IS NULL
          AND c.metadata->>'tenant'=t AND c.deleted_at IS NULL AND NOT c.is_disabled;
    END IF;
    IF cart_key <> '' THEN
        SELECT * INTO held FROM public.cart c WHERE c.id=cart_key AND c.deleted_at IS NULL
          AND c.metadata->>'tenant'=t AND c.metadata->>'subject'=who;
        IF NOT FOUND OR coalesce(held.metadata->>'store_key','') <> handle
           OR (handle <> '' AND NOT coalesce(allowed ? held.sales_channel_id,false)) THEN
            RETURN '404';
        END IF;
    END IF;
    PERFORM set_config('shop.store_key',handle,true), set_config('shop.channels',allowed::text,true);
    RETURN 'ok';
END $$;

CREATE FUNCTION shop.channel_allows(product_key text, chosen text DEFAULT NULL)
RETURNS boolean LANGUAGE sql STABLE SET search_path=pg_catalog AS $$
    SELECT coalesce(current_setting('shop.store_key',true),'')='' OR EXISTS (
        SELECT FROM public.product_sales_channel link
        WHERE link.product_id=product_key AND link.deleted_at IS NULL
          AND (chosen IS NULL OR link.sales_channel_id=chosen)
          AND nullif(current_setting('shop.channels',true),'')::jsonb ? link.sales_channel_id
    )
$$;
