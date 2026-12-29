-- Run after the lifecycle trial against the fresh native database.
\set ON_ERROR_STOP on
BEGIN READ ONLY;

DO $$
DECLARE
    total_raw CONSTANT jsonb := '{"value":"25.68","precision":20}';
    refund_raw CONSTANT jsonb := '{"value":"5.68","precision":20}';
    tea_order text;
    tea_session text;
    expected record;
    trial_order text;
    totals jsonb;
BEGIN
    SELECT resource INTO STRICT tea_order
    FROM critical.commands AS command
    WHERE (tenant, subject, operation, request_key, command.expected) = ('demo', 'alice', 'checkout', 'place-tea', 3);

    IF NOT (SELECT is_called AND last_value = 2 FROM shop.captures) THEN
        RAISE EXCEPTION 'Expected one rolled-back capture and one committed capture';
    END IF;

    IF (SELECT count(*) FROM public.payment_collection) <> 2
       OR (SELECT count(*) FROM public.cart_payment_collection) <> 2
       OR (SELECT count(*) FROM public.payment_session) <> 2
       OR (SELECT count(*) FROM public.order_payment_collection) <> 1
       OR (SELECT count(*) FROM public.payment) <> 1
       OR (SELECT count(*) FROM public.capture) <> 1
       OR (SELECT count(*) FROM public.refund) <> 1
       OR (SELECT count(*) FROM public.order_transaction) <> 2 THEN
        RAISE EXCEPTION 'Expected two trial sessions, one payment, one capture, one refund and two transactions';
    END IF;

    SELECT session.id INTO tea_session
    FROM public."order" AS placed
    JOIN public.order_cart AS cart_order ON cart_order.order_id = placed.id
    JOIN public.cart AS cart ON cart.id = cart_order.cart_id
    JOIN public.cart_payment_collection AS cart_link ON cart_link.cart_id = cart.id
    JOIN public.order_payment_collection AS order_link
      ON (order_link.order_id, order_link.payment_collection_id) = (placed.id, cart_link.payment_collection_id)
    JOIN public.payment_collection AS collection ON collection.id = order_link.payment_collection_id
    JOIN public.payment_session AS session ON session.payment_collection_id = collection.id
    JOIN public.payment AS payment
      ON (payment.payment_session_id, payment.payment_collection_id) = (session.id, collection.id)
    JOIN public.capture AS capture ON capture.payment_id = payment.id
    JOIN public.refund AS refund ON refund.payment_id = payment.id
    JOIN public.order_transaction AS credit
      ON (credit.order_id, credit.reference, credit.reference_id) = (placed.id, 'capture', capture.id)
    JOIN public.order_transaction AS debit
      ON (debit.order_id, debit.reference, debit.reference_id) = (placed.id, 'refund', refund.id)
    WHERE placed.id = tea_order AND cart.id = tea_order AND cart.completed_at IS NOT NULL
      AND collection.metadata @> jsonb_build_object('tenant', 'demo', 'subject', 'alice', 'cart_id', tea_order, 'version', 3)
      AND (placed.currency_code, cart.currency_code, collection.currency_code, session.currency_code, payment.currency_code)
          = ('usd', 'usd', 'usd', 'usd', 'usd')
      AND collection.status = 'completed' AND session.status = 'authorized'
      AND session.provider_id = 'pp_system_default' AND payment.provider_id = session.provider_id
      AND session.metadata = collection.metadata
      AND (collection.amount, collection.authorized_amount, collection.captured_amount, collection.refunded_amount)
          = (25.68, 25.68, 25.68, 5.68)
      AND (collection.raw_amount, collection.raw_authorized_amount, collection.raw_captured_amount, collection.raw_refunded_amount)
          = (total_raw, total_raw, total_raw, refund_raw)
      AND (session.amount, payment.amount, capture.amount, refund.amount) = (25.68, 25.68, 25.68, 5.68)
      AND (session.raw_amount, payment.raw_amount, capture.raw_amount, refund.raw_amount)
          = (total_raw, total_raw, total_raw, refund_raw)
      AND payment.canceled_at IS NULL AND payment.captured_at = session.authorized_at
      AND payment.captured_at = collection.completed_at
      AND capture.created_by = 'admin'
      AND refund.status = 'succeeded' AND refund.note = 'partial' AND refund.created_by = 'admin'
      AND (credit.version, debit.version, credit.currency_code, debit.currency_code) = (1, 1, 'usd', 'usd')
      AND (credit.amount, credit.raw_amount, debit.amount, debit.raw_amount)
          = (25.68, total_raw, -5.68, '{"value":"-5.68","precision":20}'::jsonb)
      AND placed.deleted_at IS NULL AND cart.deleted_at IS NULL AND cart_order.deleted_at IS NULL
      AND cart_link.deleted_at IS NULL AND order_link.deleted_at IS NULL
      AND collection.deleted_at IS NULL AND session.deleted_at IS NULL AND payment.deleted_at IS NULL
      AND capture.deleted_at IS NULL AND refund.deleted_at IS NULL
      AND credit.deleted_at IS NULL AND debit.deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Tea payment links or settlement differ from a USD 25.68 capture and USD 5.68 refund';
    END IF;

    IF NOT EXISTS (
        SELECT FROM public.cart AS cart
        JOIN public.cart_line_item AS line ON line.cart_id = cart.id AND line.product_id = 'quote-tea'
        JOIN public.cart_payment_collection AS link ON link.cart_id = cart.id
        JOIN public.payment_collection AS collection ON collection.id = link.payment_collection_id
        JOIN public.payment_session AS session ON session.payment_collection_id = collection.id
        WHERE cart.completed_at IS NULL AND cart.deleted_at IS NULL AND line.deleted_at IS NULL
          AND link.deleted_at IS NULL AND collection.deleted_at IS NULL AND session.deleted_at IS NULL
          AND collection.metadata @> jsonb_build_object('tenant', 'demo', 'subject', 'alice', 'cart_id', cart.id, 'version', 3)
          AND (collection.currency_code, session.currency_code, session.provider_id) = ('usd', 'usd', 'pp_system_default')
          AND (collection.amount, collection.raw_amount, session.amount, session.raw_amount)
              = (25.68, total_raw, 25.68, total_raw)
          AND session.metadata = collection.metadata
          AND collection.status = 'not_paid' AND collection.completed_at IS NULL
          AND session.status = 'pending' AND session.authorized_at IS NULL
          AND (collection.authorized_amount, collection.captured_amount, collection.refunded_amount)
              IS NOT DISTINCT FROM (NULL::numeric, NULL::numeric, NULL::numeric)
          AND (collection.raw_authorized_amount, collection.raw_captured_amount, collection.raw_refunded_amount)
              IS NOT DISTINCT FROM (NULL::jsonb, NULL::jsonb, NULL::jsonb)
    ) THEN
        RAISE EXCEPTION 'Stale quote must retain its pending session without any settlement effects';
    END IF;

    IF (SELECT count(*) FROM critical.commands
        WHERE request_key IN ('trial-capture', 'trial-refund', 'trial-before-capture',
                              'trial-after-capture-fault', 'trial-over-refund')) <> 2
       OR (SELECT count(*) FROM critical.commands AS command
           WHERE (tenant, subject, operation, command.expected) = ('demo', 'admin', 'POST', 0)
             AND (request_key, resource) IN (
                 ('trial-capture', '/admin/payments/' || tea_session || '/capture'),
                 ('trial-refund', '/admin/payments/' || tea_session || '/refund')
             )) <> 2 THEN
        RAISE EXCEPTION 'Expected receipts only for the applied demo capture and refund';
    END IF;

    IF (SELECT count(*) FROM public.order_summary) <> 3 THEN
        RAISE EXCEPTION 'Expected one summary per trial order';
    END IF;

    FOR expected IN
        SELECT * FROM (VALUES
            ('place-tea', NULL, 25.68, 25.68, 5.68, 20, 5.68),
            ('recover-tea', NULL, 25.68, 0, 0, 0, 25.68),
            ('last-a', 'last-b', 11.40, 0, 0, 0, 11.40)
        ) AS cases(request_key, alternate_key, total, paid, refunded, net, pending)
    LOOP
        SELECT command.resource INTO STRICT trial_order
        FROM critical.commands AS command
        WHERE (command.tenant, command.subject, command.operation, command.expected) = ('demo', 'alice', 'checkout', 3)
          AND command.request_key IN (expected.request_key, expected.alternate_key);

        SELECT summary.totals INTO STRICT totals
        FROM public.order_summary AS summary
        WHERE summary.order_id = trial_order AND summary.version = 1 AND summary.deleted_at IS NULL;

        IF EXISTS (
            SELECT FROM (VALUES
                ('original_order_total', expected.total),
                ('current_order_total', expected.total),
                ('accounting_total', expected.total),
                ('credit_line_total', 0),
                ('paid_total', expected.paid),
                ('refunded_total', expected.refunded),
                ('transaction_total', expected.net),
                ('pending_difference', expected.pending)
            ) AS field(name, amount)
            WHERE totals -> field.name IS DISTINCT FROM to_jsonb(field.amount)
               OR totals -> ('raw_' || field.name) IS DISTINCT FROM
                  jsonb_build_object('value', trim_scale(field.amount)::text, 'precision', 20)
        ) THEN
            RAISE EXCEPTION 'Unexpected accounting summary for checkout %', expected.request_key;
        END IF;
    END LOOP;

    RAISE NOTICE 'Verified native payment links, settlement amounts, and rejected payment effects';
END $$;

COMMIT;
