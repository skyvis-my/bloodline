-- The refund command reads the reason handle it is given and the order edits that hold the money it
-- is about to move, so the shop role needs a read path on both.
GRANT SELECT ON public.refund_reason TO shop;
GRANT SELECT (order_id, status, change_type, deleted_at) ON public.order_change TO shop;

CREATE FUNCTION shop.record_refund(order_id text, collected public.payment_collection, saved public.refund) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    refunded numeric := coalesce(collected.refunded_amount, 0) + saved.amount;
BEGIN
    UPDATE public.payment_collection
    SET refunded_amount = refunded, raw_refunded_amount = shop.raw(refunded), updated_at = now()
    WHERE id = collected.id;

    PERFORM shop.settle(order_id, 'refund', saved.id, saved.amount);
END;
$$;

-- A refund that stopped between the provider call and the order bookkeeping leaves the money gone and
-- the order unaware of it. The next refund on the same payment finishes that earlier job first, at the
-- earlier refund's own amount, so the two postings never share a row and neither is counted twice.
CREATE FUNCTION shop.finish_refund_bookkeeping(order_id text, payment_id text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    collected public.payment_collection;
    earlier public.refund;
BEGIN
    FOR earlier IN
        SELECT r.* FROM public.refund r
        WHERE r.payment_id = finish_refund_bookkeeping.payment_id AND r.deleted_at IS NULL
            -- Only a refund the provider already confirmed may be finished here; a refund still
            -- waiting on the provider has posted no money and its own settlement will book it.
            AND r.status = 'succeeded'
            AND NOT EXISTS (SELECT FROM public.order_transaction tx
                WHERE tx.id = 'ordtrx_refund_' || r.id AND tx.deleted_at IS NULL)
        ORDER BY r.created_at, r.id
    LOOP
        -- The running refunded total is read again each pass, because record_refund adds one refund
        -- onto the collection it is handed and a stale row would credit every finished refund twice.
        SELECT c.* INTO STRICT collected FROM public.payment_collection c
        JOIN public.payment p ON p.payment_collection_id = c.id AND p.id = earlier.payment_id
            AND p.deleted_at IS NULL
        WHERE c.deleted_at IS NULL
        FOR UPDATE OF c;
        PERFORM shop.record_refund(order_id, collected, earlier);
    END LOOP;
END;
$$;

CREATE FUNCTION shop.refund(t text, who text, rid text, body jsonb, OUT document jsonb, OUT pending boolean)
LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    ordered public."order";
    collected public.payment_collection;
    payment_id text;
    provider text;
    reason text := body->>'reason';
    note text := body->>'note';
    reason_id text := body->>'refund_reason_id';
    request_key text := body->>'idempotency_key';
    cause text;
    refund_amount numeric;
    session_left numeric;
    order_left numeric;
    saved public.refund;
    replayed public.refund;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    -- The console names its cause three ways and may replay the write under a key, so all five members
    -- land here. A reason and a note are the same cause named twice, and a key that cannot name one
    -- intent - empty, spaced, or longer than a replay key - is refused before anything is read.
    IF body - ARRAY['amount', 'reason', 'note', 'refund_reason_id', 'idempotency_key'] <> '{}'
        OR (body ? 'reason' AND body ? 'note')
        OR (body ? 'reason' AND (jsonb_typeof(body->'reason') IS DISTINCT FROM 'string'
            OR octet_length(reason) > 512 OR btrim(reason) = ''
            OR btrim(reason) COLLATE "C" ~ '[[:cntrl:]]'))
        OR (body ? 'note' AND (jsonb_typeof(body->'note') IS DISTINCT FROM 'string'
            OR octet_length(note) > 512 OR btrim(note) = ''
            OR btrim(note) COLLATE "C" ~ '[[:cntrl:]]'))
        OR (body ? 'refund_reason_id' AND (jsonb_typeof(body->'refund_reason_id') IS DISTINCT FROM 'string'
            OR reason_id COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'))
        OR (body ? 'idempotency_key' AND (jsonb_typeof(body->'idempotency_key') IS DISTINCT FROM 'string'
            OR request_key COLLATE "C" !~ '^[A-Za-z0-9._-]{1,128}$')) THEN
        PERFORM shop.reject(400);
    END IF;
    -- A handle the shop has never issued cannot name a cause, and a refund must not file money under a
    -- reason the reason list will not resolve later.
    IF reason_id IS NOT NULL AND NOT EXISTS (SELECT FROM public.refund_reason rr
        WHERE rr.id = reason_id AND rr.deleted_at IS NULL) THEN
        PERFORM shop.reject(400);
    END IF;
    cause := CASE WHEN body ? 'note' THEN btrim(note) WHEN body ? 'reason' THEN btrim(reason) END;
    IF body ? 'amount' THEN
        IF jsonb_typeof(body->'amount') IS DISTINCT FROM 'number'
            OR body->>'amount' !~ '^[1-9][0-9]{0,18}$' THEN
            PERFORM shop.reject(400);
        END IF;
        refund_amount := (body->>'amount')::numeric;
        IF refund_amount > 9223372036854775807 THEN PERFORM shop.reject(400); END IF;
        refund_amount := trim_scale(refund_amount / 100);
    END IF;

    -- Capture and refund serialize on the order before locking a collection.
    SELECT o.* INTO ordered
    FROM public.payment_session s
    JOIN public.payment_collection c ON c.id = s.payment_collection_id
        AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
    JOIN public.order_payment_collection link ON link.payment_collection_id = c.id
        AND link.order_id = c.metadata->>'cart_id' AND link.deleted_at IS NULL
    JOIN public."order" o ON o.id = link.order_id AND o.deleted_at IS NULL
        AND o.metadata->>'tenant' = t AND o.currency_code = c.currency_code
    WHERE s.id = rid AND s.deleted_at IS NULL AND s.currency_code = c.currency_code
    FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT c.* INTO collected
    FROM public.payment_session s
    JOIN public.payment_collection c ON c.id = s.payment_collection_id
        AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
        AND c.metadata->>'cart_id' = ordered.id
    JOIN public.order_payment_collection link ON link.payment_collection_id = c.id
        AND link.order_id = ordered.id AND link.deleted_at IS NULL
    WHERE s.id = rid AND s.deleted_at IS NULL AND s.currency_code = c.currency_code
        AND c.currency_code = ordered.currency_code
    FOR UPDATE OF c;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    SELECT p.id, p.provider_id, coalesce(captured.amount, 0) - coalesce(refunded.amount, 0)
        INTO payment_id, provider, session_left
    FROM public.payment p
    CROSS JOIN LATERAL (
        SELECT sum(c.amount) AS amount FROM public.capture c
        WHERE c.payment_id = p.id AND c.deleted_at IS NULL
    ) captured
    CROSS JOIN LATERAL (
        SELECT coalesce(sum(r.amount), 0) AS amount FROM public.refund r
        WHERE r.payment_id = p.id AND r.deleted_at IS NULL AND r.status IN ('pending', 'succeeded')
    ) refunded
    WHERE p.payment_session_id = rid AND p.payment_collection_id = collected.id
        AND p.currency_code = collected.currency_code AND p.deleted_at IS NULL
        -- A partial capture is refundable, so the ceiling is the live capture sum rather than the
        -- payment's completion stamp, which stays empty until the authorization is fully captured.
        AND p.canceled_at IS NULL AND captured.amount > 0;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    -- coalesce keeps order_left comparable when no collection of the order reports a captured total;
    SELECT least((ordered.metadata->'quote'->>'total')::numeric / 100, coalesce(sum(c.captured_amount), 0))
        - coalesce(sum(c.refunded_amount), 0) INTO order_left
    FROM public.order_payment_collection link
    JOIN public.payment_collection c ON c.id = link.payment_collection_id AND c.deleted_at IS NULL
        AND c.metadata->>'tenant' = t AND c.metadata->>'cart_id' = ordered.id
        AND c.currency_code = ordered.currency_code
    WHERE link.order_id = ordered.id AND link.deleted_at IS NULL;

    -- An order edit that is still open is reshaping the same money, so the refund is refused before it
    -- reaches a provider or files a row. Only order edits hold a refund: a return, a claim or an
    -- exchange is itself settled by giving money back.
    IF EXISTS (SELECT FROM public.order_change c WHERE c.order_id = ordered.id
        AND c.deleted_at IS NULL AND c.status IN ('pending', 'requested')
        AND c.change_type IN ('bloodline_edit', 'draft_order_edit')) THEN
        PERFORM shop.reject(400);
    END IF;

    -- One key stands for one intent. A replay answers from the refund it already filed and moves no
    -- money: no second row, no second provider call, no second posting. A body that asks for different
    -- money under a key already spent is a client bug, so it is refused rather than refunded twice.
    IF request_key IS NOT NULL THEN
        SELECT r.* INTO replayed FROM public.refund r
        WHERE r.payment_id = payment_id AND r.deleted_at IS NULL AND r.idempotency_key = request_key
        ORDER BY r.created_at, r.id
        LIMIT 1
        FOR UPDATE OF r;
        IF FOUND THEN
            IF refund_amount IS NOT NULL AND refund_amount <> replayed.amount THEN
                PERFORM shop.reject(400);
            END IF;
            -- A first attempt that died after the provider call left the money gone and the order
            -- unaware: the retry finishes that bookkeeping instead of reporting the refund as done.
            IF replayed.status = 'succeeded' AND NOT EXISTS (SELECT FROM public.order_transaction tx
                WHERE tx.id = 'ordtrx_refund_' || replayed.id AND tx.deleted_at IS NULL) THEN
                PERFORM shop.record_refund(ordered.id, collected, replayed);
            END IF;
            saved := replayed;
        END IF;
    END IF;

    IF saved.id IS NULL THEN
        refund_amount := coalesce(refund_amount, session_left);
        IF ordered.metadata->>'status' = 'cancelled' OR ordered.canceled_at IS NOT NULL
            OR ordered.metadata->'quote'->>'total' IS NULL OR refund_amount <= 0
            OR refund_amount > session_left OR refund_amount > order_left
            OR refund_amount > coalesce(collected.captured_amount, 0) - coalesce(collected.refunded_amount, 0) THEN
            PERFORM shop.reject(409);
        END IF;

        -- Money this payment is already owed back but has never posted is finished at its own amount
        -- before the new refund books, so an interrupted attempt is never carried or merged into this one.
        PERFORM shop.finish_refund_bookkeeping(ordered.id, payment_id);

        INSERT INTO public.refund AS r (id, payment_id, amount, raw_amount, status, note, created_by,
            refund_reason_id, idempotency_key)
        VALUES (shop.uid('refund_'), payment_id, refund_amount, shop.raw(refund_amount),
            CASE WHEN provider = 'pp_external' THEN 'pending' ELSE 'succeeded' END, cause, who,
            reason_id, request_key)
        RETURNING * INTO saved;

        IF provider = 'pp_external' THEN
            PERFORM provider_payment.enqueue('refund', saved.id, t, who, ordered.id, collected.id,
                rid, refund_amount);
        ELSE
            PERFORM shop.record_refund(ordered.id, collected, saved);
        END IF;
    END IF;
    pending := saved.status = 'pending';
    document := jsonb_build_object('refund', jsonb_build_object('id', saved.id, 'order_id', ordered.id,
        'amount', trim_scale(saved.amount * 100), 'currency', collected.currency_code,
        'reason', saved.note, 'created_at', saved.created_at) ||
        CASE WHEN provider = 'pp_external' THEN jsonb_build_object('status', saved.status) ELSE '{}'::jsonb END);
END;
$$;
