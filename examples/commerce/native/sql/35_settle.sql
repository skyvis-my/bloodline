GRANT SELECT ON public.order_credit_line TO shop;
GRANT SELECT (id, order_id, amount, raw_amount, deleted_at) ON public.order_transaction TO shop;

CREATE FUNCTION shop.summary(order_total numeric, paid numeric, refunded numeric, credited numeric DEFAULT 0)
RETURNS jsonb LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_object_agg(field.name, field.value)
    FROM (SELECT greatest(order_total - credited, 0) AS current_total) AS balance
    CROSS JOIN LATERAL (VALUES
        ('original_order_total', order_total),
        ('current_order_total', balance.current_total),
        ('accounting_total', balance.current_total),
        ('credit_line_total', credited),
        ('paid_total', paid),
        ('refunded_total', refunded),
        ('transaction_total', paid - refunded),
        ('pending_difference', balance.current_total - (paid - refunded))
    ) AS total(name, amount)
    CROSS JOIN LATERAL (VALUES
        (total.name, to_jsonb(trim_scale(total.amount))),
        ('raw_' || total.name, shop.raw(trim_scale(total.amount)))
    ) AS field(name, value);
$$;

-- The caller holds the order lock (or is importing the order) before writing either ledger.
-- The order quote is the pre-credit price of the current version.
CREATE FUNCTION shop.refresh_order_summary(order_id text)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.order_summary AS summary
    SET totals = shop.summary(
            coalesce((placed.metadata#>>'{quote,total}')::numeric / 100,
                (summary.totals->>'original_order_total')::numeric),
            transactions.paid, transactions.refunded, credits.amount
        ) || jsonb_build_object('original_order_total', summary.totals->'original_order_total',
            'raw_original_order_total', summary.totals->'raw_original_order_total'),
        updated_at = CURRENT_TIMESTAMP
    FROM public."order" AS placed
    CROSS JOIN LATERAL (
        SELECT coalesce(sum(tx.amount) FILTER (WHERE tx.amount > 0), 0) AS paid,
               coalesce(-sum(tx.amount) FILTER (WHERE tx.amount < 0), 0) AS refunded
        FROM public.order_transaction tx WHERE tx.order_id = placed.id AND tx.deleted_at IS NULL
    ) AS transactions
    CROSS JOIN LATERAL (
        SELECT coalesce(sum(c.amount), 0) AS amount
        FROM public.order_credit_line c WHERE c.order_id = placed.id AND c.deleted_at IS NULL
    ) AS credits
    WHERE placed.id = refresh_order_summary.order_id AND placed.deleted_at IS NULL
      AND summary.id = 'ordsum_' || placed.id AND summary.order_id = placed.id
      AND summary.version = placed.version AND summary.deleted_at IS NULL;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Missing order summary';
    END IF;
END;
$$;

-- The optional settlement journal replaces this hook in the private schema.
CREATE FUNCTION shop.record_settlement(transaction_id text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    RETURN;
END $$;

CREATE FUNCTION shop.settle(order_id text, kind text, reference_id text, amount numeric)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    signed_amount numeric;
    tenant text;
    settled boolean;
    retracted boolean;
    settled_rows integer;
    transaction_id text := 'ordtrx_' || kind || '_' || reference_id;
BEGIN
    IF kind IS NULL OR kind NOT IN ('capture', 'refund')
       OR amount IS NULL OR amount <= 0 OR amount >= 'Infinity'::numeric
       OR reference_id IS NULL OR reference_id = '' THEN
        PERFORM shop.reject(400);
    END IF;
    signed_amount := trim_scale(CASE kind WHEN 'capture' THEN amount ELSE -amount END);

    -- A replayed step re-enters with the identity of the row it already posted, because
    -- transaction_id is derived from (kind, reference_id). That row is the whole proof: an
    -- exact match returns without touching either ledger, so the step never posts twice. A
    -- different amount or order under the same identity is a conflicting effect, not a retry,
    -- and a soft-deleted row is a settlement that was unwound. Neither may be re-posted here.
    SELECT x.order_id = settle.order_id AND x.amount = signed_amount, x.deleted_at IS NOT NULL
    INTO settled, retracted
    FROM public.order_transaction x WHERE x.id = transaction_id;

    IF retracted THEN
        PERFORM shop.reject(409);
    END IF;
    IF settled IS true THEN
        RETURN;
    END IF;
    IF settled IS NOT NULL THEN
        PERFORM shop.reject(409);
    END IF;

    INSERT INTO public.order_transaction (
        id, order_id, version, amount, raw_amount, currency_code, reference, reference_id
    )
    SELECT transaction_id, placed.id, placed.version,
           signed_amount, shop.raw(signed_amount), placed.currency_code, kind, settle.reference_id
    FROM public."order" AS placed
    WHERE placed.id = settle.order_id AND placed.deleted_at IS NULL
    ON CONFLICT (id) DO NOTHING;

    GET DIAGNOSTICS settled_rows = ROW_COUNT;
    IF settled_rows = 0 THEN
        -- Either the order is gone or another writer won the identity. Only a second read of the
        -- row separates the two; the losing writer returns on the winner's row instead of 404ing
        -- a settlement that did post, and the summary below stays single-owned either way.
        SELECT x.order_id = settle.order_id AND x.amount = signed_amount INTO settled
        FROM public.order_transaction x WHERE x.id = transaction_id AND x.deleted_at IS NULL;
        IF settled IS DISTINCT FROM true THEN
            PERFORM shop.reject(CASE WHEN settled IS NULL THEN 404 ELSE 409 END);
        END IF;
        RETURN;
    END IF;

    PERFORM shop.record_settlement(transaction_id);
    PERFORM shop.refresh_order_summary(settle.order_id);
    SELECT o.metadata->>'tenant' INTO STRICT tenant FROM public."order" o WHERE o.id = settle.order_id;
    PERFORM shop.place_order_record(tenant, settle.order_id, kind, 'confirmed', settle.reference_id);
    PERFORM shop.place_order_record(tenant, settle.order_id, 'settlement', 'confirmed', transaction_id);
END;
$$;
