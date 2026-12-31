CREATE FUNCTION shop.catalog_location_owned(l public.stock_location, t text) RETURNS boolean
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT l.deleted_at IS NULL AND (
        l.metadata->>'tenant' = t OR
        (l.metadata->>'tenant' IS NULL AND l.id = 'loc_' || t AND t IN ('demo', 'second'))
    )
$$;

CREATE FUNCTION shop.stock_locations(t text, channels text[] DEFAULT NULL)
RETURNS TABLE (location_id text) LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT l.id
    FROM public.stock_location l
    WHERE shop.catalog_location_owned(l, t) AND (channels IS NULL OR EXISTS (
        SELECT FROM public.sales_channel_stock_location link
        JOIN public.sales_channel c ON c.id = link.sales_channel_id
            AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND NOT c.is_disabled
        WHERE link.stock_location_id = l.id AND link.sales_channel_id = ANY(channels)
          AND link.deleted_at IS NULL
    ));
$$;

CREATE FUNCTION shop.variant_components(t text, variant_key text)
RETURNS TABLE (item_id text, required numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT item.id, link.required_quantity
    FROM public.product_variant_inventory_item link
    LEFT JOIN public.inventory_item item ON item.id = link.inventory_item_id
        AND item.deleted_at IS NULL AND (
            item.metadata->'bloodline'->>'tenant' = t
            OR (item.metadata->'bloodline' IS NULL AND EXISTS (
                SELECT FROM public.product p WHERE 'iitem_' || p.id = item.id
                    AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
            ))
        )
    WHERE link.variant_id = variant_key AND link.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.stock_levels(location_ids text[])
RETURNS TABLE (item_id text, level_id text, location_id text, available numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT l.inventory_item_id, l.id, l.location_id, greatest(l.stocked_quantity - l.reserved_quantity, 0)
    FROM public.inventory_level l
    WHERE l.location_id = ANY(location_ids) AND l.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.cart_stock(t text, cart_key text)
RETURNS TABLE (line_id text, variant_id text, item_id text, required numeric, allow_backorder boolean)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT line.id, v.id, stock.item_id, line.quantity * stock.required, v.allow_backorder
    FROM public.cart_line_item line
    JOIN public.product_variant v ON v.id = line.variant_id AND v.product_id = line.product_id
        AND v.deleted_at IS NULL AND v.manage_inventory
    LEFT JOIN LATERAL shop.variant_components(t, v.id) stock ON true
    WHERE line.cart_id = cart_key AND line.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.order_stock(placed public."order")
RETURNS TABLE (line_id text, item_id text, level_id text, required numeric, consumed numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT stock.line_id, stock.item_id, stock.level_id, stock.required, stock.consumed
    FROM jsonb_to_recordset(placed.metadata->'checkout_inventory')
        AS stock(line_id text, item_id text, level_id text, required numeric, consumed numeric)
    UNION ALL
    -- Orders placed before inventory snapshots consumed one default item per unit.
    SELECT line.id, 'iitem_' || p.id, 'ilevel_' || p.id, i.quantity, i.quantity
    FROM public.order_item i
    JOIN public.order_line_item line ON line.id = i.item_id AND line.deleted_at IS NULL
    JOIN public.product p ON p.id = line.product_id AND p.metadata->>'tenant' = placed.metadata->>'tenant'
    WHERE NOT (placed.metadata ? 'checkout_inventory')
        AND i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL;
$$;

CREATE TYPE shop.stock_demand AS (line_id text, item_id text, required numeric, allow_backorder boolean);
CREATE TYPE shop.stock_credit AS (level_id text, item_id text, quantity numeric);

CREATE FUNCTION shop.order_stock_demand(t text, order_key text, order_version integer,
    draft_conversion boolean DEFAULT false)
RETURNS shop.stock_demand[] LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    demand shop.stock_demand[];
    invalid_line boolean;
BEGIN
    -- Catalog mutations take the same parent product lock before changing variants and components.
    PERFORM p.id FROM public.product p
    WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND EXISTS (
        SELECT FROM public.order_item i
        JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
        WHERE i.order_id = order_key AND i.version = order_version AND i.deleted_at IS NULL
          AND l.product_id = p.id
    )
    ORDER BY p.id COLLATE "C" FOR SHARE OF p;

    SELECT array_agg(ROW(l.id, component.item_id, i.quantity * component.required,
        CASE WHEN draft_conversion THEN coalesce((i.metadata->>'allow_backorder')::boolean, false)
            ELSE v.allow_backorder END)::shop.stock_demand) FILTER (WHERE v.manage_inventory),
        bool_or(((l.product_id IS NOT NULL OR l.variant_id IS NOT NULL) AND v.id IS NULL)
            OR (draft_conversion AND p.status IS DISTINCT FROM 'published')
            OR (v.manage_inventory AND component.item_id IS NULL
                AND (draft_conversion OR component.required IS NOT NULL)))
    INTO demand, invalid_line
    FROM public.order_item i
    JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
    LEFT JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t AND p.deleted_at IS NULL
    LEFT JOIN public.product_variant v ON v.id = coalesce(l.variant_id, 'variant_' || p.id)
        AND v.product_id = p.id AND v.deleted_at IS NULL
    LEFT JOIN LATERAL shop.variant_components(t, v.id) component ON v.manage_inventory
    WHERE i.order_id = order_key AND i.version = order_version AND i.deleted_at IS NULL;
    IF invalid_line THEN PERFORM shop.reject(409); END IF;
    RETURN demand;
END;
$$;

-- The caller holds the order lock. A NULL dispatch releases the entire
-- allocation for cancellation or replacement. A dispatch consumes only its items.
CREATE FUNCTION shop.settle_holds(placed public."order", dispatch_key text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    t text := placed.metadata->>'tenant';
    part record;
    held public.reservation_item;
BEGIN
    IF (placed.metadata @> '{"stock_reserved":true}') IS NOT TRUE THEN RETURN; END IF;
    FOR part IN
        WITH requested AS (
            SELECT i.line_item_id, i.inventory_item_id, f.location_id, sum(i.quantity) AS units
            FROM public.fulfillment_item i JOIN public.fulfillment f ON f.id = i.fulfillment_id
            WHERE f.id = dispatch_key AND i.deleted_at IS NULL AND i.inventory_item_id IS NOT NULL
            GROUP BY i.line_item_id, i.inventory_item_id, f.location_id
        ), allocated AS (
            SELECT x.* FROM jsonb_to_recordset(placed.metadata->'checkout_inventory')
                AS x(line_id text, item_id text, location_id text, level_id text, consumed numeric)
            WHERE x.consumed > 0
        )
        SELECT a.*, coalesce(q.units, a.consumed) AS units
        FROM allocated a FULL JOIN requested q ON q.line_item_id = a.line_id
            AND q.inventory_item_id = a.item_id AND q.location_id = a.location_id
        WHERE dispatch_key IS NULL OR q.units IS NOT NULL
        ORDER BY a.level_id COLLATE "C", a.line_id COLLATE "C"
    LOOP
        SELECT r.* INTO held FROM public.reservation_item r
        WHERE r.metadata->>'tenant' = t AND r.metadata->>'order' = placed.id
          AND r.line_item_id = part.line_id AND r.inventory_item_id = part.item_id
          AND r.location_id = part.location_id AND r.deleted_at IS NULL FOR UPDATE;
        IF NOT FOUND OR part.units <= 0 OR part.units > held.quantity
           OR (dispatch_key IS NULL AND held.quantity <> part.units) THEN
            PERFORM shop.reject(409);
        END IF;
        UPDATE public.inventory_level l SET
            reserved_quantity = l.reserved_quantity - part.units,
            raw_reserved_quantity = shop.raw(l.reserved_quantity - part.units),
            stocked_quantity = l.stocked_quantity - CASE WHEN dispatch_key IS NULL THEN 0 ELSE part.units END,
            raw_stocked_quantity = shop.raw(l.stocked_quantity - CASE WHEN dispatch_key IS NULL THEN 0 ELSE part.units END),
            updated_at = now()
        WHERE l.id = part.level_id AND l.location_id = held.location_id AND l.deleted_at IS NULL
          AND l.inventory_item_id = held.inventory_item_id AND l.reserved_quantity >= part.units
          AND (dispatch_key IS NULL OR l.stocked_quantity >= l.reserved_quantity)
          AND EXISTS (SELECT FROM shop.stock_locations(t) site WHERE site.location_id = l.location_id);
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
        UPDATE public.reservation_item SET
            quantity = held.quantity - part.units, raw_quantity = shop.raw(held.quantity - part.units),
            deleted_at = CASE WHEN held.quantity = part.units THEN now() END, updated_at = now()
        WHERE id = held.id;
    END LOOP;
END;
$$;

-- Called only for a fragmented reservation, with the eligible levels locked.
-- Each candidate is one complete unit at one site, or an allowed backorder.
CREATE FUNCTION shop.plan_whole_units(t text, hold_order text, demand_rows shop.stock_demand[], sites text[])
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    options jsonb;
    units text[];
    choice integer[] := '{}';
    used jsonb := '{}';
    depth integer := 1;
    candidate jsonb;
    undo boolean;
    result jsonb;
BEGIN
    -- Match the draft and edit limits before expanding at most 20 × 99 units.
    -- Each demanded component must resolve to exactly one live order line.
    IF (SELECT count(DISTINCT d.line_id) FROM unnest(demand_rows) d) NOT BETWEEN 1 AND 20
        OR EXISTS (
            SELECT FROM unnest(demand_rows) d
            LEFT JOIN public.order_item i ON i.order_id = hold_order AND i.item_id = d.line_id AND i.deleted_at IS NULL
            GROUP BY d.line_id, d.item_id
            HAVING count(i.id) <> 1 OR d.item_id IS NULL
                OR NOT bool_and(i.quantity BETWEEN 1 AND 99 AND i.quantity = trunc(i.quantity))
        )
    THEN PERFORM shop.reject(409); END IF;

    WITH components AS (
        SELECT d.line_id, d.item_id, d.required / i.quantity AS amount, i.quantity AS ordered,
            d.allow_backorder, count(*) OVER (PARTITION BY d.line_id) AS parts
        FROM unnest(demand_rows) d
        JOIN public.order_item i ON i.order_id = hold_order AND i.item_id = d.line_id AND i.deleted_at IS NULL
    ), candidates AS (
        SELECT c.line_id, l.location_id, jsonb_agg(jsonb_build_object(
            'item_id', c.item_id, 'level_id', l.level_id, 'location_id', l.location_id,
            'amount', c.amount, 'available', l.available) ORDER BY c.item_id COLLATE "C") AS items
        FROM components c JOIN shop.stock_levels(sites) l ON l.item_id = c.item_id AND l.available >= c.amount
        GROUP BY c.line_id, l.location_id, c.parts HAVING count(*) = c.parts
        UNION ALL
        SELECT c.line_id, NULL, jsonb_agg(jsonb_build_object('item_id', c.item_id, 'amount', c.amount)
            ORDER BY c.item_id COLLATE "C")
        FROM components c WHERE c.allow_backorder GROUP BY c.line_id
    ), lines AS (
        SELECT c.line_id, c.ordered, c.allow_backorder,
            coalesce(jsonb_agg(a.items ORDER BY (a.location_id = 'loc_' || t) DESC NULLS LAST,
                a.location_id COLLATE "C") FILTER (WHERE a.items IS NOT NULL), '[]') AS choices
        FROM (SELECT DISTINCT line_id, ordered, allow_backorder FROM components) c
        LEFT JOIN candidates a USING (line_id)
        GROUP BY c.line_id, c.ordered, c.allow_backorder
    )
    SELECT (SELECT jsonb_object_agg(line_id, choices) FROM lines),
        ARRAY(SELECT line_id FROM lines, generate_series(1, ordered::integer)
            ORDER BY allow_backorder, jsonb_array_length(choices), line_id COLLATE "C")
    INTO options, units;

    -- Search strict lines first, starting with the fewest choices. Skip
    -- permutations of identical units. Bound work while holding stock locks.
    FOR step IN 1..8192 LOOP
        IF depth > cardinality(units) THEN EXIT; END IF;
        IF choice[depth] IS NULL THEN
            choice[depth] := CASE WHEN units[depth] = units[depth-1] THEN choice[depth-1] ELSE 0 END;
        END IF;
        candidate := options->units[depth]->choice[depth];
        undo := candidate IS NULL;
        IF undo THEN
            choice[depth] := NULL;
            depth := depth - 1;
            IF depth = 0 THEN PERFORM shop.reject(409); END IF;
            candidate := options->units[depth]->choice[depth];
        ELSIF EXISTS (
            SELECT FROM jsonb_to_recordset(candidate) AS x(level_id text, amount numeric, available numeric)
            WHERE coalesce((used->>x.level_id)::numeric, 0) + x.amount > x.available
        ) THEN
            choice[depth] := choice[depth] + 1;
            CONTINUE;
        END IF;
        SELECT used || coalesce(jsonb_object_agg(x.level_id,
            coalesce((used->>x.level_id)::numeric, 0) + CASE WHEN undo THEN -x.amount ELSE x.amount END), '{}')
        INTO used FROM jsonb_to_recordset(candidate) AS x(level_id text, amount numeric)
        WHERE x.level_id IS NOT NULL;
        IF undo THEN choice[depth] := choice[depth] + 1;
        ELSE depth := depth + 1; END IF;
    END LOOP;
    IF depth <= cardinality(units) THEN PERFORM shop.reject(409); END IF;

    SELECT jsonb_agg(to_jsonb(s) ORDER BY s.line_id COLLATE "C", s.item_id COLLATE "C",
        (s.location_id = 'loc_' || t) DESC NULLS LAST, s.location_id COLLATE "C")
    INTO result FROM (
        SELECT units[n] AS line_id, x.item_id, x.level_id, x.location_id, sum(x.amount) AS required,
            CASE WHEN x.level_id IS NULL THEN 0 ELSE sum(x.amount) END AS consumed
        FROM generate_subscripts(units, 1) n
        CROSS JOIN LATERAL jsonb_to_recordset(options->units[n]->choice[n])
            AS x(item_id text, level_id text, location_id text, amount numeric)
        GROUP BY units[n], x.item_id, x.level_id, x.location_id
    ) s;
    IF result IS NULL THEN PERFORM shop.reject(409); END IF;
    RETURN result;
END;
$$;

CREATE FUNCTION shop.allocate_stock(t text, channel text, demand_rows shop.stock_demand[],
    previous public."order" DEFAULT NULL, reserve_for text DEFAULT NULL, reserve_backorders boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    hold_order text := coalesce(reserve_for, CASE WHEN previous.metadata @> '{"stock_reserved":true}' THEN previous.id END);
    channels text[] := CASE WHEN channel IS NOT NULL THEN ARRAY[channel] END;
    locked_locations text[];
    eligible_locations text[];
    previous_rows shop.stock_credit[];
    credit shop.stock_credit;
    inventory jsonb;
    shortage boolean;
BEGIN
    SELECT ARRAY(
        SELECT ROW(s.level_id, s.item_id, sum(s.consumed))::shop.stock_credit
        FROM shop.order_stock(previous) s
        WHERE s.consumed > 0
        GROUP BY s.level_id, s.item_id
    ) INTO previous_rows;

    -- Item locks serialize level creation and reservation changes. Location locks
    -- serialize channel assignment changes. Lock the union of the original and
    -- eligible levels in one order before restoring or reading quantities.
    PERFORM i.id FROM public.inventory_item i
    WHERE i.deleted_at IS NULL AND (
        EXISTS (SELECT FROM unnest(demand_rows) d WHERE d.item_id = i.id)
        OR EXISTS (SELECT FROM unnest(previous_rows) s WHERE s.item_id = i.id)
    )
    ORDER BY i.id COLLATE "C" FOR NO KEY UPDATE OF i;

    SELECT ARRAY(
        SELECT l.id FROM public.stock_location l
        WHERE shop.catalog_location_owned(l, t) AND EXISTS (
            SELECT FROM public.inventory_level lev WHERE lev.location_id = l.id AND lev.deleted_at IS NULL
              AND (EXISTS (SELECT FROM unnest(previous_rows) s WHERE s.level_id = lev.id)
                  OR (EXISTS (SELECT FROM shop.stock_locations(t, channels) site WHERE site.location_id = l.id)
                      AND EXISTS (SELECT FROM unnest(demand_rows) d WHERE d.item_id = lev.inventory_item_id)))
        )
        ORDER BY l.id COLLATE "C" FOR SHARE OF l
    ) INTO locked_locations;

    IF channel IS NOT NULL THEN
        PERFORM c.id FROM public.sales_channel c
        WHERE c.id = channel AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND NOT c.is_disabled
        FOR SHARE OF c;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    END IF;

    eligible_locations := ARRAY(
        SELECT site.location_id FROM shop.stock_locations(t, channels) site
        WHERE site.location_id = ANY(locked_locations)
    );

    PERFORM l.id FROM public.inventory_level l
    WHERE l.deleted_at IS NULL AND l.location_id = ANY(locked_locations) AND (
        EXISTS (SELECT FROM unnest(previous_rows) s WHERE s.level_id = l.id)
        OR (l.location_id = ANY(eligible_locations)
            AND EXISTS (SELECT FROM unnest(demand_rows) d WHERE d.item_id = l.inventory_item_id))
    )
    ORDER BY l.id COLLATE "C" FOR UPDATE OF l;

    IF EXISTS (
        SELECT FROM unnest(demand_rows) d
        WHERE d.required <= 0 OR (d.item_id IS NULL AND NOT d.allow_backorder)
    ) THEN PERFORM shop.reject(409); END IF;

    -- The original location can receive its allocation back even if the
    -- channel no longer uses it. Only current channel locations can supply stock.
    IF previous.metadata @> '{"stock_reserved":true}' THEN
        PERFORM shop.settle_holds(previous);
        previous_rows := '{}';
    END IF;
    FOREACH credit IN ARRAY previous_rows LOOP
        UPDATE public.inventory_level l
        SET stocked_quantity = l.stocked_quantity + credit.quantity,
            raw_stocked_quantity = shop.raw(l.stocked_quantity + credit.quantity), updated_at = now()
        WHERE l.id = credit.level_id AND l.inventory_item_id = credit.item_id
          AND l.location_id = ANY(locked_locations) AND l.deleted_at IS NULL
          AND l.stocked_quantity <= 9223372036854775807 - credit.quantity;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    END LOOP;

    -- Match cumulative demand to cumulative supply per component. Strict
    -- lines take stock first, and the default location is depleted first.
    WITH demand AS (
        SELECT d.*, sum(d.required) OVER (PARTITION BY d.item_id
            ORDER BY d.allow_backorder, d.line_id COLLATE "C") AS end_at
        FROM unnest(demand_rows) d WHERE d.item_id IS NOT NULL
    ), supply AS (
        SELECT l.*, sum(l.available) OVER (PARTITION BY l.item_id
            ORDER BY (l.location_id = 'loc_' || t) DESC, l.location_id COLLATE "C") AS end_at
        FROM shop.stock_levels(eligible_locations) l
        WHERE l.available > 0 AND EXISTS (SELECT FROM demand d WHERE d.item_id = l.item_id)
    ), matched AS (
        SELECT d.line_id, d.item_id, s.level_id, s.location_id,
            least(d.end_at, s.end_at) - greatest(d.end_at - d.required, s.end_at - s.available) AS quantity
        FROM demand d JOIN supply s ON s.item_id = d.item_id
            AND d.end_at > s.end_at - s.available AND s.end_at > d.end_at - d.required
    ), remaining AS (
        SELECT d.line_id, d.item_id, d.allow_backorder, d.required - coalesce(sum(m.quantity), 0) AS quantity
        FROM demand d LEFT JOIN matched m USING (line_id, item_id)
        GROUP BY d.line_id, d.item_id, d.allow_backorder, d.required
    ), portions AS (
        SELECT m.line_id, m.item_id, m.level_id, m.location_id, m.quantity AS required, m.quantity AS consumed
        FROM matched m
        UNION ALL
        -- Keep backorders against an eligible level even at zero availability.
        -- Cancellation releases the hold and shipping waits for replenishment.
        SELECT r.line_id, r.item_id, site.level_id, site.location_id, r.quantity,
            CASE WHEN site.level_id IS NULL THEN 0 ELSE r.quantity END
        FROM remaining r LEFT JOIN LATERAL (
            SELECT l.level_id, l.location_id FROM shop.stock_levels(eligible_locations) l
            WHERE reserve_backorders AND hold_order IS NOT NULL AND r.allow_backorder AND l.item_id = r.item_id
            ORDER BY l.available DESC, l.location_id COLLATE "C" LIMIT 1
        ) site ON true WHERE r.quantity > 0
    ), snapshot AS (
        SELECT line_id, item_id, level_id, location_id, sum(required) AS required, sum(consumed) AS consumed
        FROM portions GROUP BY line_id, item_id, level_id, location_id
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object('line_id', s.line_id, 'item_id', s.item_id,
        'level_id', s.level_id, 'location_id', s.location_id, 'required', s.required, 'consumed', s.consumed)
        ORDER BY s.line_id COLLATE "C", s.item_id COLLATE "C",
            (s.location_id = 'loc_' || t) DESC NULLS LAST, s.location_id COLLATE "C"), '[]'::jsonb),
        EXISTS (SELECT FROM remaining r WHERE NOT r.allow_backorder AND r.quantity > 0)
    INTO inventory, shortage FROM snapshot s;

    IF shortage OR (reserve_backorders AND EXISTS (
        SELECT FROM jsonb_array_elements(inventory) part WHERE part->>'level_id' IS NULL
    )) THEN PERFORM shop.reject(409); END IF;
    IF hold_order IS NOT NULL THEN
        -- A dispatch takes whole line units from one warehouse. Each site must
        -- hold the same whole number of units of every component of that line.
        IF EXISTS (
            WITH components AS (
                SELECT d.*, count(*) OVER (PARTITION BY d.line_id) AS component_count
                FROM unnest(demand_rows) d
            )
            SELECT FROM jsonb_to_recordset(inventory)
                AS a(line_id text, item_id text, location_id text, consumed numeric)
            JOIN components d USING (line_id, item_id)
            JOIN public.order_item i ON i.order_id = hold_order AND i.item_id = a.line_id AND i.deleted_at IS NULL
            WHERE a.consumed > 0
            GROUP BY a.line_id, a.location_id, d.component_count
            HAVING count(*) <> d.component_count
                OR bool_or(mod(a.consumed * i.quantity, d.required) <> 0)
                OR min(a.consumed * i.quantity / d.required) <> max(a.consumed * i.quantity / d.required)
        ) THEN
            inventory := shop.plan_whole_units(t, hold_order, demand_rows, eligible_locations);
        END IF;

        WITH holds AS (
            SELECT x.*, shop.uid('res_') AS handle
            FROM jsonb_to_recordset(inventory) AS x(line_id text, item_id text, location_id text, consumed numeric)
            WHERE x.consumed > 0
        )
        INSERT INTO public.reservation_item (id, external_id, line_item_id, inventory_item_id,
            location_id, quantity, raw_quantity, metadata)
        SELECT 'rsv_' || shop.pid(t, h.handle), h.handle, h.line_id, h.item_id,
            h.location_id, h.consumed, shop.raw(h.consumed),
            jsonb_build_object('tenant', t, 'order', hold_order, 'item', i.external_id,
                'location', coalesce(l.metadata->>'external_id', 'main'), 'kind', 'order')
        FROM holds h JOIN public.stock_location l ON l.id = h.location_id
        LEFT JOIN shop.catalog_inventory_items(t, NULL) i ON i.physical_id = h.item_id;

        UPDATE public.inventory_level l SET reserved_quantity = l.reserved_quantity + used.quantity,
            raw_reserved_quantity = shop.raw(l.reserved_quantity + used.quantity), updated_at = now()
        FROM (
            SELECT x.level_id, sum(x.consumed) AS quantity
            FROM jsonb_to_recordset(inventory) AS x(level_id text, consumed numeric)
            WHERE x.consumed > 0 GROUP BY x.level_id
        ) used WHERE l.id = used.level_id;
        RETURN inventory;
    END IF;
    UPDATE public.inventory_level l
    SET stocked_quantity = l.stocked_quantity - used.quantity,
        raw_stocked_quantity = shop.raw(l.stocked_quantity - used.quantity), updated_at = now()
    FROM (
        SELECT x.level_id, sum(x.consumed) AS quantity
        FROM jsonb_to_recordset(inventory) AS x(level_id text, consumed numeric)
        WHERE x.consumed > 0 GROUP BY x.level_id
    ) used
    WHERE l.id = used.level_id;
    RETURN inventory;
END;
$$;

CREATE FUNCTION shop.allocate_cart_stock(t text, cart_key text, channel text, reserve boolean DEFAULT false)
RETURNS jsonb LANGUAGE sql SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.allocate_stock(t, channel, ARRAY(
        SELECT ROW('line_' || d.line_id, d.item_id, d.required, d.allow_backorder)::shop.stock_demand
        FROM shop.cart_stock(t, cart_key) d
    ), NULL, CASE WHEN reserve THEN cart_key END, reserve);
$$;

CREATE FUNCTION shop.order_components(placed public."order")
RETURNS TABLE (line_id text, item_id text, required numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT stock.line_id, stock.item_id, sum(stock.required)
    FROM shop.order_stock(placed) stock
    GROUP BY stock.line_id, stock.item_id;
$$;

CREATE FUNCTION shop.active_order_stock(t text, item_key text, level_key text DEFAULT NULL) RETURNS boolean
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public."order" placed
        WHERE placed.metadata->>'tenant' = t AND placed.metadata->>'status' IN ('placed', 'shipped')
          AND NOT placed.is_draft_order AND placed.deleted_at IS NULL
          AND placed.metadata->'checkout_inventory' @> jsonb_build_array(jsonb_strip_nulls(
              jsonb_build_object('item_id', item_key, 'level_id', level_key)))
    );
$$;
