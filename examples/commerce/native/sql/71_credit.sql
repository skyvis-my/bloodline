-- The pinned core has cart and order credit lines, but no account table.
-- Keep the storefront's USD grant balance outside the editable profile object.
CREATE FUNCTION shop.credit_list(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('credit_accounts', coalesce(jsonb_agg(c.metadata->'credit'), '[]'::jsonb))
    FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who
      AND c.has_account AND c.deleted_at IS NULL AND c.metadata ? 'credit';
$$;

CREATE FUNCTION shop.credit_issue(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer;
    previous jsonb;
    account jsonb;
    amount bigint := (body->>'amount')::bigint;
    balance bigint;
BEGIN
    IF body->>'currency' IS DISTINCT FROM 'usd' OR amount IS NULL OR amount NOT BETWEEN 1 AND 100000000
    THEN PERFORM shop.reject(400); END IF;
    SELECT * INTO customer FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = body->>'subject'
      AND c.has_account AND c.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    previous := customer.metadata->'credit';
    balance := coalesce((previous->>'balance')::bigint,0) + amount;
    IF balance > 1000000000 THEN PERFORM shop.reject(409); END IF;
    account := jsonb_build_object('id',coalesce(previous->>'id',shop.uid('scacc_')),
        'created_at',coalesce((previous->>'created_at')::timestamptz,now()),
        'subject',body->>'subject','currency','usd','balance',balance,
        'granted',coalesce((previous->>'granted')::bigint,0)+amount);
    UPDATE public.customer c SET metadata = c.metadata || jsonb_build_object('credit',account),
        updated_at = now() WHERE c.id = customer.id;
    RETURN jsonb_build_object('credit_account',account);
END $$;
