-- Run as the fixture owner after the native provider trials.
\set ON_ERROR_STOP on
BEGIN;
DO $$
DECLARE
    offline public.payment;
    refund_id text;
    before_balance bigint;
    before_refunded numeric;
    entries bigint;
    capture_rows bigint;
    captured_major numeric;
    entry_rows bigint;
    entry_units bigint;
    posted_total bigint;
    probe_capture text;
    stamp_before timestamptz;
BEGIN
    IF has_schema_privilege('shop', 'ledger', 'USAGE')
       OR has_schema_privilege('shop_worker', 'ledger', 'USAGE') THEN
        RAISE EXCEPTION 'Commerce roles have direct ledger access';
    END IF;
    IF EXISTS (SELECT FROM ledger.commerce_discrepancies)
       OR EXISTS (SELECT FROM (SELECT DISTINCT tenant FROM ledger.journal) t,
                  LATERAL ledger.reconcile(t.tenant)) THEN
        RAISE EXCEPTION 'Native payments, journal or balances disagree';
    END IF;

    -- Require both recovered worker effects. A pending/failed attempt must
    -- never create a journal row, even if a later retry might succeed.
    IF (SELECT count(DISTINCT q.operation) FROM provider_payment.outbox q
        JOIN ledger.journal j ON j.tenant = q.tenant AND j.command_id = 'ordtrx_' || q.operation || '_' || q.id
        WHERE q.operation IN ('capture','refund') AND q.state = 'succeeded' AND q.attempts > 1) <> 2
       OR EXISTS (SELECT FROM provider_payment.outbox q JOIN ledger.journal j
          ON j.tenant = q.tenant AND j.command_id = 'ordtrx_' || q.operation || '_' || q.id
          WHERE q.state <> 'succeeded') THEN
        RAISE EXCEPTION 'Incorrect provider settlement after retry';
    END IF;

    -- Inject a failure after a real offline refund has posted. Check that
    -- the source, order transaction, journal and cached balance all unwind.
    SELECT p.* INTO STRICT offline FROM public.payment p
    JOIN public.payment_collection pc ON pc.id = p.payment_collection_id
    JOIN public."order" o ON o.id = pc.metadata->>'cart_id'
    WHERE pc.metadata->>'tenant' = 'demo' AND p.provider_id = 'pp_system_default'
      AND p.currency_code = 'usd' AND o.canceled_at IS NULL AND o.deleted_at IS NULL
      AND pc.captured_amount > coalesce(pc.refunded_amount, 0)
      AND p.deleted_at IS NULL AND p.canceled_at IS NULL
      -- The capture rows, not the completion stamp, are what the journal follows, and a refund needs
      -- a live capture sum too, so the fixture payment must carry at least one capture row.
      AND EXISTS (SELECT 1 FROM public.capture c
          WHERE c.payment_id = p.id AND c.deleted_at IS NULL)
    ORDER BY p.created_at, p.id LIMIT 1;
    SELECT refunded_amount INTO before_refunded FROM public.payment_collection WHERE id = offline.payment_collection_id;
    before_balance := ledger.balance('demo', 'USD', 'processor_clearing');
    SELECT count(*) INTO entries FROM ledger.journal;
    BEGIN
        SELECT document #>> '{refund,id}' INTO STRICT refund_id FROM
            shop.refund('demo', 'admin', offline.payment_session_id, '{"amount":1,"reason":"rollback proof"}');
        IF NOT EXISTS (SELECT FROM ledger.journal WHERE tenant = 'demo' AND currency = 'USD'
            AND command_id = 'ordtrx_refund_' || refund_id AND amount = 1
            AND debit_account = 'order_receivable' AND credit_account = 'processor_clearing')
           OR ledger.balance('demo','USD','processor_clearing') <> before_balance + 1 THEN
            RAISE EXCEPTION 'Missing one-cent refund posting before injected failure';
        END IF;
        RAISE EXCEPTION 'Deliberate failure after posting' USING ERRCODE = 'BL001';
    EXCEPTION WHEN SQLSTATE 'BL001' THEN NULL;
    END;

    IF EXISTS (SELECT FROM public.refund WHERE id = refund_id)
       OR EXISTS (SELECT FROM public.order_transaction WHERE reference_id = refund_id)
       OR (SELECT refunded_amount FROM public.payment_collection WHERE id = offline.payment_collection_id)
          IS DISTINCT FROM before_refunded
       OR (SELECT count(*) FROM ledger.journal) <> entries
       OR ledger.balance('demo','USD','processor_clearing') <> before_balance
       OR EXISTS (SELECT FROM ledger.reconcile('demo')) THEN
        RAISE EXCEPTION 'Refund rollback left settlement effects';
    END IF;

    -- Exercise the opposite failure direction. PostgreSQL would round
    -- 1.9 cents to 2 on a direct cast to bigint.
    BEGIN
        INSERT INTO public.refund (id, payment_id, amount, raw_amount, status)
        VALUES (refund_id, offline.id, 0.019, shop.raw(0.019), 'succeeded');
        PERFORM shop.settle(pc.metadata->>'cart_id', 'refund', refund_id, 0.019)
        FROM public.payment_collection pc WHERE pc.id = offline.payment_collection_id;
        RAISE EXCEPTION 'Ledger accepted a fractional minor unit';
    EXCEPTION WHEN invalid_parameter_value THEN NULL;
    END;
    IF EXISTS (SELECT FROM public.refund WHERE id = refund_id)
       OR EXISTS (SELECT FROM ledger.commerce_discrepancies) THEN
        RAISE EXCEPTION 'Failed ledger posting left payment effects';
    END IF;

    -- Partial and repeat captures: one payment row carries the whole authorization while every
    -- capture hangs below it, so the journal must hold exactly one entry per live capture row and
    -- must total those rows rather than the payment amount.
    SELECT count(*), coalesce(sum(c.amount), 0) INTO STRICT capture_rows, captured_major
    FROM public.capture c WHERE c.payment_id = offline.id AND c.deleted_at IS NULL;
    IF capture_rows < 1 OR captured_major <= 0 THEN
        RAISE EXCEPTION 'Settled payment % has no live capture rows to reconcile', offline.id;
    END IF;

    SELECT count(*), coalesce(sum(amount * 100), 0)::bigint INTO STRICT entry_rows, entry_units
    FROM ledger.commerce_payments WHERE kind = 'capture' AND payment_id = offline.id;
    SELECT coalesce(sum(j.amount), 0)::bigint INTO STRICT posted_total FROM ledger.journal j
    JOIN ledger.commerce_payments e ON e.tenant = j.tenant AND e.command_id = j.command_id
    WHERE e.kind = 'capture' AND e.payment_id = offline.id;
    IF entry_rows <> capture_rows
       OR entry_units <> trim_scale(captured_major * 100)::bigint
       OR posted_total <> entry_units
       OR (SELECT count(DISTINCT command_id) FROM ledger.commerce_payments
           WHERE kind = 'capture' AND payment_id = offline.id) <> capture_rows
       OR EXISTS (SELECT FROM ledger.commerce_discrepancies) THEN
        RAISE EXCEPTION 'Capture rows of payment % do not reconcile one per journal entry', offline.id;
    END IF;

    -- Clear the completion stamp, which is exactly how an unfinished partial capture leaves it.
    -- Journal membership follows the capture rows, so the entries and their totals must survive.
    stamp_before := offline.captured_at;
    UPDATE public.payment SET captured_at = NULL WHERE id = offline.id;
    IF (SELECT count(*) FROM ledger.commerce_payments
            WHERE kind = 'capture' AND payment_id = offline.id) <> capture_rows
       OR (SELECT coalesce(sum(amount * 100), 0)::bigint FROM ledger.commerce_payments
            WHERE kind = 'capture' AND payment_id = offline.id) <> entry_units
       OR EXISTS (SELECT FROM ledger.commerce_discrepancies) THEN
        RAISE EXCEPTION 'An unstamped partial capture left the settlement journal';
    END IF;
    UPDATE public.payment SET captured_at = stamp_before WHERE id = offline.id;

    -- A balanced journal can still disagree with the payment records. Perturb one live capture row
    -- so a repeat capture cannot mask the change behind its siblings, and take it past the
    -- authorization so the per-payment ceiling is exercised as well as the per-event comparison.
    SELECT c.id INTO STRICT probe_capture FROM public.capture c
    WHERE c.payment_id = offline.id AND c.deleted_at IS NULL ORDER BY c.id LIMIT 1;
    UPDATE public.capture SET amount = trim_scale(offline.amount + 0.01) WHERE id = probe_capture;
    IF NOT EXISTS (SELECT FROM ledger.commerce_discrepancies WHERE payment <> settlement)
       OR (SELECT count(*) FROM ledger.commerce_discrepancies
            WHERE payment <> settlement) <> 1
       OR NOT EXISTS (SELECT FROM ledger.commerce_discrepancies
            WHERE payment <> settlement AND command_id = 'ordtrx_capture_' || probe_capture)
       OR NOT EXISTS (SELECT FROM ledger.commerce_discrepancies
            WHERE captured > authorized AND command_id = 'ordtrx_capture_' || probe_capture) THEN
        RAISE EXCEPTION 'Reconciliation failed to detect changed source payment';
    END IF;
    RAISE NOTICE 'Verified % native ledger postings, provider retries, refund rollback and payment reconciliation', entries;
END $$;
ROLLBACK;
