-- Install after extensions/ledger/ledger.sql, before the first native settlement.
BEGIN;

-- Each allocation has its own reference, even when several refund rows
-- share one customer-facing order refund ID. Amounts here are major units.
CREATE VIEW ledger.commerce_payments AS
SELECT pc.metadata->>'tenant' AS tenant, o.id AS order_id, p.currency_code,
       e.kind, e.reference_id, 'ordtrx_' || e.kind || '_' || e.reference_id AS command_id,
       e.amount, CASE e.kind WHEN 'capture' THEN e.amount ELSE -e.amount END AS signed_amount,
       CASE e.kind WHEN 'capture' THEN 'processor_clearing' ELSE 'order_receivable' END AS debit_account,
       CASE e.kind WHEN 'capture' THEN 'order_receivable' ELSE 'processor_clearing' END AS credit_account,
       p.id AS payment_id, p.amount AS authorized_amount,
       cap.live_amount AS payment_captured, ref.live_amount AS payment_refunded
FROM (
    SELECT 'capture' AS kind, id AS reference_id, payment_id, amount
    FROM public.capture WHERE deleted_at IS NULL
    UNION ALL
    SELECT 'refund', id, payment_id, amount
    FROM public.refund WHERE deleted_at IS NULL AND status = 'succeeded'
) e
-- A partially captured payment has no completion stamp yet, so its live capture rows, not the
-- stamp, decide whether the entry belongs in the journal.
JOIN public.payment p ON p.id = e.payment_id AND p.deleted_at IS NULL
    AND (p.captured_at IS NOT NULL OR EXISTS (
        SELECT 1 FROM public.capture c WHERE c.payment_id = p.id AND c.deleted_at IS NULL))
-- Per-payment totals, so a capture split across several rows is reconciled against the whole
-- authorization instead of only against the single row that used to exist.
CROSS JOIN LATERAL (
    SELECT coalesce(sum(c.amount), 0) AS live_amount FROM public.capture c
    WHERE c.payment_id = p.id AND c.deleted_at IS NULL
) cap
CROSS JOIN LATERAL (
    SELECT coalesce(sum(r.amount), 0) AS live_amount FROM public.refund r
    WHERE r.payment_id = p.id AND r.deleted_at IS NULL AND r.status = 'succeeded'
) ref
JOIN public.payment_collection pc ON pc.id = p.payment_collection_id AND pc.deleted_at IS NULL
    AND pc.currency_code = p.currency_code
JOIN public.order_payment_collection link ON link.payment_collection_id = pc.id AND link.deleted_at IS NULL
JOIN public."order" o ON o.id = link.order_id AND o.deleted_at IS NULL
    AND o.id = pc.metadata->>'cart_id' AND o.metadata->>'tenant' = pc.metadata->>'tenant'
    AND o.currency_code = pc.currency_code;

-- Both direct commands and provider acknowledgements call shop.settle.
-- The runtime roles need no access to the private journal or posting API.
CREATE OR REPLACE FUNCTION shop.record_settlement(transaction_id text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = pg_catalog, pg_temp AS $$
DECLARE
    source ledger.commerce_payments;
    units numeric;
BEGIN
    SELECT p.* INTO STRICT source FROM ledger.commerce_payments p
    JOIN public.order_transaction tx ON tx.id = p.command_id AND tx.deleted_at IS NULL
      AND p.kind = tx.reference AND p.reference_id = tx.reference_id
      AND p.order_id = tx.order_id AND p.currency_code = tx.currency_code
      AND p.signed_amount = tx.amount
    WHERE tx.id = transaction_id;

    -- Native Commerce prices use hundredths. Never round a fractional unit.
    units := source.amount * 100;
    IF units <> trunc(units) THEN
        RAISE EXCEPTION 'Invalid settlement precision' USING ERRCODE = '22023';
    END IF;
    PERFORM ledger.post(source.tenant, source.command_id, upper(source.currency_code),
        source.debit_account, source.credit_account, units::bigint);
END $$;
REVOKE ALL ON FUNCTION shop.record_settlement(text) FROM PUBLIC;

-- Compare individual events, including offsetting payments that would be
-- invisible to a check of net balances. Reserve ordtrx_ for this adapter.
CREATE VIEW ledger.commerce_discrepancies AS
SELECT coalesce(e.tenant, j.tenant) AS tenant, coalesce(e.command_id, tx.id, j.command_id) AS command_id,
       e.signed_amount AS payment, tx.amount AS settlement, j.amount AS posted_units,
       e.payment_captured AS captured, e.payment_refunded AS refunded,
       e.authorized_amount AS authorized
FROM ledger.commerce_payments e
FULL JOIN (SELECT * FROM public.order_transaction
           WHERE reference IN ('capture','refund') AND deleted_at IS NULL) tx
    ON tx.id = e.command_id
FULL JOIN (SELECT * FROM ledger.journal
           WHERE starts_with(command_id, 'ordtrx_') OR starts_with(reverses, 'ordtrx_')) j
    ON j.tenant = e.tenant AND j.command_id = e.command_id
WHERE e.command_id IS NULL OR tx.id IS NULL OR j.command_id IS NULL
   OR (e.kind, e.reference_id, e.order_id, e.signed_amount, e.currency_code)
       IS DISTINCT FROM (tx.reference, tx.reference_id, tx.order_id, tx.amount, tx.currency_code)
   OR (upper(e.currency_code), e.debit_account, e.credit_account, e.amount * 100)
       IS DISTINCT FROM (j.currency, j.debit_account, j.credit_account, j.amount)
   OR j.reverses IS NOT NULL
   -- Repeat captures settle one event each, so a capture set that outruns its authorization, or a
   -- refund set that outruns the captures, is invisible to the per-event comparisons above.
   OR e.payment_captured > e.authorized_amount
   OR e.payment_refunded > e.payment_captured;

COMMIT;
