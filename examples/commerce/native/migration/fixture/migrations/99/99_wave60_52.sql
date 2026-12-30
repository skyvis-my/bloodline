SET search_path = market, pg_catalog;

-- Wave 60 row 52: the Admin order change reads.
--
-- market.edits is the local order change and market.orders.items is the local line item list, so the
-- projections below restate what those writers already keep into the members the Admin API answers
-- with. Nothing here invents a value the record does not hold: a member the change has no column for
-- (an actor, a declined step, its metadata, per line versions) answers null, and only the states the
-- local flow really has are mapped onto the upstream status names.
--
-- Every function is SECURITY INVOKER over tables the calling role already reads, so it grants no new
-- reach. EXECUTE is deliberately left at its default: the application role is created after the
-- migrations run, so a grant here could not name it, and revoking from PUBLIC would take the reads
-- down with it.

-- A change or an order leaves as UTC wall time with an explicit zone, so a read answers the same
-- whatever the session zone happens to be.
CREATE FUNCTION market.order_utc(stamp timestamp with time zone) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN stamp IS NULL THEN NULL
        ELSE to_char(stamp AT TIME ZONE 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') END
$$;

-- The local change carries its payload on the action itself; an upstream action keeps it under
-- details. Both spellings lose a presented token, which is a credential and never a readable field.
CREATE FUNCTION market.strip_token(action jsonb) RETURNS jsonb
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN jsonb_typeof(action) <> 'object' THEN action
        WHEN jsonb_typeof(action -> 'details') = 'object' AND (action -> 'details') ? 'token'
            THEN jsonb_set(action - 'token', '{details}', (action -> 'details') - 'token')
        ELSE action - 'token' END
$$;

-- named picks the top level members a caller may see. nested names the one member whose children are
-- narrowed by subkeys; naming the whole member keeps it whole. A caller that named nothing at all is
-- refused by the handler, so an empty array here only ever means "nothing of this record". A nested
-- member that is a list narrows every entry it holds, because an action list is named member by member
-- just as an object is.
CREATE FUNCTION market.document_project(doc jsonb, named jsonb, nested text, subkeys jsonb)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE
        WHEN jsonb_typeof(doc) <> 'object' OR jsonb_typeof(named) <> 'array' THEN '{}'::jsonb
        ELSE COALESCE((SELECT jsonb_object_agg(f.key, CASE
                    WHEN nested IS NOT NULL AND f.key = nested
                        AND jsonb_typeof(f.value) = 'object'
                        AND jsonb_typeof(subkeys) = 'array' AND jsonb_array_length(subkeys) > 0
                        THEN (SELECT COALESCE(jsonb_object_agg(c.key, c.value), '{}'::jsonb)
                              FROM jsonb_each(f.value) c
                              WHERE c.key IN (SELECT j.v FROM jsonb_array_elements_text(subkeys) j (v)))
                    WHEN nested IS NOT NULL AND f.key = nested
                        AND jsonb_typeof(f.value) = 'array'
                        AND jsonb_typeof(subkeys) = 'array' AND jsonb_array_length(subkeys) > 0
                        THEN (SELECT COALESCE(jsonb_agg(market.document_project(
                                    entry.value, subkeys, NULL, '[]'::jsonb)
                                    ORDER BY entry.placed), '[]'::jsonb)
                              FROM jsonb_array_elements(f.value)
                                  WITH ORDINALITY entry (value, placed))
                    ELSE f.value END)
                FROM jsonb_each(doc) f
                WHERE f.key IN (SELECT k.v FROM jsonb_array_elements_text(named) k (v))), '{}'::jsonb)
    END
$$;

-- A quote member is an integer amount or nothing. Reading it as a number only when the stored text is
-- one keeps a hand written row out of the arithmetic instead of aborting the statement.
CREATE FUNCTION market.quote_amount(quote jsonb, field text) RETURNS bigint
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE WHEN jsonb_typeof(quote -> field) = 'number'
            AND (quote ->> field) COLLATE "C" ~ '^-?[0-9]{1,18}$'
        THEN (quote ->> field)::bigint END
$$;

-- The steps the local flow has, in the names the Admin API answers with. There is no declined step,
-- so nothing maps onto it and a filter on it simply matches no change.
CREATE FUNCTION market.order_change_state(status text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT CASE status
        WHEN 'proposed' THEN 'pending'
        WHEN 'requested' THEN 'requested'
        WHEN 'applying' THEN 'requested'
        WHEN 'applied' THEN 'confirmed'
        WHEN 'cancelled' THEN 'canceled'
        ELSE status END
$$;

-- One staged action of a change, in the members an order change action answers with. Ordering is the
-- position the writer appended it at, which is the order the change is applied in.
CREATE FUNCTION market.order_change_actions(change market.edits) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT COALESCE((SELECT jsonb_agg(step.doc ORDER BY step.since) FROM (
            SELECT placed.n AS since, jsonb_build_object(
                'id', placed.value ->> 'action_id',
                'order_id', change.order_id,
                'return_id', NULL,
                'claim_id', NULL,
                'exchange_id', NULL,
                'ordering', placed.n,
                'version', NULL,
                'reference', placed.value ->> 'type',
                'reference_id', COALESCE(placed.value ->> 'item_id', placed.value ->> 'method_id',
                    placed.value ->> 'shipping_option_id'),
                'action', CASE
                    WHEN placed.value -> 'removed' = 'true'::jsonb THEN
                        CASE WHEN placed.value ->> 'type' = 'item' THEN 'remove_item'
                             ELSE 'remove_ship' END
                    WHEN placed.value ->> 'type' = 'item' AND placed.value ? 'product_id' THEN 'add_item'
                    WHEN placed.value ->> 'type' = 'item' THEN 'edit_item'
                    WHEN placed.value ->> 'type' = 'ship' AND placed.value ? 'method_id' THEN 'add_ship'
                    ELSE 'edit_ship' END,
                'details', market.strip_token(placed.value - 'action_id' - 'type'),
                'amount', CASE WHEN jsonb_typeof(placed.value -> 'amount') = 'number'
                    THEN placed.value -> 'amount' END,
                'internal_note', placed.value ->> 'internal_note',
                'applied', change.status = 'applied',
                'applied_at', market.order_utc(change.applied_at),
                'created_at', market.order_utc(change.created_at),
                'updated_at', NULL,
                'deleted_at', NULL) AS doc
            FROM jsonb_array_elements(CASE WHEN jsonb_typeof(change.actions) = 'array'
                                         THEN change.actions ELSE '[]'::jsonb END)
                 WITH ORDINALITY placed(value, n)
            WHERE jsonb_typeof(placed.value) = 'object'
              AND placed.value ->> 'type' IN ('item', 'ship')
        ) step), '[]'::jsonb)
$$;

-- The change itself. requested_at, the actors, canceled_at and the timestamps a revision would carry
-- have no column in market.edits, so they answer null rather than a restated created_at.
CREATE FUNCTION market.order_change_record(change market.edits) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', change.id,
        'order_id', change.order_id,
        'return_id', NULL,
        'claim_id', NULL,
        'exchange_id', NULL,
        'version', change.version,
        'change_type', 'edit',
        'actions', market.order_change_actions(change),
        'description', change.note,
        'status', market.order_change_state(change.status),
        'internal_note', NULL,
        'created_by', NULL,
        'requested_by', NULL,
        'requested_at', NULL,
        'confirmed_by', NULL,
        'confirmed_at', market.order_utc(change.applied_at),
        'declined_by', NULL,
        'declined_reason', NULL,
        'metadata', NULL,
        'declined_at', NULL,
        'canceled_by', NULL,
        'canceled_at', NULL,
        'carry_over_promotions', false,
        'no_notification', false,
        'created_at', market.order_utc(change.created_at),
        'updated_at', NULL,
        'deleted_at', NULL)
$$;

-- A change leaves as its own record, narrowed to what the caller named. actions is the nested member,
-- so a caller may name the action members it wants without taking the whole payload with them.
CREATE FUNCTION market.order_change_document(change market.edits, named jsonb, subkeys jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT market.document_project(market.order_change_record(change), named, 'actions', subkeys)
$$;

-- The order document the Admin answers with, priced with the quote and the lines it is asked to show.
-- answered is the status the document speaks as: the stored one, or the one a change requests.
CREATE FUNCTION market.order_record(shown market.orders, items jsonb, quote jsonb, answered text)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', shown.id,
        'subject', shown.subject,
        'status', CASE WHEN shown.archived_at IS NOT NULL THEN 'archived'
                       WHEN shown.completed_at IS NOT NULL THEN 'completed'
                       ELSE answered END,
        'fulfillment_status', shown.status,
        'payment', shown.payment,
        'currency', shown.currency,
        'currency_code', shown.currency,
        'quote', quote,
        'items', items,
        'subtotal', market.quote_amount(quote, 'subtotal'),
        'discount_total', market.quote_amount(quote, 'discount'),
        'tax_total', market.quote_amount(quote, 'tax'),
        'shipping_total', market.quote_amount(quote, 'shipping'),
        'total', market.quote_amount(quote, 'total'),
        'email', shown.email,
        'locale', shown.locale,
        'shipping_address', shown.shipping_address,
        'billing_address', shown.billing_address,
        'metadata', shown.metadata,
        'archived_at', market.order_utc(shown.archived_at),
        'completed_at', market.order_utc(shown.completed_at),
        'updated_at', market.order_utc(shown.updated_at),
        'credit_lines', COALESCE((SELECT jsonb_agg(jsonb_build_object(
                    'id', line.id, 'amount', line.amount, 'reference', line.reference,
                    'reference_id', line.reference_id, 'metadata', line.metadata,
                    'created_at', market.order_utc(line.created_at))
                ORDER BY line.created_at, line.id)
                FROM market.order_credit_lines line
                WHERE line.tenant = shown.tenant AND line.order_id = shown.id), '[]'::jsonb))
$$;

-- The lines of an order, collapsed to one entry per line identity. A stored array carries one row per
-- line today; the collapse is written for the versioned rows a writer may add, so the entry keeps the
-- newest version's body and the span every version it passed through, as the route does.
CREATE FUNCTION market.order_items_document(order_id text, items jsonb, named jsonb, deep jsonb,
                                           take bigint, ids jsonb, goods jsonb, editions jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    WITH staged AS (
        SELECT COALESCE(placed.value ->> 'product_id', placed.value ->> 'id') AS good,
               placed.n AS since,
               CASE WHEN (placed.value ->> 'version') COLLATE "C" ~ '^[0-9]{1,9}$'
                    THEN (placed.value ->> 'version')::bigint ELSE 1 END AS edition,
               COALESCE(placed.value ->> 'id', placed.value ->> 'product_id') AS line_id,
               CASE WHEN jsonb_typeof(placed.value) = 'object' THEN placed.value ELSE '{}'::jsonb END
                    AS body
        FROM jsonb_array_elements(CASE WHEN jsonb_typeof(items) = 'array'
                                      THEN items ELSE '[]'::jsonb END)
             WITH ORDINALITY placed(value, n)
        WHERE placed.n <= take
          AND (jsonb_typeof(ids) <> 'array' OR jsonb_array_length(ids) = 0
               OR COALESCE(placed.value ->> 'id', placed.value ->> 'product_id') IN
                  (SELECT i.v FROM jsonb_array_elements_text(ids) i (v)))
          AND (jsonb_typeof(goods) <> 'array' OR jsonb_array_length(goods) = 0
               OR COALESCE(placed.value ->> 'product_id', placed.value ->> 'id') IN
                  (SELECT g.v FROM jsonb_array_elements_text(goods) g (v)))
          AND (jsonb_typeof(editions) <> 'array' OR jsonb_array_length(editions) = 0
               OR CASE WHEN (placed.value ->> 'version') COLLATE "C" ~ '^[0-9]{1,9}$'
                       THEN (placed.value ->> 'version')::bigint ELSE 1 END IN
                  (SELECT (e.v #>> '{}')::bigint FROM jsonb_array_elements(editions) e (v)
                   WHERE jsonb_typeof(e.v) = 'number'
                      OR (jsonb_typeof(e.v) = 'string'
                          AND (e.v #>> '{}') COLLATE "C" ~ '^[0-9]{1,9}$')))
    ), kept AS (
        SELECT min(s.since) AS since, s.good,
               min(s.edition) AS low, max(s.edition) AS high,
               (array_agg(s.line_id ORDER BY s.edition DESC, s.since ASC))[1] AS line_id,
               (array_agg(s.body ORDER BY s.edition DESC, s.since ASC))[1] AS body
        FROM staged s GROUP BY s.good
    )
    SELECT COALESCE((SELECT jsonb_agg(market.document_project(jsonb_build_object(
                    'id', k.line_id, 'order_id', order_id, 'item_id', k.good, 'version', k.high,
                    'item', k.body,
                    'history', jsonb_build_object('version',
                        jsonb_build_object('from', k.low, 'to', k.high))),
                    -- The route reads item_id and version to collapse the rows and then hangs the span
                    -- off them, so an entry answers all three even when the caller named none of them.
                    named || '["item_id","version","history"]'::jsonb, 'item', deep) ORDER BY k.since)
               FROM kept k), '[]'::jsonb)
$$;

-- What the order would look like if the change in flight were applied. The line merge, the totals and
-- the ceilings are the ones market.order_edit writes with, without its holds check, its stock move or
-- its applicability gate: a preview answers what the change means, not whether it is allowed yet.
--
-- The rate is the divergence a caller should know about. order_edit is priced with the store's
-- configured rate, which the read dispatch does not carry, so the preview takes the rate the order was
-- priced with instead: the region the cart carried, and failing that the rate the stored quote implies.
--
-- The route validates fields and version and then never hands either to the read, so a preview always
-- answers the whole document. There is nothing to project here.
CREATE FUNCTION market.order_preview(p_tenant text, p_order text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    shown market.orders%ROWTYPE;
    change market.edits%ROWTYPE;
    moved jsonb;
    asked text;
    takes boolean := false;
    base jsonb;
    work jsonb;
    merged jsonb;
    fresh jsonb;
    line jsonb;
    priced jsonb;
    subtotal numeric;
    net numeric;
    taxed numeric;
    shipped numeric;
    overall numeric;
    rate numeric;
BEGIN
    SELECT * INTO shown FROM market.orders WHERE tenant = p_tenant AND id = p_order;
    IF NOT FOUND THEN
        RETURN jsonb_build_object('outcome', 'missing');
    END IF;

    SELECT * INTO change FROM market.edits
        WHERE tenant = p_tenant AND order_id = p_order
          AND status IN ('proposed', 'requested', 'applying')
        ORDER BY created_at DESC, id DESC LIMIT 1;
    -- A transfer is a change too, and it is the one the order answers as when it is the newer of the
    -- two in flight. It stages no line or shipping step, so the stored totals stand and only the address
    -- the order answers as moves, and only when the request said to update it.
    SELECT to_jsonb(step) INTO moved FROM market.transfer_changes step
        WHERE step.tenant = p_tenant AND step.order_id = p_order AND step.status = 'requested'
        ORDER BY step.created_at DESC, step.id DESC LIMIT 1;
    IF moved IS NOT NULL AND (change.id IS NULL
        OR (moved ->> 'created_at')::timestamptz > change.created_at) THEN
        takes := true;
    END IF;
    IF takes THEN
        SELECT move.details ->> 'new_email' INTO asked FROM market.transfer_actions move
            WHERE move.tenant = p_tenant AND move.change_id = moved ->> 'id'
              AND move.action = 'TRANSFER_CUSTOMER'
            ORDER BY move.created_at, move.id LIMIT 1;
        RETURN jsonb_build_object('outcome', 'ok', 'order', market.order_record(shown, shown.items,
            shown.quote, shown.status)
            || jsonb_build_object(
                'email', CASE WHEN moved -> 'update_order_email' = 'true'::jsonb
                              AND asked IS NOT NULL
                              THEN asked ELSE shown.email END,
                'order_change', market.transfer_change_record(p_tenant, moved ->> 'id') - 'actions',
                'actions', market.transfer_change_actions(p_tenant, moved ->> 'id')));
    END IF;
    IF change.id IS NULL THEN
        RETURN jsonb_build_object('outcome', 'ok', 'order',
            market.order_record(shown, shown.items, shown.quote, shown.status));
    END IF;

    base := shown.items;
    work := change.actions;
    IF jsonb_typeof(base) <> 'array' OR jsonb_typeof(work) <> 'array' THEN
        RETURN jsonb_build_object('outcome', 'invalid');
    END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(base) a WHERE
            jsonb_typeof(a) <> 'object'
            OR jsonb_typeof(a -> 'quantity') <> 'number' OR a -> 'quantity' #>> '{}' !~ '^[0-9]{1,9}$'
            OR jsonb_typeof(a -> 'unit_price') <> 'number'
            OR a -> 'unit_price' #>> '{}' !~ '^[0-9]{1,9}$') THEN
        RETURN jsonb_build_object('outcome', 'invalid');
    END IF;
    IF shown.quote ->> 'discount' IS NULL OR jsonb_typeof(shown.quote -> 'discount') <> 'number'
       OR jsonb_typeof(shown.quote -> 'subtotal') <> 'number'
       OR shown.quote ->> 'shipping' IS NULL OR jsonb_typeof(shown.quote -> 'shipping') <> 'number' THEN
        RETURN jsonb_build_object('outcome', 'conflict');
    END IF;

    IF EXISTS (SELECT 1 FROM jsonb_array_elements(base) b
        WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(work) x
                WHERE x ->> 'type' = 'item'
                  AND x ->> 'item_id' = coalesce(b ->> 'product_id', b ->> 'id'))
          AND (SELECT count(*) FROM jsonb_array_elements(base) c
                WHERE coalesce(c ->> 'product_id', c ->> 'id')
                  = coalesce(b ->> 'product_id', b ->> 'id')) > 1) THEN
        RETURN jsonb_build_object('outcome', 'conflict');
    END IF;

    merged := COALESCE((SELECT jsonb_agg(kept.wrote ORDER BY kept.ord) FROM (
            SELECT n AS ord, CASE WHEN w.win IS NULL THEN a
                    WHEN w.gone THEN NULL
                    ELSE jsonb_set(jsonb_set(a, '{quantity}', coalesce(w.win -> 'quantity',
                            a -> 'quantity')),
                       '{unit_price}', coalesce(w.win -> 'unit_price', a -> 'unit_price')) END AS wrote
            FROM jsonb_array_elements(base) WITH ORDINALITY e(a, n)
            LEFT JOIN LATERAL (SELECT y AS win, (y -> 'removed') = 'true'::jsonb AS gone
                FROM jsonb_array_elements(work) WITH ORDINALITY q(y, m)
                WHERE y ->> 'type' = 'item'
                  AND y ->> 'item_id' = coalesce(a ->> 'product_id', a ->> 'id')
                ORDER BY m DESC LIMIT 1) w ON true
        ) kept WHERE kept.wrote IS NOT NULL), '[]');
    fresh := COALESCE((SELECT jsonb_agg(jsonb_build_object('product_id', x ->> 'product_id',
            'title', x ->> 'title', 'quantity', x -> 'quantity', 'unit_price', x -> 'unit_price',
            'action_id', x ->> 'action_id') ORDER BY n)
        FROM jsonb_array_elements(work) WITH ORDINALITY e(x, n)
        WHERE x ->> 'type' = 'item' AND x ? 'product_id'
          AND (x -> 'removed') IS DISTINCT FROM 'true'::jsonb), '[]');
    merged := merged || fresh;
    IF jsonb_array_length(merged) > 20 THEN
        RETURN jsonb_build_object('outcome', 'conflict');
    END IF;

    IF EXISTS (SELECT FROM jsonb_array_elements(merged) m WHERE
            jsonb_typeof(m) <> 'object'
            OR jsonb_typeof(m -> 'quantity') <> 'number'
            OR (m -> 'quantity') #>> '{}' !~ '^[0-9]{1,9}$'
            OR jsonb_typeof(m -> 'unit_price') <> 'number'
            OR (m -> 'unit_price') #>> '{}' !~ '^[0-9]{1,9}$') THEN
        RETURN jsonb_build_object('outcome', 'invalid');
    END IF;

    subtotal := 0;
    FOR line IN SELECT * FROM jsonb_array_elements(merged) LOOP
        IF (line ->> 'quantity')::bigint NOT BETWEEN 0 AND 99
           OR (line ->> 'unit_price')::bigint > 999999999 THEN
            RETURN jsonb_build_object('outcome', 'invalid');
        END IF;
        subtotal := subtotal + (line ->> 'unit_price')::numeric * (line ->> 'quantity')::bigint;
    END LOOP;

    SELECT COALESCE(SUM(CASE WHEN jsonb_typeof(x -> 'amount') = 'number'
                AND (x ->> 'amount') COLLATE "C" ~ '^-?[0-9]{1,15}$'
                THEN (x ->> 'amount')::numeric END), 0) INTO shipped
        FROM jsonb_array_elements(work) x
        WHERE x ->> 'type' = 'ship' AND (x -> 'removed') IS DISTINCT FROM 'true'::jsonb;

    net := subtotal - (shown.quote ->> 'discount')::numeric;
    IF net < 0 OR subtotal > 900000000000000000 OR shipped > 900000000000000000 THEN
        RETURN jsonb_build_object('outcome', 'conflict');
    END IF;
    IF NOT EXISTS (SELECT FROM jsonb_array_elements(work) a WHERE a ->> 'type' = 'ship') THEN
        shipped := (shown.quote ->> 'shipping')::numeric;
    END IF;

    rate := COALESCE(
        (SELECT r.tax_bps FROM market.carts c
            LEFT JOIN market.regions r ON r.tenant = c.tenant AND r.id = c.region_id
            WHERE c.tenant = p_tenant AND c.id = shown.id),
        CASE WHEN (shown.quote ->> 'subtotal')::numeric
                  - (shown.quote ->> 'discount')::numeric > 0
             THEN round(COALESCE(market.quote_amount(shown.quote, 'tax'), 0) * 10000
                  / ((shown.quote ->> 'subtotal')::numeric
                     - (shown.quote ->> 'discount')::numeric))
             ELSE 0 END,
        0);
    IF rate < 0 OR rate > 10000 THEN
        RETURN jsonb_build_object('outcome', 'conflict');
    END IF;

    taxed := floor((net * rate + 5000) / 10000);
    overall := net + shipped + taxed;
    IF overall > 900000000000000000 THEN
        RETURN jsonb_build_object('outcome', 'conflict');
    END IF;
    priced := jsonb_build_object('subtotal', subtotal::bigint,
        'discount', (shown.quote ->> 'discount')::numeric::bigint, 'tax', taxed::bigint,
        'shipping', shipped::bigint, 'total', overall::bigint, 'currency', shown.currency);

    -- The order carries the change it is being revised by as a relation, and the staged actions beside
    -- it with any presented token removed. The relation answers without its own copy of the actions.
    RETURN jsonb_build_object('outcome', 'ok', 'order', market.order_record(shown, merged, priced,
        change.requested)
        || jsonb_build_object('order_change', market.order_change_record(change) - 'actions',
                              'actions', market.order_change_actions(change)));
END $$;

-- The transfer tables arrive with a later file in this wave, so the three reads below are plpgsql: a
-- SQL function body is parsed when it is created and would refuse tables that do not exist yet. The
-- members answer exactly what market.transfer_changes and market.transfer_actions hold, and the change
-- has no column for a version, a metadata document or a canceling actor, so those answer null.
CREATE FUNCTION market.transfer_change_actions(p_tenant text, p_change text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    found jsonb;
BEGIN
    SELECT COALESCE((SELECT jsonb_agg(jsonb_build_object(
                'id', move.id, 'order_id', move.order_id,
                'return_id', NULL, 'claim_id', NULL, 'exchange_id', NULL,
                'ordering', NULL, 'version', move.version,
                'reference', move.reference, 'reference_id', move.reference_id,
                'action', move.action, 'details', market.strip_token(move.details),
                'amount', NULL, 'internal_note', NULL,
                'applied', move.applied_at IS NOT NULL,
                'applied_at', market.order_utc(move.applied_at),
                'created_at', market.order_utc(move.created_at),
                'updated_at', NULL, 'deleted_at', NULL) ORDER BY move.created_at, move.id)
            FROM market.transfer_actions move
            WHERE move.tenant = p_tenant AND move.change_id = p_change), '[]'::jsonb)
        INTO found;
    RETURN found;
END $$;

CREATE FUNCTION market.transfer_change_record(p_tenant text, p_change text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    found jsonb;
BEGIN
    SELECT jsonb_build_object(
        'id', step.id, 'order_id', step.order_id,
        'return_id', NULL, 'claim_id', NULL, 'exchange_id', NULL,
        'version', NULL, 'change_type', step.change_type,
        'actions', market.transfer_change_actions(p_tenant, step.id),
        'description', NULLIF(step.description, ''),
        -- The stored step is cancelled with two l's; the API answers one, as it does for an edit.
        'status', market.order_change_state(step.status),
        'internal_note', NULLIF(step.internal_note, ''),
        'created_by', step.created_by,
        'requested_by', step.requested_by, 'requested_at', NULL,
        'confirmed_by', step.confirmed_by, 'confirmed_at', market.order_utc(step.confirmed_at),
        'declined_by', step.declined_by, 'declined_reason', NULL,
        'declined_at', market.order_utc(step.declined_at),
        'canceled_by', NULL, 'canceled_at', market.order_utc(step.cancelled_at),
        'metadata', NULL, 'updated_at', NULL, 'deleted_at', NULL,
        'created_at', market.order_utc(step.created_at),
        'carry_over_promotions', false, 'no_notification', false)
        INTO found FROM market.transfer_changes step
        WHERE step.tenant = p_tenant AND step.id = p_change;
    RETURN found;
END $$;

-- One transfer change, projected. The caller picks the rows, because a change trail answers for every
-- step the order has been through, not only the one still in flight.
CREATE FUNCTION market.transfer_change_document(p_tenant text, p_change text, named jsonb,
                                              subkeys jsonb)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT market.document_project(market.transfer_change_record(p_tenant, p_change),
        named, 'actions', subkeys)
$$;
