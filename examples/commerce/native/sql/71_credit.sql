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
    -- A grant must not erase the redemption ledger, or a later release would restore credit the
    -- account no longer records spending. Every member is merged onto the stored account instead of
    -- replacing it, so balance = granted - redeemed + released holds across a grant too.
    account := coalesce(previous,'{}'::jsonb) || jsonb_build_object(
        'id',coalesce(previous->>'id',shop.uid('scacc_')),
        'created_at',coalesce((previous->>'created_at')::timestamptz,now()),
        'subject',body->>'subject','currency','usd','balance',balance,
        'granted',coalesce((previous->>'granted')::bigint,0)+amount);
    UPDATE public.customer c SET metadata = c.metadata || jsonb_build_object('credit',account),
        updated_at = now() WHERE c.id = customer.id;
    RETURN jsonb_build_object('credit_account',account);
END $$;

-- Spend the storefront grant balance on one order. The redemption is recorded per order inside the
-- account, never in a table of its own, so the tenant-scoped state stays in public.customer and the
-- order ledger keeps shop.summary's credited and refunded totals single-owned.
CREATE FUNCTION shop.credit_redeem(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer;
    account jsonb;
    ledger jsonb;
    entry jsonb;
    amount bigint := (body->>'amount')::bigint;
    order_id text := body->>'order_id';
    balance bigint;
    redeemed bigint;
BEGIN
    IF order_id IS NULL OR order_id = '' OR amount IS NULL OR amount NOT BETWEEN 1 AND 1000000000
    THEN PERFORM shop.reject(400); END IF;
    SELECT * INTO customer FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = body->>'subject'
      AND c.has_account AND c.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    account := customer.metadata->'credit';
    IF account IS NULL OR account->>'currency' IS DISTINCT FROM 'usd'
    THEN PERFORM shop.reject(400); END IF;
    -- A replayed step re-enters with the order it already charged, so the same amount for the same
    -- order returns the stored account untouched instead of spending twice.
    SELECT x INTO entry FROM jsonb_array_elements(coalesce(account->'ledger','[]'::jsonb)) x
      WHERE x->>'order_id' = order_id;
    IF entry IS NOT NULL THEN
        IF (entry->>'amount')::bigint IS DISTINCT FROM amount OR (entry->>'state') <> 'redeemed'
        THEN PERFORM shop.reject(409); END IF;
        RETURN jsonb_build_object('credit_account',account);
    END IF;
    -- The order has to be the caller's own, in the caller's tenant, before any of its balance moves.
    IF NOT EXISTS (SELECT FROM public."order" o WHERE o.id = order_id AND o.deleted_at IS NULL
      AND o.customer_id = customer.id AND o.metadata->>'tenant' = t)
    THEN PERFORM shop.reject(404); END IF;
    balance := coalesce((account->>'balance')::bigint,0);
    redeemed := coalesce((account->>'redeemed')::bigint,0);
    IF amount > balance THEN PERFORM shop.reject(409); END IF;
    ledger := coalesce(account->'ledger','[]'::jsonb) || jsonb_build_array(jsonb_build_object(
        'order_id',order_id,'amount',amount,'state','redeemed','reference',rid,
        'redeemed_at',now(),'released',0));
    account := account || jsonb_build_object('balance',balance - amount,'redeemed',redeemed + amount,
        'ledger',ledger);
    UPDATE public.customer c SET metadata = c.metadata || jsonb_build_object('credit',account),
        updated_at = now() WHERE c.id = customer.id;
    RETURN jsonb_build_object('credit_account',account);
END $$;

-- Return credit for a canceled order. The released amount is bounded twice over: by what that order
-- actually redeemed, and by the refund credit lines the cancellation posted for it. A release that
-- no refund covers is refused, so the grant balance can never grow past the money coming back.
CREATE FUNCTION shop.credit_release(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    customer public.customer;
    account jsonb;
    entry jsonb;
    rest jsonb;
    amount bigint := (body->>'amount')::bigint;
    order_id text := body->>'order_id';
    refunded numeric;
    balance bigint;
    released bigint;
BEGIN
    IF order_id IS NULL OR order_id = '' THEN PERFORM shop.reject(400); END IF;
    SELECT * INTO customer FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = body->>'subject'
      AND c.has_account AND c.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    account := customer.metadata->'credit';
    IF account IS NULL THEN PERFORM shop.reject(404); END IF;
    SELECT x INTO entry FROM jsonb_array_elements(coalesce(account->'ledger','[]'::jsonb)) x
      WHERE x->>'order_id' = order_id;
    IF entry IS NULL THEN PERFORM shop.reject(404); END IF;
    -- Only a cancellation that posted a refund for this order releases credit, and never more than
    -- that refund covers. shop.summary already counts those rows as credited and refunded totals.
    SELECT coalesce(sum(c.amount),0) INTO refunded FROM public.order_credit_line c
      WHERE c.order_id = order_id AND c.deleted_at IS NULL AND c.reference = 'refund';
    IF refunded <= 0 THEN PERFORM shop.reject(409); END IF;
    amount := coalesce(amount, (entry->>'amount')::bigint - (entry->>'released')::bigint);
    IF amount IS NULL OR amount <= 0 THEN PERFORM shop.reject(400); END IF;
    IF amount > (entry->>'amount')::bigint - (entry->>'released')::bigint THEN PERFORM shop.reject(409); END IF;
    IF amount > refunded THEN PERFORM shop.reject(409); END IF;
    balance := coalesce((account->>'balance')::bigint,0);
    released := coalesce((account->>'released')::bigint,0);
    IF balance + amount > (account->>'granted')::bigint THEN PERFORM shop.reject(409); END IF;
    rest := coalesce(account->'ledger','[]'::jsonb);
    UPDATE public.customer c SET metadata = c.metadata || jsonb_build_object('credit',
        account || jsonb_build_object('balance',balance + amount,'released',released + amount,
            'ledger',(SELECT jsonb_agg(CASE WHEN x->>'order_id' = order_id
                        THEN jsonb_build_object('order_id',order_id,
                            'amount',(x->>'amount')::bigint,'state',
                            CASE WHEN (x->>'released')::bigint + amount
                                 >= (x->>'amount')::bigint THEN 'released' ELSE 'partial' END,
                            'reference',x->>'reference','redeemed_at',(x->>'redeemed_at'),
                            'released_total',(x->>'released')::bigint + amount)
                        ELSE x END)
                    FROM jsonb_array_elements(rest) x))),
        updated_at = now() WHERE c.id = customer.id;
    RETURN jsonb_build_object('credit_account',
        (SELECT metadata->'credit' FROM public.customer WHERE id = customer.id));
END $$;

-- Read the account back with the ledger identity that the balance has to satisfy. A stored account
-- that no longer balances against granted - redeemed + released is a contradiction, not a stale read,
-- so the reconcile step refuses rather than rewriting the history.
CREATE FUNCTION shop.credit_reconcile(t text, who text, rid text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    account jsonb;
    expected bigint;
BEGIN
    SELECT c.metadata->'credit' INTO account FROM public.customer c
      WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = coalesce(body->>'subject',who)
        AND c.has_account AND c.deleted_at IS NULL;
    IF account IS NULL THEN PERFORM shop.reject(404); END IF;
    SELECT coalesce(sum((x->>'amount')::bigint),0)
         - coalesce(sum((x->>'released')::bigint),0) INTO expected
      FROM jsonb_array_elements(coalesce(account->'ledger','[]'::jsonb)) x;
    IF (account->>'balance')::bigint
       IS DISTINCT FROM (account->>'granted')::bigint - coalesce((account->>'redeemed')::bigint,0)
         + coalesce((account->>'released')::bigint,0)
       OR (account->>'balance')::bigint IS DISTINCT FROM (account->>'granted')::bigint - expected
    THEN PERFORM shop.reject(409); END IF;
    RETURN jsonb_build_object('credit_account',account || jsonb_build_object('settled',true));
END $$;
