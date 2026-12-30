-- p09 Loyalty: gift cards, store credit accounts and transactions
-- Shop-schema tables and functions for loyalty write paths.
-- All identifiers prefixed with p09_ to avoid collision with other lanes.

-- ── Schema: store_credit_account and store_credit_transaction ──────────────

CREATE TABLE IF NOT EXISTS shop.p09_store_credit_account (
    id text PRIMARY KEY,
    customer_id text,
    currency_code text NOT NULL,
    balance bigint NOT NULL DEFAULT 0,
    credits bigint NOT NULL DEFAULT 0,
    debits bigint NOT NULL DEFAULT 0,
    code text,
    metadata jsonb,
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_p09_sca_customer_currency
    ON shop.p09_store_credit_account (customer_id, currency_code)
    WHERE customer_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS idx_p09_sca_anon_code
    ON shop.p09_store_credit_account (code)
    WHERE code IS NOT NULL;

CREATE TABLE IF NOT EXISTS shop.p09_store_credit_transaction (
    id text PRIMARY KEY,
    store_credit_account_id text NOT NULL REFERENCES shop.p09_store_credit_account(id),
    amount bigint NOT NULL,
    type text NOT NULL CHECK (type IN ('credit', 'debit')),
    note text,
    reference text,
    reference_id text,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_p09_trx_sca
    ON shop.p09_store_credit_transaction (store_credit_account_id, created_at DESC);

-- ── Schema: gift_card ──────────────────────────────────────────────────────

CREATE TABLE IF NOT EXISTS shop.p09_gift_card (
    id text PRIMARY KEY,
    code text NOT NULL UNIQUE,
    currency_code text NOT NULL,
    value bigint NOT NULL,
    status text NOT NULL DEFAULT 'redeemed',
    expires_at timestamptz,
    line_item_id text,
    note text,
    reference text,
    reference_id text,
    store_credit_account_id text REFERENCES shop.p09_store_credit_account(id),
    created_at timestamptz NOT NULL DEFAULT now(),
    updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_p09_gc_code ON shop.p09_gift_card (code);
CREATE INDEX IF NOT EXISTS idx_p09_gc_sca ON shop.p09_gift_card (store_credit_account_id);

-- ── Helper: generate gift card code ────────────────────────────────────────

CREATE FUNCTION shop.p09_giftcard_code(prefix text DEFAULT 'GIFT', sections integer DEFAULT 4)
RETURNS text LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE result text := prefix;
BEGIN
    IF prefix COLLATE "C" !~ '^[A-Z][A-Z0-9]{0,15}$' THEN PERFORM shop.reject(400); END IF;
    IF sections < 1 OR sections > 8 THEN PERFORM shop.reject(400); END IF;
    FOR i IN 1..sections LOOP
        result := result || '-' || lpad(to_hex((random() * 65535)::integer), 4, '0');
    END LOOP;
    RETURN result;
END $$;

-- ── Helper: lock store credit account for update ───────────────────────────

CREATE FUNCTION shop.p09_sca_lock(t text, rid text) RETURNS shop.p09_store_credit_account
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE acct shop.p09_store_credit_account;
BEGIN
    SELECT * INTO acct FROM shop.p09_store_credit_account
    WHERE id = shop.pid(t, rid) AND deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN acct;
END $$;

-- ── Helper: document shape for store credit account ────────────────────────

CREATE FUNCTION shop.p09_sca_document(t text, acct shop.p09_store_credit_account)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', right(acct.id, length(acct.id) - length(shop.pid(t, ''))),
        'customer_id', acct.customer_id,
        'currency_code', acct.currency_code,
        'balance', acct.balance,
        'credits', acct.credits,
        'debits', acct.debits,
        'metadata', acct.metadata,
        'code', acct.code
    );
$$;

-- ── Admin: create store credit account ─────────────────────────────────────
-- POST /admin/store-credit-accounts
-- Body: { customer_id?: string, currency_code: string }
-- Creates anonymous account if customer_id is null/absent.

CREATE FUNCTION shop.p09_sca_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    cust_id text;
    curr text;
    acct_id text;
    acct shop.p09_store_credit_account;
BEGIN
    -- Validate input
    IF jsonb_typeof(body->'currency_code') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400, 'invalid_data', 'Field ''currency_code'' is required');
    END IF;
    curr := lower(body->>'currency_code');
    IF curr COLLATE "C" !~ '^[a-z]{3}$' THEN PERFORM shop.reject(400); END IF;

    cust_id := body->>'customer_id';
    IF cust_id IS NOT NULL THEN
        cust_id := shop.pid(t, cust_id);
        -- Verify customer exists
        IF NOT EXISTS (SELECT FROM public.customer WHERE id = cust_id AND deleted_at IS NULL) THEN
            PERFORM shop.reject(404);
        END IF;
    END IF;

    -- Check uniqueness constraint
    IF cust_id IS NOT NULL AND EXISTS (
        SELECT FROM shop.p09_store_credit_account
        WHERE customer_id = cust_id AND currency_code = curr AND deleted_at IS NULL
    ) THEN
        PERFORM shop.reject(400);
    END IF;

    acct_id := shop.uid('sc_acc_');
    INSERT INTO shop.p09_store_credit_account (id, customer_id, currency_code)
    VALUES (acct_id, cust_id, curr)
    RETURNING * INTO acct;

    RETURN jsonb_build_object('store_credit_account', shop.p09_sca_document(t, acct));
END $$;

-- ── Admin: credit store credit account ─────────────────────────────────────
-- POST /admin/store-credit-accounts/:id/credit
-- Body: { amount: number, note?: string }

CREATE FUNCTION shop.p09_sca_credit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    amt bigint;
    note_text text;
    acct shop.p09_store_credit_account;
    trx_id text;
BEGIN
    -- Validate input
    IF jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
       OR (body->>'amount') COLLATE "C" !~ '^[0-9]+$' THEN
        PERFORM shop.reject(400, 'invalid_data', 'Amount must be greater than 0');
    END IF;
    amt := (body->>'amount')::bigint;
    IF amt <= 0 THEN PERFORM shop.reject(400, 'invalid_data', 'Amount must be greater than 0'); END IF;

    note_text := body->>'note';

    -- Lock account
    acct := shop.p09_sca_lock(t, rid);

    -- Create transaction
    trx_id := shop.uid('sc_trx_');
    INSERT INTO shop.p09_store_credit_transaction (id, store_credit_account_id, amount, type, note, reference, reference_id)
    VALUES (trx_id, acct.id, amt, 'credit', note_text, 'user', who);

    -- Update balance
    UPDATE shop.p09_store_credit_account
    SET balance = balance + amt, credits = credits + amt, updated_at = now()
    WHERE id = acct.id
    RETURNING * INTO acct;

    RETURN jsonb_build_object('store_credit_account', shop.p09_sca_document(t, acct));
END $$;

-- ── Admin: debit store credit account ──────────────────────────────────────
-- POST /admin/store-credit-accounts/:id/debit
-- Body: { amount: number, note?: string }

CREATE FUNCTION shop.p09_sca_debit(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    amt bigint;
    note_text text;
    acct shop.p09_store_credit_account;
    trx_id text;
BEGIN
    -- Validate input
    IF jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
       OR (body->>'amount') COLLATE "C" !~ '^[0-9]+$' THEN
        PERFORM shop.reject(400, 'invalid_data', 'Amount must be greater than 0');
    END IF;
    amt := (body->>'amount')::bigint;
    IF amt <= 0 THEN PERFORM shop.reject(400, 'invalid_data', 'Amount must be greater than 0'); END IF;

    note_text := body->>'note';

    -- Lock account
    acct := shop.p09_sca_lock(t, rid);

    -- Check sufficient balance
    IF acct.balance < amt THEN
        PERFORM shop.reject(400, 'invalid_data', 'Insufficient balance');
    END IF;

    -- Create transaction
    trx_id := shop.uid('sc_trx_');
    INSERT INTO shop.p09_store_credit_transaction (id, store_credit_account_id, amount, type, note, reference, reference_id)
    VALUES (trx_id, acct.id, amt, 'debit', note_text, 'user', who);

    -- Update balance
    UPDATE shop.p09_store_credit_account
    SET balance = balance - amt, debits = debits + amt, updated_at = now()
    WHERE id = acct.id
    RETURNING * INTO acct;

    RETURN jsonb_build_object('store_credit_account', shop.p09_sca_document(t, acct));
END $$;

-- ── Admin: create gift card ────────────────────────────────────────────────
-- POST /admin/gift-cards
-- Body: { currency_code: string, value: number, code?: string, line_item_id?: string }
-- Auto-generates code if not provided. Creates anonymous SCA with balance=value.

CREATE FUNCTION shop.p09_giftcard_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    curr text;
    val bigint;
    gc_code text;
    line_item text;
    gc_id text;
    sca_id text;
    trx_id text;
    gc shop.p09_gift_card;
BEGIN
    -- Validate input
    IF jsonb_typeof(body->'currency_code') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    curr := upper(body->>'currency_code');
    IF curr COLLATE "C" !~ '^[A-Z]{3}$' THEN PERFORM shop.reject(400); END IF;

    IF jsonb_typeof(body->'value') IS DISTINCT FROM 'number'
       OR (body->>'value') COLLATE "C" !~ '^[0-9]+$' THEN
        PERFORM shop.reject(400);
    END IF;
    val := (body->>'value')::bigint;
    IF val <= 0 THEN PERFORM shop.reject(400); END IF;

    gc_code := body->>'code';
    IF gc_code IS NOT NULL THEN
        -- Check duplicate
        IF EXISTS (SELECT FROM shop.p09_gift_card WHERE code = gc_code AND deleted_at IS NULL) THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        gc_code := shop.p09_giftcard_code();
    END IF;

    line_item := body->>'line_item_id';

    -- Create gift card
    gc_id := shop.uid('gc_');
    INSERT INTO shop.p09_gift_card (id, code, currency_code, value, status, line_item_id, reference, reference_id)
    VALUES (gc_id, gc_code, curr, val, 'redeemed', line_item, 'gift_card_creation', who)
    RETURNING * INTO gc;

    -- Create anonymous store credit account linked to this gift card
    sca_id := shop.uid('sc_acc_');
    INSERT INTO shop.p09_store_credit_account (id, customer_id, currency_code, balance, credits)
    VALUES (sca_id, NULL, lower(curr), val, val);

    -- Create credit transaction referencing the gift card
    trx_id := shop.uid('sc_trx_');
    INSERT INTO shop.p09_store_credit_transaction (id, store_credit_account_id, amount, type, reference, reference_id)
    VALUES (trx_id, sca_id, val, 'credit', 'gift_card', gc_id);

    -- Link gift card to SCA
    UPDATE shop.p09_gift_card SET store_credit_account_id = sca_id WHERE id = gc_id;

    RETURN jsonb_build_object('gift_card', jsonb_build_object(
        'id', right(gc_id, length(gc_id) - length(shop.pid(t, ''))),
        'code', gc.code,
        'currency_code', gc.currency_code,
        'value', gc.value,
        'status', gc.status,
        'expires_at', gc.expires_at,
        'line_item_id', gc.line_item_id,
        'note', gc.note,
        'store_credit_account', jsonb_build_object(
            'id', right(sca_id, length(sca_id) - length(shop.pid(t, ''))),
            'customer_id', NULL,
            'currency_code', lower(curr),
            'balance', val,
            'credits', val,
            'debits', 0,
            'transactions', jsonb_build_array(jsonb_build_object(
                'id', right(trx_id, length(trx_id) - length(shop.pid(t, ''))),
                'amount', val,
                'type', 'credit',
                'reference', 'gift_card',
                'reference_id', right(gc_id, length(gc_id) - length(shop.pid(t, '')))
            ))
        )
    ));
END $$;

-- ── Admin: update gift card ────────────────────────────────────────────────
-- POST /admin/gift-cards/:id
-- Body: { status?: string, note?: string }

CREATE FUNCTION shop.p09_giftcard_update(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    gc_id text;
    gc shop.p09_gift_card;
    new_status text;
    new_note text;
BEGIN
    -- Validate input
    IF body - ARRAY['status', 'note'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    gc_id := shop.pid(t, rid);
    SELECT * INTO gc FROM shop.p09_gift_card WHERE id = gc_id AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    new_status := body->>'status';
    new_note := body->>'note';

    UPDATE shop.p09_gift_card
    SET status = COALESCE(new_status, status),
        note = COALESCE(new_note, note),
        updated_at = now()
    WHERE id = gc_id
    RETURNING * INTO gc;

    RETURN jsonb_build_object('gift_card', jsonb_build_object(
        'id', right(gc_id, length(gc_id) - length(shop.pid(t, ''))),
        'code', gc.code,
        'currency_code', gc.currency_code,
        'value', gc.value,
        'status', gc.status,
        'expires_at', gc.expires_at,
        'line_item_id', gc.line_item_id,
        'note', gc.note
    ));
END $$;

-- ── Admin: delete gift card ────────────────────────────────────────────────
-- DELETE /admin/gift-cards/:id

CREATE FUNCTION shop.p09_giftcard_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    gc_id text;
    gc shop.p09_gift_card;
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    gc_id := shop.pid(t, rid);
    SELECT * INTO gc FROM shop.p09_gift_card WHERE id = gc_id AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    UPDATE shop.p09_gift_card SET deleted_at = now(), updated_at = now() WHERE id = gc_id;

    RETURN jsonb_build_object('id', rid, 'object', 'gift_card', 'deleted', true);
END $$;

-- ── Admin: delete store credit account ─────────────────────────────────────
-- DELETE /admin/store-credit-accounts/:id

CREATE FUNCTION shop.p09_sca_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog AS $$
DECLARE
    acct_id text;
    acct shop.p09_store_credit_account;
BEGIN
    IF body <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;

    acct_id := shop.pid(t, rid);
    SELECT * INTO acct FROM shop.p09_store_credit_account WHERE id = acct_id AND deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    UPDATE shop.p09_store_credit_account SET deleted_at = now(), updated_at = now() WHERE id = acct_id;

    RETURN jsonb_build_object('id', rid, 'object', 'store_credit_account', 'deleted', true);
END $$;

-- ── Revoke execute from PUBLIC on all new functions ────────────────────────

REVOKE EXECUTE ON FUNCTION
    shop.p09_sca_create(text,text,text,text,text,jsonb),
    shop.p09_sca_credit(text,text,text,text,text,jsonb),
    shop.p09_sca_debit(text,text,text,text,text,jsonb),
    shop.p09_sca_delete(text,text,text,text,text,jsonb),
    shop.p09_giftcard_create(text,text,text,text,text,jsonb),
    shop.p09_giftcard_update(text,text,text,text,text,jsonb),
    shop.p09_giftcard_delete(text,text,text,text,text,jsonb),
    shop.p09_sca_lock(text,text),
    shop.p09_sca_document(text,shop.p09_store_credit_account),
    shop.p09_giftcard_code(text,integer)
FROM PUBLIC;
