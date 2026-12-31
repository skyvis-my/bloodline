-- p09_loyalty admin handlers: /admin/gift-cards.
--
-- Each handler keeps the six-argument admin signature that shop.admin_request dispatches to, reads the
-- tenant from the trusted first argument only, and takes the row lock before it changes state. Refusals
-- that upstream quotes back carry the exact pinned wording through shop.refuse, which the HTTP adapter
-- turns into `{message, type}`; a bare status is enough everywhere else.
--
-- Documents are addressed by id rather than by a whole row: a plpgsql record cannot be passed to a SQL
-- function as a table type, and re-reading inside the same snapshot keeps one projection path for the
-- list, the single read and the write replies.

CREATE FUNCTION shop.loyalty_account_document(t text, wanted_id text, selection text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH fields AS (
        SELECT shop.loyalty_select(selection, ARRAY['id', 'currency_code', 'customer_id', 'code',
            'customer', 'credits', 'debits', 'balance', 'updated_at', 'created_at', 'metadata']) AS names
    ), booked AS (
        SELECT coalesce(sum(tr.amount) FILTER (WHERE tr.type = 'credit'), 0) AS credits,
            coalesce(sum(tr.amount) FILTER (WHERE tr.type = 'debit'), 0) AS debits,
            coalesce(sum(CASE WHEN tr.type = 'credit' THEN tr.amount ELSE -tr.amount END), 0) AS balance,
            coalesce(jsonb_agg(jsonb_build_object(
                'id', tr.id, 'amount', trim_scale(tr.amount), 'raw_amount', tr.raw_amount, 'type', tr.type,
                'reference', tr.reference, 'reference_id', tr.reference_id, 'note', tr.note,
                'metadata', tr.metadata, 'created_at', shop.loyalty_stamp(tr.created_at),
                'updated_at', shop.loyalty_stamp(tr.updated_at)) ORDER BY tr.seq),
                '[]'::jsonb) AS rows
        FROM public.store_credit_account_transaction tr
        WHERE tr.account_id = wanted_id AND tr.tenant = t AND tr.deleted_at IS NULL
          AND EXISTS (SELECT FROM public.store_credit_account live
              WHERE live.id = wanted_id AND live.tenant = t AND live.deleted_at IS NULL)
    )
    SELECT shop.loyalty_keep(jsonb_build_object(
        'id', held.id, 'currency_code', held.currency_code, 'customer_id', held.customer_id,
        'code', held.code, 'metadata', held.metadata,
        'created_at', shop.loyalty_stamp(held.created_at), 'updated_at', shop.loyalty_stamp(held.updated_at),
        'credits', trim_scale(booked.credits), 'debits', trim_scale(booked.debits),
        'balance', trim_scale(booked.balance),
        'customer', coalesce((SELECT jsonb_build_object('id', c.id, 'email', c.email,
            'first_name', c.first_name, 'last_name', c.last_name, 'company_name', c.company_name)
            FROM public.customer c WHERE c.id = held.customer_id AND c.deleted_at IS NULL
              AND c.metadata->>'tenant' = t), 'null'::jsonb),
        'transactions', booked.rows), fields.names)
    FROM public.store_credit_account held CROSS JOIN booked CROSS JOIN fields
    WHERE held.id = wanted_id AND held.tenant = t AND held.deleted_at IS NULL
$$;

CREATE FUNCTION shop.loyalty_gift_card_document(t text, card_id text, selection text)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    WITH fields AS (
        SELECT shop.loyalty_select(selection, ARRAY['id', 'status', 'code', 'value', 'currency_code',
            'line_item_id', 'reference_id', 'reference', 'expires_at', 'note', 'updated_at', 'created_at',
            'metadata']) AS names
    )
    SELECT shop.loyalty_keep(jsonb_build_object(
        'id', card.id, 'status', card.status, 'code', card.code, 'value', trim_scale(card.value),
        'raw_value', card.raw_value, 'currency_code', card.currency_code,
        'line_item_id', card.line_item_id, 'reference', card.reference, 'reference_id', card.reference_id,
        'note', card.note, 'metadata', card.metadata, 'expires_at', shop.loyalty_stamp(card.expires_at),
        'created_at', shop.loyalty_stamp(card.created_at), 'updated_at', shop.loyalty_stamp(card.updated_at))
        || CASE WHEN 'store_credit_account' = ANY(fields.names) THEN coalesce(
                jsonb_build_object('store_credit_account',
                    shop.loyalty_account_document(t, link.store_credit_account_id, selection)),
                '{}'::jsonb)
            ELSE '{}'::jsonb END,
        fields.names)
    FROM public.loyalty_gift_card card CROSS JOIN fields
    LEFT JOIN public.loyalty_gift_card_account link ON link.gift_card_id = card.id
    WHERE card.id = card_id AND card.tenant = t AND card.deleted_at IS NULL
$$;

-- Upstream hands these routes `createFindParams`, so a malformed or out-of-range page is a refusal
-- rather than an ignored query string. An absent parameter means the default, never zero.
CREATE FUNCTION shop.loyalty_page_limit(body jsonb) RETURNS integer
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE wanted integer := 20;
BEGIN
    IF body ? 'limit' THEN
        IF coalesce(nullif(body->>'limit', ''), '') !~ '^[0-9]{1,7}$' THEN PERFORM shop.reject(400); END IF;
        wanted := (body->>'limit')::integer;
    END IF;
    IF wanted NOT BETWEEN 1 AND 100 THEN PERFORM shop.reject(400); END IF;
    RETURN wanted;
END $$;

CREATE FUNCTION shop.loyalty_page_offset(body jsonb) RETURNS integer
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE wanted integer := 0;
BEGIN
    IF body ? 'offset' THEN
        IF coalesce(nullif(body->>'offset', ''), '') !~ '^[0-9]{1,7}$' THEN PERFORM shop.reject(400); END IF;
        wanted := (body->>'offset')::integer;
    END IF;
    IF wanted NOT BETWEEN 0 AND 1000000 THEN PERFORM shop.reject(400); END IF;
    RETURN wanted;
END $$;

-- POST /admin/gift-cards. A card is issued already redeemed: the anonymous account, the link and the
-- credit landing in one command is what both the projection and the ledger checks read back.
CREATE FUNCTION shop.api_loyalty_gift_card_create(t text, who text, rid text, sub_id text,
    third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    amount numeric;
    issued text;
    held text;
    attempts integer := 0;
BEGIN
    IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['currency_code', 'value', 'code', 'status', 'expires_at', 'reference',
            'reference_id', 'line_item_id', 'note', 'metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF jsonb_typeof(body->'currency_code') IS DISTINCT FROM 'string'
       OR octet_length(body->>'currency_code') <> 3
       OR jsonb_typeof(body->'value') IS DISTINCT FROM 'number' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Every optional field must be either absent, JSON null, or a bounded string of its own kind.
    IF EXISTS (SELECT FROM unnest(ARRAY['line_item_id', 'reference', 'reference_id', 'note', 'code'])
            AS free(field)
        WHERE jsonb_typeof(body->free.field) NOT IN ('null', 'string')
           OR (jsonb_typeof(body->free.field) = 'string' AND octet_length(body->>free.field) > 128))
       OR (body ? 'status' AND (jsonb_typeof(body->'status') IS DISTINCT FROM 'string'
           OR body->>'status' NOT IN ('pending', 'redeemed')))
       OR (body ? 'metadata' AND jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object') THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'expires_at' AND jsonb_typeof(body->'expires_at') IS DISTINCT FROM 'null' THEN
        IF jsonb_typeof(body->'expires_at') IS DISTINCT FROM 'string' THEN PERFORM shop.reject(400); END IF;
        BEGIN
            PERFORM (body->>'expires_at')::timestamp with time zone;
        EXCEPTION WHEN others THEN PERFORM shop.reject(400);
        END;
    END IF;
    amount := (body->>'value')::numeric;
    IF amount IS NULL OR amount <= 0 OR amount > 999_999_999_999 THEN PERFORM shop.reject(400); END IF;

    -- A caller-supplied code that collides is refused with 400, matching upstream, which surfaces the
    -- index violation instead of a 409. A generated code is redrawn a few times before giving up.
    LOOP
        BEGIN
            INSERT INTO public.loyalty_gift_card (id, tenant, status, code, currency_code, value,
                raw_value, line_item_id, reference, reference_id, note, metadata, expires_at)
            VALUES (shop.uid('gcard_'), t, 'pending',
                coalesce(nullif(body->>'code', ''), shop.loyalty_code('GIFT', 4)),
                body->>'currency_code', amount, shop.raw(amount),
                CASE WHEN jsonb_typeof(body->'line_item_id') = 'string' THEN body->>'line_item_id' END,
                CASE WHEN jsonb_typeof(body->'reference') = 'string' THEN body->>'reference' END,
                CASE WHEN jsonb_typeof(body->'reference_id') = 'string' THEN body->>'reference_id' END,
                CASE WHEN jsonb_typeof(body->'note') = 'string' THEN body->>'note' END,
                CASE WHEN jsonb_typeof(body->'metadata') = 'object' THEN body->'metadata' END,
                CASE WHEN jsonb_typeof(body->'expires_at') = 'string'
                    THEN (body->>'expires_at')::timestamp with time zone END)
            RETURNING id INTO issued;
            EXIT;
        EXCEPTION WHEN unique_violation THEN
            IF body ? 'code' OR attempts >= 4 THEN PERFORM shop.reject(400); END IF;
            attempts := attempts + 1;
        END;
    END LOOP;

    INSERT INTO public.store_credit_account (id, tenant, currency_code, code)
    VALUES (shop.uid('sc_acc_'), t, body->>'currency_code', shop.loyalty_code('SC', 4))
    RETURNING id INTO held;
    INSERT INTO public.loyalty_gift_card_account (gift_card_id, store_credit_account_id, tenant)
    VALUES (issued, held, t);
    INSERT INTO public.store_credit_account_transaction (id, tenant, account_id, amount, raw_amount,
        type, reference, reference_id, note)
    VALUES (shop.uid('sc_trx_'), t, held, amount, shop.raw(amount), 'credit', 'gift_card',
        issued, 'Gift card redemption');
    UPDATE public.loyalty_gift_card SET status = 'redeemed', updated_at = CURRENT_TIMESTAMP
    WHERE id = issued;

    RETURN jsonb_build_object('gift_card', shop.loyalty_gift_card_document(t, issued,
        coalesce(query->>'fields', body->>'fields')));
END $$;

-- GET /admin/gift-cards
CREATE FUNCTION shop.api_loyalty_gift_cards(t text, who text, rid text, sub_id text, third_id text,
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
        SELECT card.id, card.created_at FROM public.loyalty_gift_card card
        WHERE card.tenant = t AND card.deleted_at IS NULL
          AND (body->>'id' IS NULL OR card.id = body->>'id')
          AND (body->>'status' IS NULL OR card.status = body->>'status')
          AND (body->>'code' IS NULL OR card.code = body->>'code')
          AND (body->>'currency_code' IS NULL OR card.currency_code = body->>'currency_code')
          AND (body->>'reference' IS NULL OR card.reference = body->>'reference')
          AND (body->>'reference_id' IS NULL OR card.reference_id = body->>'reference_id')
          AND (body->>'q' IS NULL OR strpos(lower(card.code), lower(body->>'q')) > 0)
          AND (body->>'customer_id' IS NULL OR EXISTS (
                SELECT FROM public.loyalty_gift_card_account link
                JOIN public.store_credit_account held ON held.id = link.store_credit_account_id
                WHERE link.gift_card_id = card.id AND held.tenant = t AND held.deleted_at IS NULL
                  AND held.customer_id = body->>'customer_id'))
    -- The ordinal is carried so the aggregate rebuilds insertion order; upstream lists without a sort,
    -- so a stable order here is the only way a repeated read can be compared with itself.
    ), placed AS (
        SELECT id, row_number() OVER (ORDER BY created_at, id) AS spot FROM matches
    ), paged AS (
        SELECT id, spot FROM placed ORDER BY spot LIMIT page_limit OFFSET page_offset
    )
    SELECT coalesce(jsonb_agg(shop.loyalty_gift_card_document(t, paged.id,
            coalesce(body->>'fields', query->>'fields')) ORDER BY spot), '[]'::jsonb),
        (SELECT count(*) FROM matches)
    INTO items, total FROM paged;

    RETURN jsonb_build_object('gift_cards', items, 'count', total,
        'offset', page_offset, 'limit', page_limit);
END $$;

-- GET /admin/gift-cards/{id}
CREATE FUNCTION shop.api_loyalty_gift_card(t text, who text, rid text, sub_id text, third_id text,
    body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
BEGIN
    IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    IF NOT EXISTS (SELECT FROM public.loyalty_gift_card g
        WHERE g.id = rid AND g.tenant = t AND g.deleted_at IS NULL) THEN
        PERFORM shop.refuse('not_found', 'GiftCard id not found: ' || coalesce(rid, ''));
    END IF;
    RETURN jsonb_build_object('gift_card', shop.loyalty_gift_card_document(t, rid,
        coalesce(body->>'fields', query->>'fields')));
END $$;

-- POST /admin/gift-cards/{id}. Upstream's update validator accepts exactly these four fields, and the
-- card keeps its ledger: un-redeeming a card does not take the credit back, which is why the status is a
-- label here while the balance stays derived from the transactions.
CREATE FUNCTION shop.api_loyalty_gift_card_update(t text, who text, rid text, sub_id text,
    third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}'::jsonb);
    issued text;
BEGIN
    IF who IS NULL OR who = '' THEN PERFORM shop.reject(403); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['status', 'note', 'expires_at', 'metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF (body ? 'status' AND (jsonb_typeof(body->'status') IS DISTINCT FROM 'string'
           OR body->>'status' NOT IN ('pending', 'redeemed')))
       OR (body ? 'note' AND jsonb_typeof(body->'note') IS DISTINCT FROM 'string'
           AND jsonb_typeof(body->'note') IS DISTINCT FROM 'null')
       OR (body ? 'metadata' AND jsonb_typeof(body->'metadata') IS DISTINCT FROM 'object')
       OR (body ? 'expires_at' AND jsonb_typeof(body->'expires_at') IS DISTINCT FROM 'null'
           AND jsonb_typeof(body->'expires_at') IS DISTINCT FROM 'string') THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT g.id INTO issued FROM public.loyalty_gift_card g
    WHERE g.id = rid AND g.tenant = t AND g.deleted_at IS NULL FOR UPDATE;
    IF NOT FOUND THEN
        PERFORM shop.refuse('not_found', 'GiftCard id not found: ' || coalesce(rid, ''));
    END IF;

    UPDATE public.loyalty_gift_card g
    SET status = CASE WHEN body ? 'status' THEN body->>'status' ELSE g.status END,
        note = CASE WHEN body ? 'note' THEN NULLIF(body->>'note', '') ELSE g.note END,
        expires_at = CASE WHEN body ? 'expires_at' THEN
                CASE WHEN jsonb_typeof(body->'expires_at') = 'string'
                    THEN (body->>'expires_at')::timestamp with time zone END
            ELSE g.expires_at END,
        metadata = CASE WHEN body ? 'metadata' THEN body->'metadata' ELSE g.metadata END,
        updated_at = CURRENT_TIMESTAMP
    WHERE g.id = issued;

    RETURN jsonb_build_object('gift_card', shop.loyalty_gift_card_document(t, issued,
        coalesce(query->>'fields', body->>'fields')));
END $$;

REVOKE EXECUTE ON FUNCTION
    shop.loyalty_account_document(text, text, text), shop.loyalty_gift_card_document(text, text, text),
    shop.loyalty_page_limit(jsonb), shop.loyalty_page_offset(jsonb),
    shop.api_loyalty_gift_card_create(text, text, text, text, text, jsonb),
    shop.api_loyalty_gift_cards(text, text, text, text, text, jsonb),
    shop.api_loyalty_gift_card(text, text, text, text, text, jsonb),
    shop.api_loyalty_gift_card_update(text, text, text, text, text, jsonb)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    shop.loyalty_account_document(text, text, text), shop.loyalty_gift_card_document(text, text, text),
    shop.loyalty_page_limit(jsonb), shop.loyalty_page_offset(jsonb),
    shop.api_loyalty_gift_card_create(text, text, text, text, text, jsonb),
    shop.api_loyalty_gift_cards(text, text, text, text, text, jsonb),
    shop.api_loyalty_gift_card(text, text, text, text, text, jsonb),
    shop.api_loyalty_gift_card_update(text, text, text, text, text, jsonb)
TO shop;
