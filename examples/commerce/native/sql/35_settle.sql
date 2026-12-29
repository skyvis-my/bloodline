CREATE FUNCTION shop.summary(order_total numeric, paid numeric, refunded numeric)
RETURNS jsonb LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_object_agg(field.name, field.value)
    FROM (VALUES
        ('original_order_total', order_total),
        ('current_order_total', order_total),
        ('accounting_total', order_total),
        ('credit_line_total', 0),
        ('paid_total', paid),
        ('refunded_total', refunded),
        ('transaction_total', paid - refunded),
        ('pending_difference', order_total - (paid - refunded))
    ) AS total(name, amount)
    CROSS JOIN LATERAL (VALUES
        (total.name, to_jsonb(trim_scale(total.amount))),
        ('raw_' || total.name, shop.raw(trim_scale(total.amount)))
    ) AS field(name, value);
$$;

CREATE FUNCTION shop.settle(order_id text, kind text, reference_id text, amount numeric)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    signed_amount numeric;
BEGIN
    IF kind IS NULL OR kind NOT IN ('capture', 'refund')
       OR amount IS NULL OR amount <= 0 OR amount >= 'Infinity'::numeric
       OR reference_id IS NULL OR reference_id = '' THEN
        PERFORM shop.reject(400);
    END IF;
    signed_amount := trim_scale(CASE kind WHEN 'capture' THEN amount ELSE -amount END);

    INSERT INTO public.order_transaction (
        id, order_id, version, amount, raw_amount, currency_code, reference, reference_id
    )
    SELECT 'ordtrx_' || kind || '_' || settle.reference_id, placed.id, placed.version,
           signed_amount, shop.raw(signed_amount), placed.currency_code, kind, settle.reference_id
    FROM public."order" AS placed
    WHERE placed.id = settle.order_id AND placed.deleted_at IS NULL;

    IF NOT FOUND THEN
        PERFORM shop.reject(404);
    END IF;

    UPDATE public.order_summary AS summary
    SET totals = shop.summary(
            (summary.totals ->> 'current_order_total')::numeric,
            (summary.totals ->> 'paid_total')::numeric + CASE kind WHEN 'capture' THEN amount ELSE 0 END,
            (summary.totals ->> 'refunded_total')::numeric + CASE kind WHEN 'refund' THEN amount ELSE 0 END
        ),
        updated_at = CURRENT_TIMESTAMP
    WHERE summary.id = 'ordsum_' || settle.order_id AND summary.order_id = settle.order_id
      AND summary.deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Missing order summary for settled payment';
    END IF;
END;
$$;
