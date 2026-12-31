-- Check durable effects after the restart, independently of the HTTP replay marker.
-- Every claim is scoped to one request key or one order, so the number of automatic
-- retries, their timing and the injected faults change nothing: a keyed retry either
-- recovers the effect its key committed or leaves no receipt, journal entry or row.
\set ON_ERROR_STOP on
BEGIN READ ONLY;

DO $$
BEGIN
    -- One ledger identity per committed receipt, kept through archival, and one history
    -- row per key. A retry reads command_history and needs that single row to recognise
    -- its own effect; a retired key must not have gained a second receipt.
    IF EXISTS (
        SELECT FROM critical.commands c
        LEFT JOIN critical.receipt_keys k ON k.command_id = c.command_id
        WHERE k.command_id IS NULL
           OR (k.tenant, k.subject, k.operation, k.request_key)
              IS DISTINCT FROM (c.tenant, c.subject, c.operation, c.request_key)
    ) OR EXISTS (
        SELECT FROM critical.receipt_keys k
        LEFT JOIN critical.commands c ON c.command_id = k.command_id
        LEFT JOIN critical.receipt_archive a ON a.command_id = k.command_id
        WHERE c.command_id IS NULL AND a.command_id IS NULL
    ) OR EXISTS (
        SELECT FROM critical.receipt_keys k
        WHERE (k.archived_at IS NOT NULL) <> NOT EXISTS (
            SELECT 1 FROM critical.commands c WHERE c.command_id = k.command_id)
    ) OR EXISTS (
        SELECT FROM critical.receipt_archive a
        JOIN critical.receipt_keys k ON k.command_id = a.command_id
        WHERE k.archived_at IS DISTINCT FROM a.archived_at
           OR (a.tenant, a.subject, a.operation, a.request_key)
              IS DISTINCT FROM (k.tenant, k.subject, k.operation, k.request_key)
    ) OR EXISTS (
        SELECT FROM critical.commands c JOIN critical.receipt_archive a
            ON (a.tenant, a.subject, a.operation, a.request_key) =
               (c.tenant, c.subject, c.operation, c.request_key)
    ) OR EXISTS (
        SELECT FROM critical.command_history
        GROUP BY tenant, subject, operation, request_key HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION 'Keyed receipts lost, duplicated or retired their ledger identity';
    END IF;

    IF NOT EXISTS (SELECT FROM critical.commands WHERE operation = 'checkout')
       OR EXISTS (
        SELECT FROM critical.commands c
        LEFT JOIN public.order_cart link ON link.cart_id = c.resource AND link.deleted_at IS NULL
        WHERE c.operation = 'checkout'
        GROUP BY c.tenant, c.resource
        HAVING count(DISTINCT c.command_id) <> 1 OR count(link.order_id) <> 1
    ) THEN
        RAISE EXCEPTION 'Each checked-out cart must have one receipt and one order';
    END IF;

END $$;

DO $$
BEGIN
    -- Critical files a receipt only for a payload that fingerprints, a usable expected
    -- version and a shaped identity, and critical.commands checks none of that itself.
    IF EXISTS (
        SELECT FROM critical.commands
        WHERE btrim(resource) = '' OR expected < 0 OR octet_length(semantic) <> 32
           OR semantic_version NOT IN (0, 1)
           OR (tenant COLLATE "C") !~ '^[a-zA-Z0-9._:@~-]{1,96}$'
           OR (subject COLLATE "C") !~ '^[a-zA-Z0-9._:@~-]{1,150}$'
           OR (request_key COLLATE "C") !~ '^[A-Za-z0-9._-]{1,128}$'
    ) THEN
        RAISE EXCEPTION 'A receipt was filed outside the identity, version or fingerprint shape';
    END IF;

    -- A retry reconciles the resource it names against the stored one, so a receipt must
    -- spell what the reconciler accepts: a cart id for checkout, a canonical path otherwise.
    IF EXISTS (
        SELECT FROM critical.commands WHERE operation = 'checkout'
          AND (resource COLLATE "C") !~ '^[A-Za-z0-9._-]{1,128}$'
    ) OR EXISTS (
        SELECT FROM critical.commands WHERE operation <> 'checkout'
          AND (octet_length(resource) > 512 OR LEFT(resource, 1) <> '/'
               OR resource LIKE '%/' OR resource LIKE '%//%'
               OR resource ~ '[[:cntrl:] ?#\\]' OR resource ~ '(^|/)\.\.?(/|$)')
    ) THEN
        RAISE EXCEPTION 'A receipt names a resource its own retry cannot reconcile';
    END IF;
END $$;

DO $$
BEGIN
    -- PlaceOrder records one effect per step and provider reference, so an automatic retry
    -- that reaches a checked-out cart is absorbed instead of advancing the timeline. Checkout
    -- starts the execution in the same transaction, so a receipt without one is a divergence.
    IF EXISTS (
        SELECT FROM critical.commands c
        LEFT JOIN place_order.execution e ON e.tenant = c.tenant AND e.cart_id = c.resource
        WHERE c.operation = 'checkout'
          AND (e.id IS NULL
               OR e.actor <> c.subject
               OR e.revision IS DISTINCT FROM (SELECT count(*) FROM place_order.transition x
                                               WHERE x.execution_id = e.id)
               OR e.revision IS DISTINCT FROM (SELECT max(x.revision) FROM place_order.transition x
                                               WHERE x.execution_id = e.id)
               OR EXISTS (SELECT FROM place_order.transition x
                          WHERE x.execution_id = e.id
                          GROUP BY x.step, x.effect_id
                          HAVING count(*) FILTER (WHERE x.outcome IN ('confirmed','failed')) > 1))
    ) THEN
        RAISE EXCEPTION 'PlaceOrder history diverged from the committed keyed checkout';
    END IF;

    IF EXISTS (
        SELECT FROM public."order" o
        JOIN place_order.execution e ON e.cart_id = o.id
        WHERE o.metadata ? 'checkout_inventory'
          AND NOT EXISTS (SELECT FROM place_order.transition x
                          WHERE x.execution_id = e.id AND x.step = 'order'
                            AND x.outcome = 'confirmed' AND x.effect_id = o.id)
    ) OR EXISTS (
        SELECT FROM public.order_summary s
        WHERE s.deleted_at IS NULL AND s.order_id LIKE 'cart\_%' ESCAPE '\'
          AND NOT EXISTS (SELECT FROM public."order" o
                          WHERE o.id = s.order_id AND o.deleted_at IS NULL)
    ) THEN
        RAISE EXCEPTION 'A checked-out order lost its single placement effect or summary owner';
    END IF;
END $$;

DO $$
BEGIN
    -- One settled provider reference per order, and the timeline only confirms money that is
    -- still booked. A retried capture that billed twice or a settled effect whose transaction
    -- disappeared both break here rather than in the reply the caller saw.
    IF EXISTS (
        SELECT FROM public.order_transaction tx
        JOIN place_order.execution e ON e.cart_id = tx.order_id
        WHERE tx.deleted_at IS NULL AND tx.reference_id IS NOT NULL
        GROUP BY tx.order_id, tx.reference, tx.reference_id
        HAVING count(*) > 1
    ) OR EXISTS (
        SELECT FROM place_order.transition x
        JOIN place_order.execution e ON e.id = x.execution_id
        WHERE x.step = 'settlement' AND x.outcome = 'confirmed'
          AND NOT EXISTS (SELECT FROM public.order_transaction tx
                          WHERE tx.id = x.effect_id AND tx.order_id = e.cart_id AND tx.deleted_at IS NULL)
    ) OR EXISTS (
        SELECT FROM public.order_transaction tx
        JOIN place_order.execution e ON e.cart_id = tx.order_id
        WHERE tx.deleted_at IS NULL AND e.state <> 'compensating'
          AND NOT EXISTS (SELECT FROM place_order.transition x
                          WHERE x.execution_id = e.id AND x.step = 'settlement'
                            AND x.outcome = 'confirmed' AND x.effect_id = tx.id)
    ) THEN
        RAISE EXCEPTION 'Settled effects and PlaceOrder history disagree about money';
    END IF;
END $$;

DO $$
BEGIN
    -- The stored reply is what a retry receives, so it stays the first applied reply: bound
    -- to its own receipt and naming a row the same caller still owns.
    IF EXISTS (
        SELECT FROM critical.responses r
        JOIN critical.commands c USING (tenant, subject, operation, request_key)
        WHERE r.resource <> c.resource OR r.recorded_at < c.recorded_at
    ) THEN
        RAISE EXCEPTION 'Stored replay response disagrees with its receipt';
    END IF;

    BEGIN
        IF EXISTS (
            SELECT FROM critical.responses r
            WHERE r.body <> '' AND NOT critical.unique_fields(r.body::json)
        ) THEN
            RAISE EXCEPTION 'Stored replay response is not JSON with unique keys';
        END IF;
        IF EXISTS (
            SELECT FROM critical.responses r
            WHERE r.resource = '/store/carts' AND NOT EXISTS (
                SELECT FROM public.cart k
                WHERE k.id = r.body::jsonb #>> '{cart,id}'
                  AND k.metadata @> jsonb_build_object('tenant', r.tenant, 'subject', r.subject)
            )
        ) THEN
            RAISE EXCEPTION 'Stored cart response must identify a cart owned by the caller';
        END IF;
    EXCEPTION WHEN SQLSTATE '22P02' THEN
        RAISE EXCEPTION 'Stored replay response is not JSON';
    END;
END $$;

COMMIT;
