GRANT SELECT, INSERT ON public.order_address, public.order_change, public.order_promotion TO shop;
GRANT SELECT ON public.order_shipping, public.order_shipping_method, public.shipping_option,
    public.shipping_option_price_set, public.sales_channel, public.product_sales_channel,
    public.promotion_application_method TO shop;
GRANT UPDATE (status, requested_by, requested_at, confirmed_by, confirmed_at, canceled_by,
    canceled_at, updated_at, metadata) ON public.order_change TO shop;
GRANT UPDATE (version, sales_channel_id, email, shipping_address_id, billing_address_id, locale,
    is_draft_order, deleted_at, display_id, no_notification) ON public."order" TO shop;
GRANT UPDATE (deleted_at, updated_at) ON public.order_promotion TO shop;

CREATE FUNCTION shop.draft_locked(t text, rid text) RETURNS public."order"
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE placed public."order";
BEGIN
    SELECT o.* INTO placed
    FROM public."order" o
    WHERE o.id = rid AND o.deleted_at IS NULL AND o.metadata->>'tenant' = t
      AND (o.is_draft_order OR o.metadata->>'draft_converted' = 'true')
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN placed;
END $$;

CREATE FUNCTION shop.draft_active(placed public."order") RETURNS public.order_change
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT c.* FROM public.order_change c
    WHERE c.order_id = placed.id AND c.change_type = 'draft_order_edit'
      AND c.status IN ('pending', 'requested') AND c.deleted_at IS NULL
    ORDER BY c.created_at DESC, c.id LIMIT 1
$$;

CREATE FUNCTION shop.draft_edit(placed public."order") RETURNS public.order_change
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE change public.order_change;
BEGIN
    IF NOT placed.is_draft_order THEN PERFORM shop.reject(400); END IF;
    SELECT c.* INTO change FROM public.order_change c
    WHERE c.id = (shop.draft_active(placed)).id FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(400); END IF;
    RETURN change;
END $$;

CREATE FUNCTION shop.draft_revision(placed public."order") RETURNS bigint
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce((placed.metadata->>'draft_revision')::bigint, placed.version::bigint)
$$;

CREATE FUNCTION shop.draft_check_revision(placed public."order") RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE expected bigint := shop.edits_expected();
BEGIN
    IF expected <> 0 AND expected <> shop.draft_revision(placed) THEN
        PERFORM shop.reject(412);
    END IF;
END $$;

CREATE FUNCTION shop.draft_bump(placed public."order") RETURNS public."order"
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE result public."order";
BEGIN
    UPDATE public."order" o
    SET metadata = o.metadata || jsonb_build_object('draft_revision', shop.draft_revision(placed) + 1),
        updated_at = now()
    WHERE o.id = placed.id AND o.is_draft_order AND o.deleted_at IS NULL
      AND o.metadata->>'tenant' = placed.metadata->>'tenant'
    RETURNING o.* INTO STRICT result;
    RETURN result;
END $$;

CREATE FUNCTION shop.draft_customer(t text, customer_key text) RETURNS public.customer
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE result public.customer;
BEGIN
    SELECT c.* INTO result FROM public.customer c
    WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
      AND (c.id = customer_key OR c.metadata->>'subject' = customer_key)
    ORDER BY (c.id = customer_key) DESC, c.id LIMIT 1;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN result;
END $$;

CREATE FUNCTION shop.draft_channel(t text, channel_key text) RETURNS text
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
BEGIN
    IF NOT EXISTS (
        SELECT FROM public.sales_channel c WHERE c.id = channel_key
          AND c.metadata->>'tenant' = t AND c.deleted_at IS NULL AND NOT c.is_disabled
    ) THEN PERFORM shop.reject(404); END IF;
    RETURN channel_key;
END $$;

CREATE FUNCTION shop.draft_line(t text, currency text, sales_channel text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    product_key text := body->>'product_id';
    variant_key text := body->>'variant_id';
    line_id text := shop.uid('ordli_');
    found_line record;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['variant_id', 'product_id', 'title', 'quantity', 'unit_price',
                       'compare_at_unit_price', 'internal_note', 'allow_backorder', 'metadata'] <> '{}'
       OR jsonb_typeof(body->'quantity') IS DISTINCT FROM 'number'
       OR body->>'quantity' !~ '^[1-9][0-9]?$'
       OR (body ? 'variant_id' AND body ? 'product_id')
       OR EXISTS (
           SELECT FROM jsonb_each(body)
           WHERE CASE
               WHEN key IN ('product_id', 'variant_id') THEN
                   jsonb_typeof(value) <> 'string' OR value#>>'{}' !~ '^[a-zA-Z0-9_:-]{1,64}$'
               WHEN key IN ('unit_price', 'compare_at_unit_price') THEN
                   value <> 'null' AND (jsonb_typeof(value) <> 'number' OR value::text !~ '^[0-9]{1,9}$')
               WHEN key IN ('title', 'internal_note') THEN
                   value <> 'null' AND (jsonb_typeof(value) <> 'string'
                       OR octet_length(value#>>'{}') NOT BETWEEN 1 AND CASE key WHEN 'title' THEN 256 ELSE 512 END)
               WHEN key = 'metadata' THEN value <> 'null' AND jsonb_typeof(value) <> 'object'
               WHEN key = 'allow_backorder' THEN jsonb_typeof(value) <> 'boolean'
               ELSE false
           END
       )
    THEN PERFORM shop.reject(400); END IF;

    IF product_key IS NULL AND variant_key IS NULL THEN
        IF body->>'title' IS NULL THEN PERFORM shop.reject(400); END IF;
        RETURN body || jsonb_build_object('id', line_id,
            'unit_price', coalesce((body->>'unit_price')::numeric, 0), '_base_price', 0);
    END IF;

    SELECT p.id AS product_id, coalesce(p.metadata->>'external_id', p.external_id, p.id) AS product_key,
        v.id AS variant_id, v.title, v.allow_backorder, trim_scale(price.amount * 100) AS amount
    INTO found_line
    FROM public.product p
    JOIN public.product_variant v ON v.product_id = p.id AND v.deleted_at IS NULL
    JOIN public.product_variant_price_set vp ON vp.variant_id = v.id AND vp.deleted_at IS NULL
    JOIN public.price_set ps ON ps.id = vp.price_set_id AND ps.deleted_at IS NULL
    JOIN public.price price ON price.price_set_id = ps.id AND price.deleted_at IS NULL
        AND price.price_list_id IS NULL AND price.currency_code = currency
        AND price.min_quantity IS NULL AND price.max_quantity IS NULL
    WHERE p.metadata->>'tenant' = t AND p.deleted_at IS NULL AND p.status = 'published'
      AND (product_key IS NULL OR coalesce(p.metadata->>'external_id', p.external_id, p.id) = product_key)
      AND (variant_key IS NULL OR v.id = variant_key OR v.metadata->>'external_id' = variant_key)
      AND (sales_channel IS NULL OR EXISTS (
          SELECT FROM public.product_sales_channel link WHERE link.product_id = p.id
            AND link.sales_channel_id = sales_channel AND link.deleted_at IS NULL
      ))
    ORDER BY (v.id = 'variant_' || p.id) DESC, v.id, price.id LIMIT 1;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;

    result := jsonb_build_object('id', line_id, 'product_id', found_line.product_key,
        'variant_id', found_line.variant_id, 'title', coalesce(body->>'title', found_line.title),
        'allow_backorder', coalesce((body->>'allow_backorder')::boolean, found_line.allow_backorder),
        'unit_price', coalesce((body->>'unit_price')::numeric, found_line.amount),
        '_product', found_line.product_id, '_variant', found_line.variant_id, '_base_price', found_line.amount);
    RETURN body || result;
END $$;

CREATE FUNCTION shop.draft_shipping(t text, currency text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE opt record;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['shipping_option_id', 'custom_amount', 'description', 'internal_note', 'metadata'] <> '{}'
       OR jsonb_typeof(body->'shipping_option_id') IS DISTINCT FROM 'string'
       OR body->>'shipping_option_id' !~ '^[a-zA-Z0-9_:-]{1,64}$'
       OR (body->>'custom_amount' IS NOT NULL AND (
           jsonb_typeof(body->'custom_amount') <> 'number' OR body->>'custom_amount' !~ '^[0-9]{1,9}$'))
       OR EXISTS (
           SELECT FROM jsonb_each(body)
           WHERE CASE
               WHEN key = 'metadata' THEN value <> 'null' AND jsonb_typeof(value) <> 'object'
               WHEN key IN ('description', 'internal_note') THEN value <> 'null'
                   AND (jsonb_typeof(value) <> 'string' OR octet_length(value#>>'{}') NOT BETWEEN 1 AND 512)
               ELSE false
           END
       )
    THEN PERFORM shop.reject(400); END IF;
    SELECT s.id, s.name, trim_scale(p.amount) AS amount INTO opt
    FROM public.shipping_option s
    LEFT JOIN public.shipping_option_price_set sp ON sp.shipping_option_id = s.id AND sp.deleted_at IS NULL
    LEFT JOIN public.price p ON p.price_set_id = sp.price_set_id AND p.deleted_at IS NULL
        AND p.currency_code = currency AND p.price_list_id IS NULL
        AND p.min_quantity IS NULL AND p.max_quantity IS NULL
    WHERE s.id = shop.pid(t, body->>'shipping_option_id') AND s.metadata->>'tenant' = t AND s.deleted_at IS NULL
    ORDER BY p.id LIMIT 1;
    IF NOT FOUND OR (opt.amount IS NULL AND body->>'custom_amount' IS NULL) THEN
        PERFORM shop.reject(404);
    END IF;
    RETURN body || jsonb_build_object('id', shop.uid('ordsm_'), 'name', opt.name, '_shipping_option_id', opt.id,
        'amount', coalesce((body->>'custom_amount')::numeric, opt.amount),
        'is_custom_amount', body->>'custom_amount' IS NOT NULL);
END $$;

CREATE FUNCTION shop.draft_snapshot(placed public."order") RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
SELECT jsonb_build_object(
    'items', coalesce((
        SELECT jsonb_agg((coalesce(i.metadata, '{}') - 'position') || jsonb_strip_nulls(jsonb_build_object(
            'id', coalesce(i.metadata->>'id', l.id), 'title', l.title, 'metadata', l.metadata,
            'quantity', trim_scale(i.quantity), 'unit_price', trim_scale(i.unit_price * 100),
            'compare_at_unit_price', trim_scale(i.compare_at_unit_price * 100),
            'variant_id', l.variant_id, '_variant', l.variant_id, '_product', l.product_id))
            ORDER BY (i.metadata->>'position')::integer, i.id)
        FROM public.order_item i
        JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
        WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL), '[]'),
    'shipping_methods', coalesce((
        SELECT jsonb_agg(coalesce(m.data, '{}') || jsonb_strip_nulls(jsonb_build_object(
            'id', coalesce(m.data->>'id', m.id), 'name', m.name, '_shipping_option_id', m.shipping_option_id,
            'description', m.description, 'metadata', m.metadata, 'amount', trim_scale(m.amount * 100),
            'is_custom_amount', m.is_custom_amount))
            ORDER BY m.id)
        FROM public.order_shipping s
        JOIN public.order_shipping_method m ON m.id = s.shipping_method_id AND m.deleted_at IS NULL
        WHERE s.order_id = placed.id AND s.version = placed.version AND s.deleted_at IS NULL), '[]'),
    'promo_codes', coalesce((
        SELECT jsonb_agg(coalesce(p.metadata#>>'{_bloodline,code}', p.metadata->>'external_id', p.code) ORDER BY p.code)
        FROM public.order_promotion l JOIN public.promotion p ON p.id = l.promotion_id
        WHERE l.order_id = placed.id AND l.deleted_at IS NULL), '[]'))
$$;

CREATE FUNCTION shop.draft_address_document(address_key text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_strip_nulls(to_jsonb(a) - ARRAY['id', 'customer_id', 'created_at', 'updated_at', 'deleted_at'])
    FROM public.order_address a WHERE a.id = address_key AND a.deleted_at IS NULL
$$;

CREATE FUNCTION shop.draft_address(body jsonb) RETURNS text
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE address_key text := shop.uid('ordaddr_');
BEGIN
    IF body IS NULL OR jsonb_typeof(body) = 'null' THEN RETURN NULL; END IF;
    IF jsonb_typeof(body) <> 'object'
       OR body - ARRAY['company', 'first_name', 'last_name', 'address_1', 'address_2',
                       'city', 'country_code', 'province', 'postal_code', 'phone', 'metadata'] <> '{}'
       OR EXISTS (
           SELECT FROM jsonb_each(body)
           WHERE value <> 'null' AND CASE WHEN key = 'metadata' THEN jsonb_typeof(value) <> 'object'
               ELSE jsonb_typeof(value) <> 'string' OR octet_length(value#>>'{}') > 512 END
       ) THEN PERFORM shop.reject(400); END IF;
    INSERT INTO public.order_address (id, company, first_name, last_name, address_1, address_2,
        city, country_code, province, postal_code, phone, metadata)
    VALUES (address_key, body->>'company', body->>'first_name', body->>'last_name', body->>'address_1',
        body->>'address_2', body->>'city', body->>'country_code', body->>'province',
        body->>'postal_code', body->>'phone', nullif(body->'metadata', 'null'));
    RETURN address_key;
END $$;

CREATE FUNCTION shop.draft_amount(snapshot jsonb) RETURNS numeric
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(sum((line->>'unit_price')::numeric * (line->>'quantity')::numeric), 0)
    FROM jsonb_array_elements(snapshot->'items') AS line
$$;

CREATE FUNCTION shop.draft_document(placed public."order", snapshot jsonb, draft_status text) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_strip_nulls(jsonb_build_object('id', placed.id, 'status', draft_status,
        'subject', placed.metadata->>'subject', 'version', shop.draft_revision(placed),
        'order_id', CASE WHEN NOT placed.is_draft_order THEN placed.id END,
        'created_at', placed.created_at, 'updated_at', placed.updated_at, 'email', placed.email,
        'region_id', placed.region_id, 'currency_code', placed.currency_code,
        'customer_id', placed.metadata->>'draft_customer', 'locale', placed.locale,
        'sales_channel_id', placed.sales_channel_id,
        'shipping_address', shop.draft_address_document(placed.shipping_address_id),
        'billing_address', shop.draft_address_document(placed.billing_address_id),
        'no_notification_order', placed.no_notification, 'subtotal', shop.draft_amount(snapshot),
        'metadata', coalesce(placed.metadata->'draft_details', '{}')))
        || snapshot || jsonb_build_object('items', coalesce((
            SELECT jsonb_agg(line - ARRAY['_product', '_variant', '_base_price'] ORDER BY ordinal)
            FROM jsonb_array_elements(snapshot->'items') WITH ORDINALITY AS lines(line, ordinal)
        ), '[]'), 'shipping_methods', coalesce((
            SELECT jsonb_agg(method - '_shipping_option_id' ORDER BY ordinal)
            FROM jsonb_array_elements(snapshot->'shipping_methods') WITH ORDINALITY AS methods(method, ordinal)
        ), '[]'), 'subtotal', shop.draft_amount(snapshot))
$$;

CREATE FUNCTION shop.draft_edit_document(placed public."order", change public.order_change) RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('draft', doc.base, 'draft_order', doc.base,
        'draft_order_preview', CASE WHEN change.id IS NULL THEN doc.base
            ELSE shop.draft_document(placed, change.metadata, doc.status) END)
        || CASE WHEN change.id IS NULL THEN '{}'::jsonb ELSE jsonb_build_object('order_change',
            jsonb_build_object('id', change.id, 'order_id', change.order_id,
                'status', change.status, 'version', change.version, 'actions', coalesce((
                    SELECT jsonb_agg(jsonb_strip_nulls(jsonb_build_object('id', a.id, 'action', a.action,
                        'reference_id', a.reference_id, 'internal_note', a.internal_note))
                        ORDER BY a.ordering, a.id)
                    FROM public.order_change_action a WHERE a.order_change_id = change.id AND a.deleted_at IS NULL
                ), '[]'))) END
    FROM LATERAL (
        SELECT CASE change.status WHEN 'pending' THEN 'editing' WHEN 'requested' THEN 'requested'
            ELSE CASE WHEN placed.is_draft_order THEN 'open' ELSE 'completed' END END AS status
    ) current
    CROSS JOIN LATERAL (
        SELECT current.status, shop.draft_document(placed, shop.draft_snapshot(placed), current.status) AS base
    ) doc
$$;

-- Each committed edit keeps a versioned copy of its typed Medusa rows. The logical IDs
-- in the row metadata let later edits continue to address the same items and methods.
CREATE FUNCTION shop.draft_commit_snapshot(placed public."order", snapshot jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    member record;
    line jsonb;
    line_id text;
    item_id text;
    units numeric;
    amount numeric;
    comparison numeric;
BEGIN
    FOR member IN
        SELECT data, pos FROM jsonb_array_elements(snapshot->'items') WITH ORDINALITY AS a(data, pos)
    LOOP
        line := member.data;
        line_id := shop.uid('ordli_');
        item_id := shop.uid('ordit_');
        units := (line->>'quantity')::numeric;
        amount := trim_scale((line->>'unit_price')::numeric / 100);
        comparison := trim_scale((line->>'compare_at_unit_price')::numeric / 100);
        INSERT INTO public.order_line_item (id, title, product_id, variant_id, unit_price, raw_unit_price,
            compare_at_unit_price, raw_compare_at_unit_price, metadata, is_custom_price)
        VALUES (line_id, line->>'title', line->>'_product', line->>'_variant', amount, shop.raw(amount),
            comparison, shop.raw(comparison), nullif(line->'metadata', 'null'),
            line->>'_product' IS NULL OR (line->>'_base_price')::numeric IS DISTINCT FROM amount * 100);
        INSERT INTO public.order_item (id, order_id, version, item_id, quantity, raw_quantity, unit_price,
            raw_unit_price, compare_at_unit_price, raw_compare_at_unit_price, fulfilled_quantity, shipped_quantity,
            return_requested_quantity, return_received_quantity, return_dismissed_quantity, written_off_quantity,
            metadata)
        VALUES (item_id, placed.id, placed.version, line_id, units, shop.raw(units), amount, shop.raw(amount),
            comparison, shop.raw(comparison), 0, 0, 0, 0, 0, 0,
            (line - ARRAY['action_id', 'quantity', 'unit_price', 'compare_at_unit_price', 'metadata',
                          'title', '_product', '_variant', 'variant_id'])
                || jsonb_build_object('position', member.pos));
        UPDATE public.order_line_item SET totals_id = item_id WHERE id = line_id;
    END LOOP;

    FOR line IN SELECT data FROM jsonb_array_elements(snapshot->'shipping_methods') AS a(data)
    LOOP
        line_id := shop.uid('ordsm_');
        amount := trim_scale((line->>'amount')::numeric / 100);
        INSERT INTO public.order_shipping_method (id, name, description, amount, raw_amount,
            shipping_option_id, data, metadata, is_custom_amount)
        VALUES (line_id, line->>'name', nullif(line->'description', 'null'), amount, shop.raw(amount),
            line->>'_shipping_option_id',
            line - ARRAY['action_id', 'amount', 'name', 'description', '_shipping_option_id', 'metadata'],
            nullif(line->'metadata', 'null'), line->>'custom_amount' IS NOT NULL);
        INSERT INTO public.order_shipping (id, order_id, version, shipping_method_id)
        VALUES (shop.uid('ordsh_'), placed.id, placed.version, line_id);
    END LOOP;

    -- This Medusa link has no version column. Its live rows belong to the committed snapshot.
    UPDATE public.order_promotion l SET deleted_at = now(), updated_at = now()
    WHERE l.order_id = placed.id AND l.deleted_at IS NULL AND NOT EXISTS (
        SELECT FROM jsonb_array_elements_text(snapshot->'promo_codes') AS codes(code)
        WHERE shop.draft_promotion_id(placed.metadata->>'tenant', codes.code) = l.promotion_id
    );
    INSERT INTO public.order_promotion (id, order_id, promotion_id)
    SELECT shop.uid('ordprom_'), placed.id, shop.draft_promotion_id(placed.metadata->>'tenant', codes.code)
    FROM jsonb_array_elements_text(shop.draft_promo_codes(placed.metadata->>'tenant', snapshot)) AS codes(code)
    ON CONFLICT (order_id, promotion_id) DO UPDATE SET deleted_at = NULL, updated_at = now();
END $$;

CREATE FUNCTION shop.draft_check_details(doc jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF EXISTS (
        SELECT FROM jsonb_each(doc)
        WHERE CASE
            WHEN key IN ('subject', 'customer_id', 'sales_channel_id', 'region_id') THEN
                jsonb_typeof(value) <> 'string' OR value#>>'{}' !~ '^[a-zA-Z0-9_:-]{1,64}$'
            WHEN key IN ('email', 'currency_code', 'locale') THEN
                jsonb_typeof(value) <> 'string' OR octet_length(value#>>'{}') NOT BETWEEN 1 AND
                    CASE key WHEN 'email' THEN 320 WHEN 'locale' THEN 35 ELSE 8 END
            WHEN key IN ('shipping_address', 'billing_address', 'metadata') THEN value <> 'null'
                AND jsonb_typeof(value) <> 'object'
            WHEN key = 'no_notification_order' THEN jsonb_typeof(value) <> 'boolean'
            WHEN key = 'status' THEN value <> '"completed"'
            ELSE false
        END
    ) THEN PERFORM shop.reject(400); END IF;
END $$;

CREATE FUNCTION shop.draft_fields(body jsonb) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    query jsonb;
BEGIN
    IF NOT body ? 'fields' THEN RETURN NULL; END IF;
    IF jsonb_typeof(body->'fields') <> 'string' THEN PERFORM shop.reject(400); END IF;
    -- Form decoders may represent an unescaped leading plus as a space.
    query := jsonb_build_object('fields', replace(replace(body->>'fields', ' ', '+'),
        'promotions.code', 'promotions'));
    RETURN shop.owner_projection(query, ARRAY['id','status','subject','version','order_id',
        'created_at','updated_at','email','region_id','currency_code','customer_id','locale',
        'sales_channel_id','shipping_address','billing_address','no_notification_order','subtotal',
        'metadata','items','shipping_methods','promo_codes','promotions'], 'items',
        ARRAY['id','title','metadata','quantity','unit_price','compare_at_unit_price','variant_id']);
END $$;

CREATE FUNCTION shop.draft_project(doc jsonb, picked text[]) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF picked IS NULL THEN RETURN doc; END IF;
    IF 'promotions' = ANY(picked) THEN
        doc := doc || jsonb_build_object('promotions', coalesce((
            SELECT jsonb_agg(jsonb_build_object('code', code) ORDER BY n)
            FROM jsonb_array_elements_text(doc->'promo_codes') WITH ORDINALITY AS codes(code,n)
            WHERE code IS NOT NULL), '[]'::jsonb));
    END IF;
    RETURN shop.owner_project(doc, picked, 'items');
END $$;

CREATE FUNCTION shop.api_drafts_list(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    page_limit integer;
    page_offset integer;
    filters jsonb := body - ARRAY['limit', 'offset', 'order'];
    ordering text := coalesce(body->>'order', '-created_at');
    picked text[] := shop.draft_fields(body);
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR ordering NOT IN ('created_at','-created_at','id','-id')
       OR filters - ARRAY['id', 'q', 'status', 'customer_id', 'region_id', 'sales_channel_id', 'fields'] <> '{}'
       OR (body ? 'limit' AND coalesce(body->>'limit', '') !~ '^[0-9]{1,3}$')
       OR (body ? 'offset' AND coalesce(body->>'offset', '') !~ '^[0-9]{1,5}$') THEN
        PERFORM shop.reject(400);
    END IF;
    page_limit := coalesce((body->>'limit')::integer, 20);
    page_offset := coalesce((body->>'offset')::integer, 0);
    IF page_limit > 100 OR page_offset > 10000 THEN PERFORM shop.reject(400); END IF;

    RETURN (
        WITH visible AS MATERIALIZED (
            SELECT o AS placed, c AS change, o.created_at, o.id
            FROM public."order" o
            LEFT JOIN LATERAL shop.draft_active(o) c ON c.id IS NOT NULL
            WHERE o.metadata->>'tenant' = t AND (o.is_draft_order OR o.metadata->>'draft_converted' = 'true')
              AND o.deleted_at IS NULL
              AND (NOT filters ? 'id' OR o.id = filters->>'id' OR filters->'id' ? o.id)
              AND (NOT filters ? 'customer_id' OR o.metadata->>'draft_customer' = filters->>'customer_id'
                   OR filters->'customer_id' ? (o.metadata->>'draft_customer'))
              AND (NOT filters ? 'region_id' OR o.region_id = filters->>'region_id'
                   OR filters->'region_id' ? o.region_id)
              AND (NOT filters ? 'sales_channel_id' OR o.sales_channel_id = filters->>'sales_channel_id'
                   OR filters->'sales_channel_id' ? o.sales_channel_id)
              AND (NOT filters ? 'q' OR strpos(lower(concat_ws(' ', o.id, o.email, o.metadata->>'subject')),
                   lower(filters->>'q')) > 0)
              AND (NOT filters ? 'status' OR filters->>'status' = CASE c.status
                   WHEN 'pending' THEN 'editing' WHEN 'requested' THEN 'requested'
                   ELSE CASE WHEN o.is_draft_order THEN 'open' ELSE 'completed' END END)
        ), ranked AS (
            SELECT v.*, row_number() OVER (ORDER BY
                CASE WHEN ordering = 'created_at' THEN v.created_at END,
                CASE WHEN ordering = '-created_at' THEN v.created_at END DESC,
                CASE WHEN ordering = '-id' THEN v.id END DESC, v.id) AS position
            FROM visible v
        ), page AS (
            SELECT coalesce(jsonb_agg(shop.draft_project(shop.draft_edit_document(p.placed, p.change)->'draft_order', picked)
                ORDER BY p.position), '[]') AS rows
            FROM (SELECT * FROM ranked ORDER BY position LIMIT page_limit OFFSET page_offset) p
        )
        SELECT jsonb_build_object('drafts', rows, 'draft_orders', rows,
            'count', (SELECT count(*) FROM visible), 'limit', page_limit, 'offset', page_offset) FROM page
    );
END $$;

CREATE FUNCTION shop.api_drafts_get(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE placed public."order";
    picked text[] := shop.draft_fields(body);
    result jsonb;
BEGIN
    IF body - 'fields' <> '{}' THEN PERFORM shop.reject(400); END IF;
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
      AND (o.is_draft_order OR o.metadata->>'draft_converted' = 'true');
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    result := shop.draft_edit_document(placed, shop.draft_active(placed));
    IF picked IS NULL THEN RETURN result; END IF;
    RETURN jsonb_build_object('draft', shop.draft_project(result->'draft', picked),
        'draft_order', shop.draft_project(result->'draft_order', picked),
        'draft_order_preview', shop.draft_project(result->'draft_order_preview', picked));
END $$;

CREATE FUNCTION shop.api_drafts_create(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    selected_customer public.customer;
    area public.region;
    subject_key text;
    customer_key text := body->>'customer_id';
    channel_key text;
    is_legacy boolean := body ? 'subject';
    items jsonb := '[]';
    ships jsonb := '[]';
    codes jsonb;
    line jsonb;
    resolved jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF is_legacy THEN
        IF body - ARRAY['subject', 'items'] <> '{}' OR NOT body ? 'items' THEN PERFORM shop.reject(400); END IF;
    ELSIF body - ARRAY['region_id', 'sales_channel_id', 'email', 'customer_id', 'shipping_address',
                      'billing_address', 'items', 'promo_codes', 'shipping_methods', 'currency_code',
                      'locale', 'metadata', 'status', 'no_notification_order'] <> '{}'
          OR NOT body ? 'region_id' THEN
        PERFORM shop.reject(400);
    END IF;
    PERFORM shop.draft_check_details(body);

    SELECT r.* INTO area FROM public.region r
    WHERE r.id = CASE WHEN is_legacy THEN 'reg_us' ELSE body->>'region_id' END
      AND r.deleted_at IS NULL AND (r.metadata->>'tenant' = t OR ((t = 'demo' OR is_legacy) AND r.id = 'reg_us'
           AND r.metadata->>'tenant' IS NULL));
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF body ? 'currency_code' AND body->>'currency_code' <> area.currency_code THEN PERFORM shop.reject(400); END IF;
    IF body ? 'sales_channel_id' THEN channel_key := shop.draft_channel(t, body->>'sales_channel_id'); END IF;
    IF customer_key IS NOT NULL THEN selected_customer := shop.draft_customer(t, customer_key); END IF;
    subject_key := coalesce(body->>'subject', selected_customer.metadata->>'subject', selected_customer.id,
        shop.uid('guest_'));

    IF body ? 'items' THEN
        IF jsonb_typeof(body->'items') <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->'items') > 20 THEN PERFORM shop.reject(400); END IF;
        FOR line IN SELECT value FROM jsonb_array_elements(body->'items')
        LOOP
            IF is_legacy AND (line - ARRAY['product_id', 'quantity'] <> '{}' OR NOT line ? 'product_id') THEN
                PERFORM shop.reject(400);
            END IF;
            IF line->'metadata' = 'null' THEN PERFORM shop.reject(400); END IF;
            resolved := shop.draft_line(t, area.currency_code, channel_key, line);
            IF resolved ? '_product' AND EXISTS (
                SELECT FROM jsonb_array_elements(items) prior WHERE prior->>'_product' = resolved->>'_product'
            ) THEN PERFORM shop.reject(CASE WHEN is_legacy THEN 400 ELSE 409 END); END IF;
            items := items || resolved;
        END LOOP;
    END IF;

    IF body ? 'shipping_methods' THEN
        IF jsonb_typeof(body->'shipping_methods') <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->'shipping_methods') > 1 THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->'shipping_methods') = 1 THEN
            line := body->'shipping_methods'->0;
            IF EXISTS (SELECT FROM jsonb_each(CASE WHEN jsonb_typeof(line) = 'object' THEN line ELSE '{}' END)
                       WHERE value = 'null') THEN PERFORM shop.reject(400); END IF;
            ships := jsonb_build_array(shop.draft_shipping(t, area.currency_code, line));
        END IF;
    END IF;
    codes := shop.draft_promo_codes(t, body);

    INSERT INTO public."order" (id, region_id, customer_id, sales_channel_id, status, is_draft_order,
        email, currency_code, shipping_address_id, billing_address_id, no_notification, metadata, locale)
    VALUES (shop.uid('draft_'), area.id, selected_customer.id, channel_key, 'draft', true,
        coalesce(body->>'email', selected_customer.email), area.currency_code,
        shop.draft_address(body->'shipping_address'), shop.draft_address(body->'billing_address'),
        (body->>'no_notification_order')::boolean,
        jsonb_build_object('tenant', t, 'subject', subject_key, 'draft_revision', 1,
            'draft_customer', coalesce(customer_key, body->>'subject'), 'draft_details', coalesce(body->'metadata', '{}')),
        body->>'locale')
    RETURNING * INTO placed;
    PERFORM shop.draft_commit_snapshot(placed, jsonb_build_object('items', items, 'shipping_methods', ships,
        'promo_codes', codes));
    RETURN shop.draft_edit_document(placed, NULL);
END $$;

CREATE FUNCTION shop.api_draft_update(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.draft_locked(t, rid);
    selected_customer public.customer;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'
       OR body - ARRAY['email', 'customer_id', 'sales_channel_id', 'shipping_address',
                       'billing_address', 'metadata', 'locale'] <> '{}' THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.draft_check_details(body);
    IF NOT placed.is_draft_order OR (shop.draft_active(placed)).id IS NOT NULL THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.draft_check_revision(placed);
    IF body ? 'customer_id' THEN selected_customer := shop.draft_customer(t, body->>'customer_id'); END IF;

    UPDATE public."order" o SET email = coalesce(body->>'email', o.email),
        customer_id = coalesce(selected_customer.id, o.customer_id),
        sales_channel_id = CASE WHEN body ? 'sales_channel_id' THEN shop.draft_channel(t, body->>'sales_channel_id')
                           ELSE o.sales_channel_id END,
        shipping_address_id = coalesce(shop.draft_address(body->'shipping_address'), o.shipping_address_id),
        billing_address_id = coalesce(shop.draft_address(body->'billing_address'), o.billing_address_id),
        locale = coalesce(body->>'locale', o.locale),
        metadata = o.metadata || jsonb_build_object('draft_revision', shop.draft_revision(placed) + 1,
            'draft_details', coalesce(body->'metadata', o.metadata->'draft_details'),
            'draft_customer', coalesce(body->>'customer_id', o.metadata->>'draft_customer'),
            'subject', coalesce(selected_customer.metadata->>'subject', selected_customer.id, o.metadata->>'subject')),
        updated_at = now()
    WHERE o.id = placed.id RETURNING o.* INTO placed;
    RETURN shop.draft_edit_document(placed, NULL);
END $$;

CREATE FUNCTION shop.api_draft_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE placed public."order" := shop.draft_locked(t, rid);
BEGIN
    IF NOT placed.is_draft_order OR (shop.draft_active(placed)).id IS NOT NULL THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.draft_check_revision(placed);
    UPDATE public."order" o SET status = 'canceled', canceled_at = now(), deleted_at = now(), updated_at = now()
    WHERE o.id = placed.id;
    RETURN jsonb_build_object('id', rid, 'object', 'draft-order', 'deleted', true);
END $$;

CREATE FUNCTION shop.api_draft_begin(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.draft_locked(t, rid);
    change public.order_change;
BEGIN
    IF NOT placed.is_draft_order OR (shop.draft_active(placed)).id IS NOT NULL THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.draft_check_revision(placed);
    INSERT INTO public.order_change (id, order_id, version, status, change_type, created_by, metadata)
    VALUES (shop.uid('ordch_'), placed.id, placed.version + 1, 'pending', 'draft_order_edit', who,
        shop.draft_snapshot(placed))
    RETURNING * INTO change;
    placed := shop.draft_bump(placed);
    RETURN shop.draft_edit_document(placed, change);
END $$;

CREATE FUNCTION shop.api_draft_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.draft_locked(t, rid);
    change public.order_change := shop.draft_edit(placed);
BEGIN
    PERFORM shop.draft_check_revision(placed);
    UPDATE public.order_change c SET status = 'canceled', canceled_by = who, canceled_at = now(), updated_at = now()
    WHERE c.id = change.id;
    placed := shop.draft_bump(placed);
    RETURN shop.draft_edit_document(placed, NULL) || jsonb_build_object('id', placed.id,
        'object', 'draft-order-edit', 'deleted', true);
END $$;

CREATE FUNCTION shop.api_draft_request(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.draft_locked(t, rid);
    change public.order_change := shop.draft_edit(placed);
BEGIN
    IF change.status <> 'pending' THEN PERFORM shop.reject(400); END IF;
    PERFORM shop.draft_check_revision(placed);
    UPDATE public.order_change c SET status = 'requested', requested_by = who, requested_at = now(), updated_at = now()
    WHERE c.id = change.id RETURNING c.* INTO change;
    placed := shop.draft_bump(placed);
    RETURN shop.draft_edit_document(placed, change);
END $$;

CREATE FUNCTION shop.api_draft_confirm(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.draft_locked(t, rid);
    change public.order_change := shop.draft_edit(placed);
BEGIN
    PERFORM shop.draft_check_revision(placed);
    UPDATE public."order" o SET version = change.version WHERE o.id = placed.id RETURNING o.* INTO placed;
    PERFORM shop.draft_commit_snapshot(placed, change.metadata);
    UPDATE public.order_change c SET status = 'confirmed', confirmed_by = who, confirmed_at = now(), updated_at = now()
    WHERE c.id = change.id;
    UPDATE public.order_change_action a SET applied = true, updated_at = now()
    WHERE a.order_change_id = change.id AND a.deleted_at IS NULL;
    placed := shop.draft_bump(placed);
    RETURN shop.draft_edit_document(placed, NULL);
END $$;

CREATE FUNCTION shop.api_draft_convert(t text, who text, rid text, sub_id text, third_id text, body jsonb) RETURNS jsonb
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.draft_locked(t, rid);
    snapshot jsonb;
    subtotal numeric;
    discount numeric := 0;
    shipping numeric;
    tax numeric;
    total numeric;
    inventory jsonb;
    charge record;
    cumulative_discount numeric;
    applied_discount numeric := 0;
    coupon text;
    promo_minimum numeric;
    promo_cap numeric;
BEGIN
    IF NOT placed.is_draft_order OR (shop.draft_active(placed)).id IS NOT NULL THEN PERFORM shop.reject(409); END IF;
    PERFORM shop.draft_check_revision(placed);

    snapshot := shop.draft_snapshot(placed);
    IF jsonb_array_length(snapshot->'items') = 0 THEN PERFORM shop.reject(409); END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(snapshot->'items') a WHERE a->>'_product' IS NULL) THEN
        PERFORM shop.reject(400);
    END IF;
    inventory := shop.allocate_stock(t, NULL, shop.order_stock_demand(t, placed.id, placed.version, true),
        reserve_for => placed.id);

    subtotal := shop.draft_amount(snapshot);
    shipping := coalesce((snapshot->'shipping_methods'->0->>'amount')::numeric, 0);
    coupon := snapshot->'promo_codes'->>0;
    IF coupon IS NOT NULL THEN
        SELECT CASE m.type WHEN 'percentage' THEN trunc(m.value * subtotal / 100)
            WHEN 'fixed' THEN m.value END,
            coalesce((p.metadata#>>'{_bloodline,minimum}')::numeric, 0),
            nullif((p.metadata#>>'{_bloodline,cap}')::numeric, 0)
        INTO discount, promo_minimum, promo_cap
        FROM public.promotion_application_method m
        JOIN public.promotion p ON p.id = m.promotion_id
        WHERE m.promotion_id = shop.draft_promotion_id(t, coupon) AND m.deleted_at IS NULL
          AND m.target_type = 'order' AND (m.currency_code IS NULL OR m.currency_code = placed.currency_code)
        ORDER BY m.id LIMIT 1;
        IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
        IF promo_minimum > subtotal THEN PERFORM shop.reject(400); END IF;
        discount := least(subtotal - promo_minimum, greatest(0, discount), coalesce(promo_cap, subtotal));
    END IF;
    tax := round((subtotal - discount) * 0.05);
    total := subtotal - discount + tax + shipping;

    UPDATE public."order" o SET status = 'pending', is_draft_order = false,
        display_id = nextval('public.order_display_id_seq'),
        metadata = o.metadata || jsonb_build_object('status', 'placed', 'draft_converted', true, 'stock_reserved', true,
            'draft_revision', shop.draft_revision(placed) + 1,
            'details', jsonb_build_object('coupon', coupon),
            'checkout_inventory', inventory,
            'quote', jsonb_build_object('subtotal', subtotal, 'discount', discount, 'tax', tax,
                'shipping', shipping, 'total', total, 'currency', o.currency_code,
                'delivery', snapshot->'shipping_methods'->0->>'shipping_option_id')),
        updated_at = now()
    WHERE o.id = placed.id RETURNING o.* INTO placed;
    INSERT INTO public.order_summary (id, order_id, version, totals)
    VALUES ('ordsum_' || placed.id, placed.id, placed.version, shop.summary(total / 100, 0, 0));

    -- Keep the draft's committed shipping rows when materializing taxes and discounts.
    FOR charge IN
        SELECT i.item_id, sum(i.quantity * i.unit_price * 100) OVER (ORDER BY i.item_id) AS running_subtotal
        FROM public.order_item i WHERE i.order_id = placed.id AND i.version = placed.version AND i.deleted_at IS NULL
        ORDER BY i.item_id
    LOOP
        IF discount > 0 THEN
            cumulative_discount := round(discount * charge.running_subtotal / subtotal);
            IF cumulative_discount > applied_discount THEN
                INSERT INTO public.order_line_item_adjustment (id, item_id, code, amount, raw_amount, version)
                VALUES (shop.uid('ordadj_'), charge.item_id, coupon, (cumulative_discount - applied_discount) / 100,
                    shop.raw((cumulative_discount - applied_discount) / 100), placed.version);
            END IF;
            applied_discount := cumulative_discount;
        END IF;
        IF tax > 0 THEN
            INSERT INTO public.order_line_item_tax_line (id, item_id, code, rate, raw_rate)
            VALUES (shop.uid('ordtax_'), charge.item_id, 'sales', tax * 100 / (subtotal - discount),
                shop.raw(tax * 100 / (subtotal - discount)));
        END IF;
    END LOOP;

    PERFORM shop.event(t, placed.metadata->>'subject', placed.id, 'order.placed');
    RETURN shop.order_get(t, placed.metadata->>'subject', placed.id, '{}');
END $$;
