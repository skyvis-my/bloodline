
SET search_path = market, pg_catalog;

ALTER TABLE market.edits
    ADD COLUMN version bigint NOT NULL DEFAULT 1 CHECK (version > 0),
    ADD COLUMN actions jsonb NOT NULL DEFAULT '[]';

DO $$
DECLARE
    shape record;
BEGIN
    FOR shape IN
        SELECT con.conname AS conname FROM pg_catalog.pg_constraint con
        JOIN pg_catalog.pg_class rel ON rel.oid = con.conrelid
        JOIN pg_catalog.pg_namespace nsp ON nsp.oid = con.connamespace
        WHERE nsp.nspname = 'market' AND rel.relname = 'edits' AND con.contype = 'c'
          AND (pg_catalog.pg_get_constraintdef(con.oid) LIKE '%status%'
               OR pg_catalog.pg_get_constraintdef(con.oid) LIKE '%applied_at%')
    LOOP
        EXECUTE format('ALTER TABLE market.edits DROP CONSTRAINT %I', shape.conname);
    END LOOP;
END $$;

ALTER TABLE market.edits
    ADD CHECK (status IN ('proposed', 'requested', 'applying', 'applied', 'cancelled')),
    ADD CHECK ((status = 'applied') = (applied_at IS NOT NULL)),
    ADD CHECK (jsonb_typeof(actions) = 'array' AND jsonb_array_length(actions) <= 20);

CREATE FUNCTION market.order_edit(t text, edit text, op text, target text, data jsonb,
                                  expected bigint, rate bigint, state text)
RETURNS text LANGUAGE plpgsql AS $$
DECLARE
    d market.edits%ROWTYPE;
    o market.orders%ROWTYPE;
    work jsonb;
    batch jsonb;
    line jsonb;
    patch jsonb;
    stamp text;
    pos integer;
    price bigint;
    title text;
    product text;
    fee bigint;
    base jsonb;
    staged jsonb;
    fresh jsonb;
    merged jsonb;
    subtotal numeric;
    net numeric;
    tax numeric;
    shipped numeric;
    total numeric;
    allowed text[];
    moved record;
BEGIN
    SELECT * INTO d FROM market.edits WHERE tenant = t AND id = edit FOR UPDATE;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    IF expected < 1 OR d.version <> expected THEN RETURN 'stale'; END IF;
    IF rate < 0 OR rate > 10000 THEN RETURN 'invalid'; END IF;
    IF jsonb_typeof(data) <> 'object' THEN RETURN 'invalid'; END IF;

    IF op = 'cancel' THEN
        IF data <> '{}' OR d.status <> state THEN RETURN 'conflict'; END IF;
        UPDATE market.edits SET actions = '[]' WHERE tenant = t AND id = edit;
        RETURN 'ok';
    ELSIF op = 'apply' THEN
        IF data <> '{}' OR d.status <> state THEN RETURN 'conflict'; END IF;
        SELECT * INTO o FROM market.orders WHERE tenant = t AND id = d.order_id FOR UPDATE;
        IF NOT FOUND THEN RETURN 'missing'; END IF;
        work := d.actions;
        IF EXISTS (SELECT FROM jsonb_array_elements(o.items) a WHERE
                   jsonb_typeof(a->'quantity') <> 'number' OR a->'quantity' #>> '{}' !~ '^[0-9]{1,9}$'
                   OR jsonb_typeof(a->'unit_price') <> 'number'
                   OR a->'unit_price' #>> '{}' !~ '^[0-9]{1,9}$')
        THEN RETURN 'invalid'; END IF;
        IF (o.quote->>'discount') IS NULL OR jsonb_typeof(o.quote->'discount') <> 'number'
           OR jsonb_typeof(o.quote->'subtotal') <> 'number'
           OR jsonb_typeof(o.quote->'shipping') IS NULL OR jsonb_typeof(o.quote->'shipping') <> 'number'
        THEN RETURN 'conflict'; END IF;

        IF o.status<>'placed' OR o.payment<>'pending' OR d.requested='cancelled' THEN RETURN 'conflict'; END IF;
        base := o.items;
        IF EXISTS (SELECT 1 FROM jsonb_array_elements(base) b
            WHERE EXISTS (SELECT 1 FROM jsonb_array_elements(work) x
                    WHERE x->>'type' = 'item'
                      AND x->>'item_id' = coalesce(b->>'product_id', b->>'id'))
              AND (SELECT count(*) FROM jsonb_array_elements(base) c
                    WHERE coalesce(c->>'product_id', c->>'id')
                      = coalesce(b->>'product_id', b->>'id')) > 1)
        THEN RETURN 'conflict'; END IF;
        merged := COALESCE((SELECT jsonb_agg(kept.wrote ORDER BY kept.ord) FROM (
                SELECT n AS ord, CASE WHEN w.win IS NULL THEN a
                        WHEN w.gone THEN NULL
                        ELSE jsonb_set(jsonb_set(a, '{quantity}', coalesce(w.win->'quantity', a->'quantity')),
                                       '{unit_price}', coalesce(w.win->'unit_price', a->'unit_price')) END AS wrote
                FROM jsonb_array_elements(base) WITH ORDINALITY e(a, n)
                LEFT JOIN LATERAL (SELECT y AS win, (y->>'removed')::boolean IS true AS gone
                    FROM jsonb_array_elements(work) WITH ORDINALITY q(y, m)
                    WHERE y->>'type' = 'item'
                      AND y->>'item_id' = coalesce(a->>'product_id', a->>'id')
                    ORDER BY m DESC LIMIT 1) w ON true
            ) kept WHERE kept.wrote IS NOT NULL), '[]');
        fresh := COALESCE((SELECT jsonb_agg(jsonb_build_object('product_id', x->>'product_id',
                'title', x->>'title', 'quantity', x->'quantity', 'unit_price', x->'unit_price',
                'action_id', x->>'action_id') ORDER BY n)
            FROM jsonb_array_elements(work) WITH ORDINALITY e(x, n)
            WHERE x->>'type' = 'item' AND x ? 'product_id'
              AND (x->>'removed')::boolean IS DISTINCT FROM true), '[]');
        merged := merged || fresh;
        IF jsonb_array_length(merged) > 20 THEN RETURN 'conflict'; END IF;

        subtotal := 0;
        FOR patch IN SELECT * FROM jsonb_array_elements(merged) LOOP
            IF (patch->>'quantity')::bigint NOT BETWEEN 0 AND 99
               OR (patch->>'unit_price')::bigint > 999999999
            THEN RETURN 'invalid'; END IF;
            subtotal := subtotal + (patch->>'unit_price')::numeric * (patch->>'quantity')::bigint;
        END LOOP;

        IF EXISTS (SELECT FROM jsonb_array_elements(base) b
            WHERE EXISTS (SELECT FROM market.checkout_holds h
                WHERE h.tenant=t AND h.cart_id=o.id AND h.line_id=b->>'id')
            AND NOT EXISTS (SELECT FROM jsonb_array_elements(merged) m
                WHERE m->>'id'=b->>'id' AND m->'quantity'=b->'quantity'))
        THEN RETURN 'conflict'; END IF;

        SELECT coalesce(sum((x->>'amount')::numeric), 0) INTO shipped
            FROM jsonb_array_elements(work) x
            WHERE x->>'type' = 'ship' AND (x->>'removed')::boolean IS DISTINCT FROM true;
        net := subtotal - (o.quote->>'discount')::numeric;
        IF net < 0 OR subtotal > 900000000000000000 OR shipped > 900000000000000000 THEN RETURN 'conflict'; END IF;
        IF NOT EXISTS (SELECT FROM jsonb_array_elements(work) a WHERE a->>'type'='ship') THEN
            shipped := (o.quote->>'shipping')::numeric;
        END IF;
        tax := floor((net * rate + 5000) / 10000);
        total := net + shipped + tax;
        IF total > 900000000000000000 THEN RETURN 'conflict'; END IF;

        FOR moved IN
            SELECT counted.good, sum(counted.keep) - sum(counted.sold) AS move FROM (
                SELECT coalesce(a->>'product_id', a->>'id') AS good,
                       CASE WHEN EXISTS (SELECT 1 FROM market.checkout_holds h
                               WHERE h.tenant = t AND h.cart_id = o.id AND h.line_id = a->>'id')
                       THEN 0 ELSE (a->>'quantity')::bigint END AS keep, 0 AS sold
                  FROM jsonb_array_elements(merged) a
                UNION ALL
                SELECT coalesce(a->>'product_id', a->>'id'), 0,
                       CASE WHEN EXISTS (SELECT 1 FROM market.checkout_holds h
                               WHERE h.tenant = t AND h.cart_id = o.id AND h.line_id = a->>'id')
                       THEN 0 ELSE (a->>'quantity')::bigint END
                  FROM jsonb_array_elements(base) a
            ) counted GROUP BY counted.good ORDER BY counted.good
        LOOP
            IF moved.move = 0 THEN CONTINUE; END IF;
            product := moved.good;
            UPDATE market.products SET stock = stock - moved.move::bigint
                WHERE tenant = t AND id = product AND manage_inventory AND stock >= moved.move::bigint;
            IF NOT FOUND THEN
                PERFORM 1 FROM market.products WHERE tenant = t AND id = product AND NOT manage_inventory;
                IF NOT FOUND THEN RETURN 'conflict'; END IF;
            END IF;
        END LOOP;
        UPDATE market.orders
            SET items = merged,
                quote = jsonb_build_object('subtotal', subtotal::bigint,
                    'discount', (o.quote->>'discount')::numeric::bigint, 'tax', tax::bigint,
                    'shipping', shipped::bigint, 'total', total::bigint, 'currency', o.currency),
                status = d.requested
            WHERE tenant = t AND id = o.id;
        UPDATE market.edits SET status = 'applied', applied_at = CURRENT_TIMESTAMP
            WHERE tenant = t AND id = edit AND status = state AND version = d.version;
        IF NOT FOUND THEN RETURN 'conflict'; END IF;
        RETURN 'ok';
    END IF;

    IF d.status <> 'proposed' THEN RETURN 'conflict'; END IF;
    SELECT * INTO o FROM market.orders WHERE tenant = t AND id = d.order_id;
    IF NOT FOUND THEN RETURN 'missing'; END IF;
    work := d.actions;

    IF op IN ('add_item', 'edit_item', 'remove_item', 'set_item') THEN
        allowed := ARRAY['quantity', 'unit_price', 'metadata', 'internal_note'];
        IF op = 'add_item' THEN
            IF data - 'items' <> '{}' OR jsonb_typeof(data->'items') IS DISTINCT FROM 'array'
               OR jsonb_array_length(data->'items') <> 1
            THEN RETURN 'invalid'; END IF;
            allowed := allowed || ARRAY['variant_id', 'product_id'];
        END IF;
        batch := CASE WHEN op = 'add_item' THEN data->'items' ELSE jsonb_build_array(data) END;
        FOR line IN SELECT * FROM jsonb_array_elements(batch) LOOP
            IF jsonb_typeof(line) <> 'object' OR line - allowed <> '{}' THEN RETURN 'invalid'; END IF;
            IF EXISTS (SELECT FROM jsonb_each(line) WHERE CASE
                WHEN key = 'metadata' THEN jsonb_typeof(value) <> 'object'
                WHEN key IN ('quantity', 'unit_price') THEN
                     jsonb_typeof(value) <> 'number' OR value::text !~ '^[0-9]{1,9}$'
                ELSE jsonb_typeof(value) <> 'string' OR octet_length(value::text) > 1026 END
            ) THEN RETURN 'invalid'; END IF;
            IF line ? 'quantity' AND (line->>'quantity')::bigint NOT BETWEEN 1 AND 99 THEN RETURN 'invalid'; END IF;

            IF op = 'add_item' THEN
                IF (line ? 'variant_id') = (line ? 'product_id') THEN RETURN 'invalid'; END IF;
                IF line ? 'variant_id' THEN
                    SELECT v.product_id, v.title, v.unit_price INTO product, title, price
                        FROM market.variants v WHERE v.tenant = t AND v.id = line->>'variant_id';
                ELSE
                    SELECT p.id, p.title, p.unit_price INTO product, title, price
                        FROM market.products p WHERE p.tenant = t AND p.id = line->>'product_id';
                END IF;
                IF NOT FOUND THEN RETURN 'missing'; END IF;
                IF EXISTS (SELECT FROM jsonb_array_elements(work) x WHERE x->>'type' = 'item'
                    AND x->>'item_id' = product) THEN RETURN 'conflict'; END IF;
                IF EXISTS (SELECT FROM jsonb_array_elements(o.items) a WHERE a->>'product_id'=product)
                THEN RETURN 'conflict'; END IF;
                stamp := 'act_' || replace(gen_random_uuid()::text, '-', '');
                work := work || jsonb_build_object('type', 'item', 'action_id', stamp,
                    'item_id', product, 'product_id', product, 'title', title,
                    'quantity', coalesce(line->'quantity', '1'::jsonb),
                    'unit_price', coalesce(line->'unit_price', to_jsonb(price)));
            ELSIF op = 'set_item' THEN
                SELECT n - 1 INTO pos FROM jsonb_array_elements(work) WITH ORDINALITY e(x, n)
                    WHERE x->>'type' = 'item' AND x->>'item_id' = target
                      AND (x->>'removed')::boolean IS DISTINCT FROM true
                      AND (x ? 'product_id') IS NOT TRUE;
                IF NOT FOUND THEN
                    SELECT a INTO patch FROM jsonb_array_elements(o.items) a WHERE a->>'product_id'=target;
                    IF NOT FOUND THEN RETURN 'missing'; END IF;
                    work := work || (jsonb_build_object('type','item','item_id',target,'action_id','act_'||gen_random_uuid()::text,
                        'quantity',patch->'quantity','unit_price',patch->'unit_price') || line);
                ELSE
                    work := jsonb_set(work, ARRAY[pos::text], (work->pos) || line);
                END IF;
            ELSIF op = 'edit_item' THEN
                SELECT n - 1 INTO pos FROM jsonb_array_elements(work) WITH ORDINALITY e(x, n)
                    WHERE x->>'type' = 'item' AND x->>'action_id' = target;
                IF NOT FOUND THEN RETURN 'missing'; END IF;
                IF NOT line ? 'unit_price' THEN
                    work := jsonb_set(work, ARRAY[pos::text], (work->pos) || line);
                ELSIF (work->pos) ? 'product_id' THEN
                    work := jsonb_set(work, ARRAY[pos::text], (work->pos) || line);
                ELSE
                    RETURN 'invalid';
                END IF;
            ELSE
                SELECT n - 1 INTO pos FROM jsonb_array_elements(work) WITH ORDINALITY e(x, n)
                    WHERE x->>'type' = 'item' AND x->>'action_id' = target;
                IF NOT FOUND THEN RETURN 'missing'; END IF;
                IF (work->pos) ? 'product_id' THEN work := work - pos;
                ELSE work := jsonb_set(work, ARRAY[pos::text], (work->pos) || '{"removed":true}');
                END IF;
            END IF;
        END LOOP;
    ELSIF op IN ('add_ship', 'edit_ship', 'remove_ship', 'set_ship', 'drop_ship') THEN
        IF op = 'drop_ship' THEN
            SELECT n - 1 INTO pos FROM jsonb_array_elements(work) WITH ORDINALITY e(x, n)
                WHERE x->>'type' = 'ship' AND x->>'method_id' = target;
            IF NOT FOUND THEN RETURN 'missing'; END IF;
            work := jsonb_set(work, ARRAY[pos::text], (work->pos) || '{"removed":true}');
        ELSIF op = 'remove_ship' THEN
            SELECT n - 1 INTO pos FROM jsonb_array_elements(work) WITH ORDINALITY e(x, n)
                WHERE x->>'type' = 'ship' AND x->>'action_id' = target;
            IF NOT FOUND THEN RETURN 'missing'; END IF;
            work := work - pos;
        ELSE
            allowed := ARRAY['shipping_option_id', 'custom_amount', 'internal_note', 'description', 'metadata'];
            IF data - allowed <> '{}' OR NOT data ? 'shipping_option_id'
               OR jsonb_typeof(data->'shipping_option_id') <> 'string'
               OR octet_length(data->>'shipping_option_id') > 64
               OR EXISTS (SELECT FROM jsonb_each(data) WHERE CASE
                   WHEN key = 'metadata' THEN jsonb_typeof(value) <> 'object'
                   WHEN key = 'custom_amount' THEN jsonb_typeof(value) <> 'number'
                        OR value::text !~ '^[0-9]{1,9}$'
                   ELSE jsonb_typeof(value) <> 'string' OR octet_length(value::text) > 1026 END)
            THEN RETURN 'invalid'; END IF;
            SELECT s.amount INTO fee FROM market.shipping_options s
                WHERE s.tenant = t AND s.id = order_edit.data->>'shipping_option_id' AND s.currency = o.currency;
            IF NOT FOUND THEN RETURN 'missing'; END IF;
            line := jsonb_build_object('shipping_option_id', data->>'shipping_option_id',
                'amount', coalesce((data->>'custom_amount')::bigint, fee));
            IF data - 'shipping_option_id' - 'custom_amount' <> '{}' THEN
                line := line || (data - 'custom_amount');
            END IF;
            IF op = 'add_ship' THEN
                IF EXISTS (SELECT FROM jsonb_array_elements(work) x WHERE x->>'type' = 'ship'
                    AND (x->>'removed')::boolean IS DISTINCT FROM true) THEN RETURN 'conflict'; END IF;
                stamp := 'act_' || replace(gen_random_uuid()::text, '-', '');
                work := work || (line || jsonb_build_object('type', 'ship', 'action_id', stamp,
                    'method_id', 'ship_' || replace(gen_random_uuid()::text, '-', '')));
            ELSE
                SELECT n - 1 INTO pos FROM jsonb_array_elements(work) WITH ORDINALITY e(x, n)
                    WHERE x->>'type' = 'ship' AND CASE WHEN op = 'edit_ship' THEN x->>'action_id'
                        ELSE x->>'method_id' END = target;
                IF NOT FOUND THEN RETURN 'missing'; END IF;
                work := jsonb_set(work, ARRAY[pos::text],
                    (work->pos) || line || jsonb_build_object('removed', false));
            END IF;
        END IF;
    ELSE
        RETURN 'invalid';
    END IF;

    UPDATE market.edits SET actions = work, version = version + 1
        WHERE tenant = t AND id = edit AND status = 'proposed' AND version = expected;
    IF NOT FOUND THEN RETURN 'conflict'; END IF;
    RETURN 'ok';
END $$;

REVOKE ALL ON FUNCTION market.order_edit(text, text, text, text, jsonb, bigint, bigint, text) FROM PUBLIC;
