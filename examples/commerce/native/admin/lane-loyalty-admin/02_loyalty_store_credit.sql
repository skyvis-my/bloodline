-- p09_loyalty admin handlers: /admin/store-credit-accounts and its ledger routes.
--
-- The account carries no balance column, so every reply recomputes credits, debits and balance from the
-- live transactions of that account, and a debit is only a positive row of type `debit`. The sign lives
-- in `type`, which keeps the non-negativity invariant a single column check rather than a trigger.

-- POST /admin/store-credit-accounts
CREATE FUNCTION shop.api_loyalty_account_create(t text, who text, rid text, sub_id text,
    third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    held text;
BEGIN
    IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['currency_code', 'customer_id', 'metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Upstream's own wording, quoted back rather than flattened into a bare 400.
    IF jsonb_typeof(body->'currency_code') IS DISTINCT FROM 'string'
       OR octet_length(body->>'currency_code') <> 3 THEN
        PERFORM shop.refuse('invalid_data',
            'Invalid request: Field ''currency_code'' is required');
    END IF;
    IF EXISTS (SELECT FROM unnest(ARRAY['customer_id']) AS free(field)
            WHERE jsonb_typeof(body->free.field) NOT IN ('null', 'string')
               OR (jsonb_typeof(body->free.field) = 'string' AND octet_length(body->>free.field) > 128))
       OR (body ? 'metadata' AND jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object') THEN
        PERFORM shop.reject(400);
    END IF;

    BEGIN
        INSERT INTO public.store_credit_account (id, tenant, currency_code, customer_id, code, metadata)
        VALUES (shop.uid('sc_acc_'), t, body->>'currency_code',
            CASE WHEN jsonb_typeof(body->'customer_id') = 'string' THEN body->>'customer_id' END,
            shop.loyalty_code('SC', 4),
            -- Absent metadata stays NULL: the pinned create and credit cases read `metadata: null`
            -- back, so an empty object here would be a different answer.
            CASE WHEN jsonb_typeof(body->'metadata') = 'object' THEN body->'metadata' END)
        RETURNING id INTO held;
    EXCEPTION WHEN unique_violation THEN
        -- One account per (customer, currency) upstream, reported as a refused request.
        PERFORM shop.reject(400);
    END;

    RETURN jsonb_build_object('store_credit_account', shop.loyalty_account_document(t, held,
        coalesce(query->>'fields', body->>'fields')));
END $$;

-- GET /admin/store-credit-accounts
CREATE FUNCTION shop.api_loyalty_accounts(t text, who text, rid text, sub_id text, third_id text,
    body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    page_limit integer;
    page_offset integer;
    items jsonb;
    total bigint;
BEGIN
    IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    page_limit := shop.loyalty_page_limit(body);
    page_offset := shop.loyalty_page_offset(body);

    WITH matches AS (
        SELECT held.id, held.created_at FROM public.store_credit_account held
        WHERE held.tenant = t AND held.deleted_at IS NULL
          AND (body->>'id' IS NULL OR held.id = body->>'id')
          AND (body->>'currency_code' IS NULL OR held.currency_code = body->>'currency_code')
          AND (body->>'customer_id' IS NULL OR held.customer_id = body->>'customer_id')
          AND (body->>'code' IS NULL OR held.code = body->>'code')
          AND (body->>'q' IS NULL OR strpos(lower(coalesce(held.code, '')), lower(body->>'q')) > 0)
          -- A customer filter is honoured only for a customer this tenant can see, so a foreign id
          -- cannot be used to probe whether an account exists.
          AND (body->>'customer_id' IS NULL OR EXISTS (SELECT FROM public.customer c
                WHERE c.id = body->>'customer_id' AND c.deleted_at IS NULL
                  AND c.metadata->>'tenant' = t))
    ), placed AS (
        SELECT id, row_number() OVER (ORDER BY created_at, id) AS spot FROM matches
    ), paged AS (
        SELECT id, spot FROM placed ORDER BY spot LIMIT page_limit OFFSET page_offset
    )
    SELECT coalesce(jsonb_agg(shop.loyalty_account_document(t, paged.id,
            coalesce(body->>'fields', query->>'fields')) ORDER BY spot), '[]'::jsonb),
        (SELECT count(*) FROM matches)
    INTO items, total FROM paged;

    RETURN jsonb_build_object('store_credit_accounts', items, 'count', total,
        'offset', page_offset, 'limit', page_limit);
END $$;

-- GET /admin/store-credit-accounts/{id}
CREATE FUNCTION shop.api_loyalty_account(t text, who text, rid text, sub_id text, third_id text,
    body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
BEGIN
    IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    IF NOT EXISTS (SELECT FROM public.store_credit_account held
        WHERE held.id = rid AND held.tenant = t AND held.deleted_at IS NULL) THEN
        PERFORM shop.refuse('not_found', 'StoreCreditAccount id not found: ' || coalesce(rid, ''));
    END IF;
    RETURN jsonb_build_object('store_credit_account', shop.loyalty_account_document(t, rid,
        coalesce(body->>'fields', query->>'fields')));
END $$;

-- POST /admin/store-credit-accounts/{id}/credit and /debit. One body rule for both: the amount is a
-- positive number, and the account is locked before its ledger is summed so two concurrent grants
-- cannot both read the same balance.
CREATE FUNCTION shop.api_loyalty_account_move(t text, who text, rid text, movement text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    held public.store_credit_account;
    delta numeric;
    ledger record;
BEGIN
    IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    IF movement NOT IN ('credit', 'debit') THEN PERFORM shop.reject(400); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    -- Upstream's credit/debit validators are not strict, so an unexpected key is dropped, not refused.
    IF NOT body ? 'amount' OR jsonb_typeof(body->'amount') IS DISTINCT FROM 'number' THEN
        PERFORM shop.refuse('invalid_data', 'Amount is required');
    END IF;
    IF body ? 'note' AND jsonb_typeof(body->'note') NOT IN ('null', 'string') THEN
        PERFORM shop.reject(400);
    END IF;
    delta := (body->>'amount')::numeric;
    IF delta <= 0 OR delta > 999_999_999_999 THEN
        PERFORM shop.refuse('invalid_data', 'Amount must be greater than 0');
    END IF;

    SELECT * INTO held FROM public.store_credit_account account
    WHERE account.id = rid AND account.tenant = t AND account.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        PERFORM shop.refuse('not_found', 'StoreCreditAccount id not found: ' || coalesce(rid, ''));
    END IF;

    SELECT * INTO STRICT ledger FROM shop.loyalty_stats(t, held.id);
    IF movement = 'debit' AND ledger.balance < delta THEN
        PERFORM shop.refuse('invalid_data', 'Insufficient balance');
    END IF;

    INSERT INTO public.store_credit_account_transaction (id, tenant, account_id, amount, raw_amount,
        type, reference, reference_id, note)
    VALUES (shop.uid('sc_trx_'), t, held.id, delta, shop.raw(delta), movement, 'user', who,
        CASE WHEN jsonb_typeof(body->'note') = 'string' THEN body->>'note' END);

    RETURN jsonb_build_object('store_credit_account', shop.loyalty_account_document(t, held.id,
        coalesce(query->>'fields', body->>'fields')));
END $$;

-- Wrappers stay volatile: they insert a ledger row, and a stable declaration would let the planner
-- treat a grant as a read.
CREATE FUNCTION shop.api_loyalty_account_credit(t text, who text, rid text, sub_id text,
    third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.api_loyalty_account_move(t, who, rid, 'credit', body)
$$;

CREATE FUNCTION shop.api_loyalty_account_debit(t text, who text, rid text, sub_id text,
    third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.api_loyalty_account_move(t, who, rid, 'debit', body)
$$;

-- GET /admin/store-credit-accounts/{id}/transactions
CREATE FUNCTION shop.api_loyalty_account_transactions(t text, who text, rid text, sub_id text,
    third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    page_limit integer;
    page_offset integer;
    items jsonb;
    total bigint;
BEGIN
    IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    page_limit := shop.loyalty_page_limit(body);
    page_offset := shop.loyalty_page_offset(body);
    IF NOT EXISTS (SELECT FROM public.store_credit_account held
        WHERE held.id = rid AND held.tenant = t AND held.deleted_at IS NULL) THEN
        PERFORM shop.refuse('not_found', 'StoreCreditAccount id not found: ' || coalesce(rid, ''));
    END IF;

    WITH matches AS (
        SELECT tr.id, tr.seq FROM public.store_credit_account_transaction tr
        WHERE tr.account_id = rid AND tr.tenant = t AND tr.deleted_at IS NULL
          AND (body->>'type' IS NULL OR tr.type = body->>'type')
          AND (body->>'reference' IS NULL OR tr.reference = body->>'reference')
          AND (body->>'reference_id' IS NULL OR tr.reference_id = body->>'reference_id')
    ), placed AS (
        SELECT id, row_number() OVER (ORDER BY seq) AS spot FROM matches
    ), paged AS (
        SELECT id, spot FROM placed ORDER BY spot LIMIT page_limit OFFSET page_offset
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object(
            'id', tr.id, 'amount', trim_scale(tr.amount), 'raw_amount', tr.raw_amount, 'type', tr.type,
            'reference', tr.reference, 'reference_id', tr.reference_id, 'note', tr.note,
            'metadata', tr.metadata, 'created_at', shop.loyalty_stamp(tr.created_at),
            'updated_at', shop.loyalty_stamp(tr.updated_at)) ORDER BY spot), '[]'::jsonb),
        (SELECT count(*) FROM matches)
    INTO items, total FROM paged
    JOIN public.store_credit_account_transaction tr ON tr.id = paged.id;

    RETURN jsonb_build_object('transactions', items, 'count', total,
        'offset', page_offset, 'limit', page_limit);
END $$;

REVOKE EXECUTE ON FUNCTION
    shop.api_loyalty_account_create(text, text, text, text, text, jsonb),
    shop.api_loyalty_accounts(text, text, text, text, text, jsonb),
    shop.api_loyalty_account(text, text, text, text, text, jsonb),
    shop.api_loyalty_account_move(text, text, text, text, jsonb),
    shop.api_loyalty_account_credit(text, text, text, text, text, jsonb),
    shop.api_loyalty_account_debit(text, text, text, text, text, jsonb),
    shop.api_loyalty_account_transactions(text, text, text, text, text, jsonb)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    shop.api_loyalty_account_create(text, text, text, text, text, jsonb),
    shop.api_loyalty_accounts(text, text, text, text, text, jsonb),
    shop.api_loyalty_account(text, text, text, text, text, jsonb),
    shop.api_loyalty_account_move(text, text, text, text, jsonb),
    shop.api_loyalty_account_credit(text, text, text, text, text, jsonb),
    shop.api_loyalty_account_debit(text, text, text, text, text, jsonb),
    shop.api_loyalty_account_transactions(text, text, text, text, text, jsonb)
TO shop;
