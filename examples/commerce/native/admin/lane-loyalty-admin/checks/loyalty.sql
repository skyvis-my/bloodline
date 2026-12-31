-- Run after the loyalty admin lane has issued gift cards and moved store credit on a seeded database.
--
-- Nothing here repeats a fixture value. Each clause states an invariant that must hold for whatever the
-- lane actually created, so a changed case cannot quietly make the proof weaker, and an empty database
-- fails the witness clause instead of passing every check vacuously.
\set ON_ERROR_STOP on
BEGIN READ ONLY;

DO $$
DECLARE
    witnesses bigint;
BEGIN
    -- Loyalty state belongs to the same store as every other commerce row: no second namespace.
    IF to_regnamespace('market') IS NOT NULL OR EXISTS (
        SELECT FROM pg_class WHERE relnamespace = 'shop'::regnamespace
        AND relkind IN ('r', 'p', 'm', 'f')
    ) THEN
        RAISE EXCEPTION 'Loyalty lane installed a table outside the public namespace';
    END IF;
    IF to_regclass('public.loyalty_gift_card') IS NULL
       OR to_regclass('public.store_credit_account') IS NULL
       OR to_regclass('public.store_credit_account_transaction') IS NULL
       OR to_regclass('public.loyalty_gift_card_account') IS NULL THEN
        RAISE EXCEPTION 'Loyalty lane tables are missing';
    END IF;

    -- The lane has to have run: a proof over zero rows would pass every clause below.
    SELECT count(*) INTO witnesses FROM public.loyalty_gift_card;
    IF witnesses = 0 THEN RAISE EXCEPTION 'Loyalty lane created no gift cards to inspect'; END IF;
    SELECT count(*) INTO witnesses FROM public.store_credit_account_transaction
        WHERE type = 'debit';
    IF witnesses = 0 THEN RAISE EXCEPTION 'Loyalty lane never debited an account'; END IF;
    SELECT count(*) INTO witnesses FROM public.store_credit_account_transaction
        WHERE reference = 'gift_card';
    IF witnesses = 0 THEN RAISE EXCEPTION 'Gift card issuance left no ledger row'; END IF;

    -- Tenant scope is a property of every row, never of a caller-supplied filter.
    IF EXISTS (SELECT FROM public.loyalty_gift_card WHERE tenant IS NULL OR tenant = '')
       OR EXISTS (SELECT FROM public.store_credit_account WHERE tenant IS NULL OR tenant = '')
       OR EXISTS (SELECT FROM public.store_credit_account_transaction WHERE tenant IS NULL OR tenant = '')
       OR EXISTS (SELECT FROM public.loyalty_gift_card_account WHERE tenant IS NULL OR tenant = '') THEN
        RAISE EXCEPTION 'Loyalty state was written without a tenant';
    END IF;

    -- Issuing a card and its anonymous account is one command upstream, so the link is total and 1:1.
    IF EXISTS (SELECT g.id FROM public.loyalty_gift_card g
        WHERE g.deleted_at IS NULL AND (SELECT count(*) FROM public.loyalty_gift_card_account link
            WHERE link.gift_card_id = g.id) <> 1) THEN
        RAISE EXCEPTION 'A live gift card is not linked to exactly one account';
    END IF;
    IF EXISTS (SELECT link.store_credit_account_id FROM public.loyalty_gift_card_account link
        JOIN public.store_credit_account held ON held.id = link.store_credit_account_id
        WHERE held.deleted_at IS NOT NULL) THEN
        RAISE EXCEPTION 'A gift card stays linked to a deleted account';
    END IF;

    -- The issuing credit equals the card value, lands in the card currency, and names the card.
    IF EXISTS (
        SELECT g.id, link.store_credit_account_id FROM public.loyalty_gift_card g
        JOIN public.loyalty_gift_card_account link ON link.gift_card_id = g.id
        JOIN public.store_credit_account held ON held.id = link.store_credit_account_id
        JOIN public.store_credit_account_transaction tr ON tr.account_id = held.id
            AND tr.reference = 'gift_card' AND tr.reference_id = g.id AND tr.deleted_at IS NULL
        WHERE g.deleted_at IS NULL AND held.deleted_at IS NULL
          AND (tr.type <> 'credit' OR tr.amount <> g.value OR held.currency_code <> g.currency_code
               OR held.customer_id IS NOT NULL OR tr.tenant <> g.tenant)
    ) THEN
        RAISE EXCEPTION 'Gift card credit does not match the card it was issued from';
    END IF;
    IF EXISTS (SELECT g.id FROM public.loyalty_gift_card g
        JOIN public.loyalty_gift_card_account link ON link.gift_card_id = g.id
        WHERE g.deleted_at IS NULL AND NOT EXISTS (SELECT FROM public.store_credit_account_transaction tr
            WHERE tr.account_id = link.store_credit_account_id AND tr.reference = 'gift_card'
              AND tr.reference_id = g.id AND tr.deleted_at IS NULL)) THEN
        RAISE EXCEPTION 'A linked gift card has no issuing credit row';
    END IF;

    -- Generated codes keep the pinned grammar: a four-character prefix section plus equal-length
    -- sections drawn from the alphabet that omits 0, O, 1 and I.
    IF EXISTS (SELECT code FROM public.loyalty_gift_card WHERE deleted_at IS NULL
        AND code ~ '^GIFT-' AND NOT (code ~ '^GIFT-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}'
            '(-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}){3}$')) THEN
        RAISE EXCEPTION 'Generated gift card code left the pinned generator shape';
    END IF;
    IF EXISTS (SELECT code FROM public.store_credit_account WHERE deleted_at IS NULL AND code ~ '^SC-'
        AND NOT (code ~ '^SC-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}'
            '(-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{4}){3}$')) THEN
        RAISE EXCEPTION 'Generated store credit code left the pinned generator shape';
    END IF;
    IF EXISTS (SELECT FROM public.loyalty_gift_card WHERE deleted_at IS NULL
        AND code <> btrim(code) OR octet_length(code) NOT BETWEEN 1 AND 128) THEN
        RAISE EXCEPTION 'Gift card code escaped the bounded field grammar';
    END IF;

    -- Value and amount stay positive and exact, and the raw mirror agrees with the number it shadows.
    IF EXISTS (SELECT FROM public.loyalty_gift_card WHERE value <= 0 OR raw_value <> shop.raw(value)) THEN
        RAISE EXCEPTION 'A gift card value is unusable or unmirrored';
    END IF;
    IF EXISTS (SELECT FROM public.store_credit_account_transaction
        WHERE amount <= 0 OR raw_amount <> shop.raw(amount)) THEN
        RAISE EXCEPTION 'A store credit transaction amount is non-positive or unmirrored';
    END IF;
    IF EXISTS (SELECT FROM public.store_credit_account_transaction WHERE type NOT IN ('credit', 'debit')) THEN
        RAISE EXCEPTION 'A store credit transaction carries an unknown movement';
    END IF;
    IF EXISTS (SELECT FROM public.loyalty_gift_card WHERE status NOT IN ('pending', 'redeemed')) THEN
        RAISE EXCEPTION 'A gift card carries an unknown status';
    END IF;

    -- A transaction may never reach outside its own account or tenant.
    IF EXISTS (SELECT tr.id FROM public.store_credit_account_transaction tr
        LEFT JOIN public.store_credit_account held ON held.id = tr.account_id
        WHERE held.id IS NULL OR held.tenant <> tr.tenant) THEN
        RAISE EXCEPTION 'A store credit transaction escaped its account';
    END IF;

    -- Balance is derived, so it must agree with the ledger for every account, be non-negative, and stay
    -- non-negative at every point in insertion order. A debit that outran the credit is the bug.
    IF EXISTS (
        SELECT held.id, walk.credits, walk.debits, walk.balance FROM public.store_credit_account held
        CROSS JOIN LATERAL (
            SELECT coalesce(sum(tr.amount) FILTER (WHERE tr.type = 'credit'), 0) AS credits,
                coalesce(sum(tr.amount) FILTER (WHERE tr.type = 'debit'), 0) AS debits,
                coalesce(sum(CASE WHEN tr.type = 'credit' THEN tr.amount ELSE -tr.amount END), 0) AS balance
            FROM public.store_credit_account_transaction tr
            WHERE tr.account_id = held.id AND tr.tenant = held.tenant AND tr.deleted_at IS NULL
        ) walk
        WHERE held.deleted_at IS NULL AND (walk.balance <> walk.credits - walk.debits
            OR walk.balance < 0 OR walk.credits < 0 OR walk.debits < 0)
    ) THEN
        RAISE EXCEPTION 'A store credit balance disagrees with its own ledger';
    END IF;
    IF EXISTS (
        SELECT running FROM (
            SELECT sum(CASE WHEN tr.type = 'credit' THEN tr.amount ELSE -tr.amount END)
                OVER (PARTITION BY tr.account_id ORDER BY tr.seq) AS running
            FROM public.store_credit_account_transaction tr
            JOIN public.store_credit_account held ON held.id = tr.account_id
                AND held.tenant = tr.tenant AND held.deleted_at IS NULL
            WHERE tr.deleted_at IS NULL
        ) walk WHERE walk.running < 0
    ) THEN
        RAISE EXCEPTION 'An account went overdrawn partway through its ledger';
    END IF;

    -- Only live transactions count: a soft-deleted row must not be spendable again.
    IF EXISTS (SELECT held.id FROM public.store_credit_account held
        WHERE held.deleted_at IS NULL AND (SELECT coalesce(sum(
                CASE WHEN tr.type = 'credit' THEN tr.amount ELSE -tr.amount END), 0)
            FROM public.store_credit_account_transaction tr
            WHERE tr.account_id = held.id AND tr.deleted_at IS NOT NULL) <> 0) THEN
        RAISE EXCEPTION 'A soft-deleted ledger row still carries weight';
    END IF;
END $$;

-- The projection and the stored rows answer the same question: reading an account never recomputes a
-- number that the ledger cannot reproduce.
DO $$
DECLARE
    held record;
BEGIN
    FOR held IN SELECT account.id, account.tenant FROM public.store_credit_account account
        WHERE account.deleted_at IS NULL ORDER BY account.created_at, account.id
    LOOP
        IF (SELECT jsonb_build_object('balance', trim_scale(stats.balance),
                'credits', trim_scale(stats.credits), 'debits', trim_scale(stats.debits))
            FROM shop.loyalty_stats(held.tenant, held.id) AS stats)
           IS DISTINCT FROM (SELECT jsonb_build_object('balance', trim_scale((doc->>'balance')::numeric),
                'credits', trim_scale((doc->>'credits')::numeric),
                'debits', trim_scale((doc->>'debits')::numeric))
            FROM (SELECT shop.loyalty_account_document(held.tenant, held.id,
                'balance,credits,debits') AS doc) projected) THEN
            RAISE EXCEPTION 'Store credit projection diverged from the ledger for %', held.id;
        END IF;
    END LOOP;
    RAISE NOTICE 'Loyalty ledger, links, generators and balances agree for every account read';
END $$;

COMMIT;
