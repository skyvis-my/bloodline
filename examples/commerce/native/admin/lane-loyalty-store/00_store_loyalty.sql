-- p09_loyalty store: gift card lookup and store credit accounts, storefront scope.
--
-- This lane serves the four store-scope reads that loyalty/store/gift-cards.spec.ts and
-- loyalty/store/store-credit-accounts.spec.ts pin. It moves value only between two loyalty accounts
-- inside a claim, never into an order: nothing here writes public.credit_line, public.order_credit_line
-- or public.order_transaction, so the settlement arithmetic and the ledger postings other lanes verified
-- stay untouched. Applying a benefit to a cart is the separate step that must land on a credit line, and
-- its ceiling depends on how shop.quote relates to shop.cart_merchandise_totals; that is handed off
-- rather than guessed here, because a wrong ceiling silently changes what a capture is authorised for.
--
-- Persistence stays in `public`. `shop` and `market` own no tables here, and every read and write is
-- narrowed by the tenant the HTTP layer resolved plus the subject that authenticated, never by a
-- customer id or an account id the caller sent. Cross-customer access is a 404, not a filter leak.
--
-- The card and account rows belong to the admin lane (native/admin/lane-loyalty-admin), and this file
-- must not be able to abort the shared install for the other lanes: every body is plpgsql, so its SQL is
-- parsed but not analysed at CREATE time, and no local declares a table row type, which would resolve
-- that relation during creation and make install order a hard dependency. A relation this lane has not
-- been given yet therefore fails at call time, inside one request, instead of taking down the schema.

-- The session customer, resolved from the authenticated subject. A subject with no customer row has no
-- accounts to list and nothing to claim, which reads as the same empty result upstream gives.
CREATE FUNCTION shop.loyalty_store_customer(t text, who text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE held text;
BEGIN
    SELECT c.id INTO held FROM public.customer AS c
    WHERE c.metadata->>'tenant' = t AND c.metadata->>'subject' = who AND c.deleted_at IS NULL;
    RETURN held;
END;
$$;

-- One aggregate over the live ledger. Upstream `retrieveAccountStats` sums transactions on every read
-- and keeps no balance column, so the reported balance is always recomputable from the ledger here too.
-- A debit row stores a positive amount and `type` carries the sign. An account with no transactions
-- still reports zeros rather than dropping out of its own list row.
CREATE FUNCTION shop.loyalty_store_stats(t text, held_id text) RETURNS TABLE
    (credits numeric, debits numeric, balance numeric)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN QUERY SELECT coalesce(sum(tr.amount) FILTER (WHERE tr.type = 'credit'), 0),
        coalesce(sum(tr.amount) FILTER (WHERE tr.type = 'debit'), 0),
        coalesce(sum(CASE WHEN tr.type = 'credit' THEN tr.amount ELSE -tr.amount END), 0)
    FROM public.store_credit_account AS held
    LEFT JOIN public.store_credit_account_transaction AS tr
        ON tr.account_id = held.id AND tr.tenant = held.tenant AND tr.deleted_at IS NULL
    WHERE held.id = held_id AND held.tenant = t AND held.deleted_at IS NULL;
END;
$$;

-- Store field selection follows the pinned transform config, narrowed by an allowlist the caller cannot
-- widen. `?fields=` with no leading plus replaces the defaults; a leading plus adds to them. Either way
-- the result is intersected with `allowed`, so requesting +reference on a gift card yields a document
-- with no `reference` property at all instead of an error -- which is exactly what upstream returns.
CREATE FUNCTION shop.loyalty_store_fields(selection text, allowed text[]) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE picked text[];
DECLARE adding boolean := false;
DECLARE item text;
BEGIN
    IF selection IS NULL OR btrim(selection) = '' THEN RETURN allowed; END IF;
    FOREACH item IN ARRAY string_to_array(selection, ',') LOOP
        item := btrim(item);
        IF item = '' THEN CONTINUE; END IF;
        IF item = '*' THEN RETURN allowed; END IF;
        IF left(item, 1) = '+' THEN adding := true; END IF;
        picked := array_append(picked, ltrim(item, '+'));
    END LOOP;
    -- A leading plus adds to the defaults rather than replacing them, and the extras this lane may not
    -- name are already inside `allowed`, so the answer is the default set itself.
    IF picked IS NULL OR adding THEN RETURN allowed; END IF;
    RETURN ARRAY(SELECT DISTINCT x FROM unnest(picked) AS x WHERE x = ANY(allowed));
END;
$$;

-- Timestamps render the way the pinned HTTP layer renders them: UTC with milliseconds.
CREATE FUNCTION shop.loyalty_store_stamp(stamped timestamp with time zone) RETURNS text
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    RETURN CASE WHEN stamped IS NULL THEN NULL
        ELSE to_char(stamped AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') END;
END;
$$;

-- GET /store/gift-cards/:code. The path segment is a code, not an id, and lookup is by code alone: no
-- status and no sales-channel filter, so a card that was issued but never redeemed still reads back.
-- A missing code is 404. Upstream's body is {message: "Gift card not found"}; the current dispatcher
-- flattens a refusal to a bare status, so the wording travels with the route arms in handoff.md.
CREATE FUNCTION shop.api_loyalty_store_gift_card(t text, who text, rid text,
    sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE card_id text;
DECLARE card_status text;
DECLARE card_code text;
DECLARE card_currency text;
DECLARE card_value numeric;
DECLARE card_line text;
DECLARE card_note text;
DECLARE card_metadata jsonb;
DECLARE card_created timestamp with time zone;
DECLARE card_updated timestamp with time zone;
DECLARE card_expires timestamp with time zone;
DECLARE linked text;
DECLARE debits numeric;
DECLARE balance numeric;
DECLARE allowed text[];
DECLARE document jsonb;
BEGIN
    IF rid IS NULL OR btrim(rid) = '' OR octet_length(rid) > 128 THEN PERFORM shop.reject(404); END IF;
    SELECT held.id, held.status, held.code, held.currency_code, held.value, held.line_item_id,
        held.note, held.metadata, held.created_at, held.updated_at, held.expires_at
    INTO card_id, card_status, card_code, card_currency, card_value, card_line, card_note,
        card_metadata, card_created, card_updated, card_expires
    FROM public.loyalty_gift_card AS held
    WHERE held.tenant = t AND held.code = rid AND held.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- A card redeems into exactly one account; until it does it has no figures to report.
    SELECT link.store_credit_account_id INTO linked FROM public.loyalty_gift_card_account AS link
    WHERE link.gift_card_id = card_id AND link.tenant = t;
    IF linked IS NOT NULL THEN
        SELECT s.debits, s.balance INTO debits, balance FROM shop.loyalty_store_stats(t, linked) AS s;
    END IF;

    allowed := ARRAY['id', 'status', 'code', 'currency_code', 'value', 'expires_at', 'created_at',
        'updated_at', 'line_item_id', 'note', 'metadata', 'balance', 'used_amount', 'remaining_balance'];
    document := jsonb_strip_nulls(jsonb_build_object(
        'id', card_id, 'status', card_status, 'code', card_code,
        'currency_code', card_currency, 'value', trim_scale(card_value),
        'expires_at', shop.loyalty_store_stamp(card_expires),
        'created_at', shop.loyalty_store_stamp(card_created),
        'updated_at', shop.loyalty_store_stamp(card_updated),
        'line_item_id', card_line, 'note', card_note, 'metadata', card_metadata,
        'balance', trim_scale(balance), 'used_amount', trim_scale(debits),
        'remaining_balance', trim_scale(balance)));

    document := (SELECT coalesce(jsonb_object_agg(entry.key, entry.value), '{}'::jsonb)
        FROM jsonb_each(document) AS entry
        WHERE entry.key = ANY(shop.loyalty_store_fields(
            (nullif(current_setting('shop.query', true), '')::jsonb)->>'fields', allowed)));
    RETURN jsonb_build_object('gift_card', document);
END;
$$;

-- GET /store/store-credit-accounts?currency_code=usd. Scoped to the session customer by construction:
-- the customer id comes from the resolved subject, so an account belonging to someone else is not in
-- the set at all rather than filtered out of it afterwards.
CREATE FUNCTION shop.api_loyalty_store_credit_accounts(t text, who text, rid text,
    sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE held text;
DECLARE wanted text;
DECLARE packed jsonb;
BEGIN
    held := shop.loyalty_store_customer(t, who);
    IF held IS NULL THEN RETURN jsonb_build_object('store_credit_accounts', '[]'::jsonb); END IF;
    wanted := lower(coalesce(
        (nullif(current_setting('shop.query', true), '')::jsonb)->>'currency_code',
        body->>'currency_code'));

    SELECT coalesce(jsonb_agg(account ORDER BY account->>'created_at' DESC, account->>'id'),
        '[]'::jsonb) INTO packed
    FROM (
        SELECT jsonb_build_object(
            'id', acct.id, 'customer_id', acct.customer_id, 'currency_code', acct.currency_code,
            'balance', trim_scale(stats.balance), 'credits', trim_scale(stats.credits),
            'debits', trim_scale(stats.debits), 'created_at', shop.loyalty_store_stamp(acct.created_at),
            'updated_at', shop.loyalty_store_stamp(acct.updated_at)) AS account
        FROM public.store_credit_account AS acct
        CROSS JOIN LATERAL shop.loyalty_store_stats(acct.tenant, acct.id) AS stats
        WHERE acct.tenant = t AND acct.customer_id = held AND acct.deleted_at IS NULL
          AND (wanted IS NULL OR acct.currency_code = wanted)
    ) AS scoped;
    RETURN jsonb_build_object('store_credit_accounts', packed);
END;
$$;

-- GET /store/store-credit-accounts/:id. Upstream scopes the fetch by the authenticated customer, so an
-- id that is live but owned by someone else is indistinguishable from one that never existed.
CREATE FUNCTION shop.api_loyalty_store_credit_account(t text, who text, rid text,
    sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE held text;
DECLARE account jsonb;
BEGIN
    held := shop.loyalty_store_customer(t, who);
    IF held IS NULL OR rid IS NULL OR rid = '' THEN PERFORM shop.reject(404); END IF;
    SELECT jsonb_build_object(
        'id', acct.id, 'customer_id', acct.customer_id, 'currency_code', acct.currency_code,
        'balance', trim_scale(stats.balance), 'credits', trim_scale(stats.credits),
        'debits', trim_scale(stats.debits), 'created_at', shop.loyalty_store_stamp(acct.created_at),
        'updated_at', shop.loyalty_store_stamp(acct.updated_at)) INTO account
    FROM public.store_credit_account AS acct
    CROSS JOIN LATERAL shop.loyalty_store_stats(acct.tenant, acct.id) AS stats
    WHERE acct.tenant = t AND acct.id = rid AND acct.customer_id = held AND acct.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('store_credit_account', account);
END;
$$;

-- POST /store/store-credit-accounts/claim {code}.
--
-- A claim moves the whole balance of an anonymous account into the session customer's account in the
-- same currency, recorded as the two ledger rows upstream writes: a credit into the target and a debit
-- out of the source, each referencing 'store-credit' and the opposite account. No balance column is
-- edited, so the pair is the only place the value lives and a half-applied claim stays visible to a read.
--
-- The code is neither a customer id nor an amount: the amount is the source balance this server computed,
-- so a client cannot claim more than an anonymous account holds. Re-claiming the same code onto the same
-- target is an idempotent no-op under the advisory lock, not a second pair of rows.
CREATE FUNCTION shop.api_loyalty_store_credit_claim(t text, who text, rid text,
    sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE source_id text;
DECLARE source_currency text;
DECLARE target_id text;
DECLARE target_customer text;
DECLARE held text;
DECLARE moving numeric;
DECLARE balance numeric;
BEGIN
    IF jsonb_typeof(body->'code') IS DISTINCT FROM 'string'
        OR octet_length(body->>'code') NOT BETWEEN 1 AND 128 THEN PERFORM shop.reject(400); END IF;
    held := shop.loyalty_store_customer(t, who);
    IF held IS NULL THEN PERFORM shop.reject(401); END IF;

    SELECT acct.id, acct.currency_code INTO source_id, source_currency
    FROM public.store_credit_account AS acct
    WHERE acct.tenant = t AND acct.code = body->>'code' AND acct.customer_id IS NULL
      AND acct.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- Serialises the read-compute-write of one claim per (tenant, source, customer) without holding a row
    -- lock across the aggregate, so two concurrent claims of the same code cannot both see a balance.
    PERFORM pg_advisory_xact_lock(
        hashtextextended(jsonb_build_array('loyalty_claim', t, source_id, held)::text, 0));

    SELECT acct.id, acct.customer_id INTO target_id, target_customer
    FROM public.store_credit_account AS acct
    WHERE acct.tenant = t AND acct.customer_id = held AND acct.currency_code = source_currency
      AND acct.deleted_at IS NULL;

    -- A retry of a claim that already landed reports the same target account instead of a refusal: the
    -- money did move, so 400 would tell the client the opposite of what happened. This has to be checked
    -- before the balance guard, because a completed claim is exactly what leaves the source empty.
    IF target_id IS NOT NULL AND EXISTS (SELECT FROM public.store_credit_account_transaction AS tr
        WHERE tr.tenant = t AND tr.account_id = source_id AND tr.type = 'debit'
          AND tr.reference = 'store-credit' AND tr.reference_id = target_id
          AND tr.deleted_at IS NULL) THEN
        RETURN jsonb_build_object('store_credit_account', jsonb_build_object(
            'id', target_id, 'customer_id', target_customer, 'currency_code', source_currency));
    END IF;

    -- Read under the lock: the figure being moved is the one this transaction computed for itself.
    SELECT s.balance INTO balance FROM shop.loyalty_store_stats(t, source_id) AS s;
    moving := trim_scale(balance);
    IF moving <= 0 THEN PERFORM shop.reject(400); END IF;

    IF target_id IS NULL THEN
        target_id := shop.uid('sc_acc_');
        target_customer := held;
        INSERT INTO public.store_credit_account (id, tenant, currency_code, customer_id)
        VALUES (target_id, t, source_currency, held);
    END IF;

    INSERT INTO public.store_credit_account_transaction
        (id, tenant, account_id, amount, raw_amount, type, reference, reference_id)
    VALUES (shop.uid('sc_trx_'), t, target_id, moving, shop.raw(moving), 'credit',
            'store-credit', source_id),
        (shop.uid('sc_trx_'), t, source_id, moving, shop.raw(moving), 'debit',
            'store-credit', target_id);

    RETURN jsonb_build_object('store_credit_account', jsonb_build_object(
        'id', target_id, 'customer_id', target_customer, 'currency_code', source_currency));
END;
$$;

REVOKE EXECUTE ON FUNCTION
    shop.loyalty_store_customer(text, text), shop.loyalty_store_stats(text, text),
    shop.loyalty_store_fields(text, text[]), shop.loyalty_store_stamp(timestamp with time zone),
    shop.api_loyalty_store_gift_card(text, text, text, text, text, jsonb),
    shop.api_loyalty_store_credit_accounts(text, text, text, text, text, jsonb),
    shop.api_loyalty_store_credit_account(text, text, text, text, text, jsonb),
    shop.api_loyalty_store_credit_claim(text, text, text, text, text, jsonb)
FROM PUBLIC;
GRANT EXECUTE ON FUNCTION
    shop.loyalty_store_customer(text, text), shop.loyalty_store_stats(text, text),
    shop.loyalty_store_fields(text, text[]), shop.loyalty_store_stamp(timestamp with time zone),
    shop.api_loyalty_store_gift_card(text, text, text, text, text, jsonb),
    shop.api_loyalty_store_credit_accounts(text, text, text, text, text, jsonb),
    shop.api_loyalty_store_credit_account(text, text, text, text, text, jsonb),
    shop.api_loyalty_store_credit_claim(text, text, text, text, text, jsonb)
TO shop;
-- Table access goes through one guarded block. A plain GRANT on a relation the admin lane has not created
-- yet is an ERROR at install time, and native/install.sh runs with ON_ERROR_STOP=1, so it would abort the
-- schema for every other lane; to_regclass turns the same situation into "nothing to grant yet". Every
-- name below is a literal in this file, so the assembled statements carry no caller-supplied text.
--
-- Only the access this lane actually uses: it reads cards and links, inserts accounts and ledger rows, and
-- edits no existing row, because an account holds no balance column to edit. native/grants.sql later grants
-- execute on every shop function to the shop login.
DO $$
DECLARE grantee boolean;
DECLARE spec text[];
BEGIN
    SELECT EXISTS (SELECT FROM pg_roles WHERE rolname = 'shop') INTO grantee;
    IF NOT grantee THEN RETURN; END IF;
    FOREACH spec SLICE 1 IN ARRAY ARRAY[
        ARRAY['public.loyalty_gift_card', 'SELECT'],
        ARRAY['public.loyalty_gift_card_account', 'SELECT'],
        ARRAY['public.store_credit_account', 'SELECT, INSERT'],
        ARRAY['public.store_credit_account_transaction', 'SELECT, INSERT']
    ] LOOP
        IF to_regclass(spec[1]) IS NOT NULL THEN
            EXECUTE 'GRANT ' || spec[2] || ' ON TABLE ' || spec[1] || ' TO shop';
        END IF;
    END LOOP;
END $$;
