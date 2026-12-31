GRANT SELECT ON public.order_change, public.order_change_action TO shop;
GRANT INSERT (id, order_id, version, description, status, internal_note, created_by, requested_by,
    requested_at, change_type, metadata) ON public.order_change TO shop;
GRANT UPDATE (status, confirmed_by, confirmed_at, declined_by, declined_at, canceled_by, canceled_at,
    updated_at) ON public.order_change TO shop;
GRANT INSERT (id, order_id, version, order_change_id, reference, reference_id, action, details)
    ON public.order_change_action TO shop;
GRANT UPDATE (applied, updated_at) ON public.order_change_action TO shop;
GRANT USAGE ON SEQUENCE public.order_change_action_ordering_seq TO shop;
GRANT UPDATE (email) ON public."order" TO shop;

CREATE FUNCTION shop.owner_order(t text, rid text) RETURNS public."order"
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE placed public."order";
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN placed;
END;
$$;

-- Storefront settlement records its result on the locked order row.
CREATE FUNCTION shop.owner_transfer_record(placed public."order", actor text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    state text := placed.metadata->'transfer'->>'status';
    recorded text := placed.metadata->>'transfer_change_id';
BEGIN
    IF recorded IS NULL OR state IS NULL OR state NOT IN ('accepted', 'declined', 'cancelled') THEN
        RETURN;
    END IF;
    UPDATE public.order_change c SET
        status = CASE state WHEN 'accepted' THEN 'confirmed' WHEN 'declined' THEN 'declined' ELSE 'canceled' END,
        confirmed_at = CASE WHEN state = 'accepted' THEN placed.updated_at END,
        confirmed_by = CASE WHEN state = 'accepted' THEN coalesce(actor,placed.metadata->>'subject') END,
        declined_at = CASE WHEN state = 'declined' THEN placed.updated_at END,
        declined_by = CASE WHEN state = 'declined' THEN placed.metadata->'transfer'->>'to_subject' END,
        canceled_at = CASE WHEN state = 'cancelled' THEN placed.updated_at END,
        canceled_by = CASE WHEN state = 'cancelled' THEN coalesce(actor, placed.metadata->>'subject') END,
        updated_at = placed.updated_at
    WHERE c.id = recorded AND c.order_id = placed.id AND c.change_type = 'transfer'
      AND c.created_at = (placed.metadata->'transfer'->>'created_at')::timestamptz
      AND c.status = 'requested' AND c.deleted_at IS NULL;

    IF FOUND AND state = 'accepted' THEN
        UPDATE public.order_change_action a SET applied = true, updated_at = placed.updated_at
        WHERE a.order_change_id = recorded AND a.order_id = placed.id AND a.action = 'TRANSFER_CUSTOMER'
          AND a.deleted_at IS NULL;
        -- update_order_email is an acceptance effect: a withdrawn offer must leave the address alone.
        UPDATE public."order" o SET email = a.details->>'new_email', updated_at = CURRENT_TIMESTAMP
        FROM public.order_change_action a
        WHERE o.id = placed.id AND a.order_change_id = recorded AND a.order_id = placed.id
          AND a.action = 'TRANSFER_CUSTOMER' AND a.deleted_at IS NULL
          AND a.details->>'update_order_email' = 'true'
          AND nullif(a.details->>'new_email','') IS NOT NULL
          AND o.email IS DISTINCT FROM a.details->>'new_email';
    END IF;
END;
$$;

CREATE FUNCTION shop.owner_offer(t text, who text, rid text, body jsonb, guest boolean)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    address text := body->>'email';
    recipient text := body->>'customer_id';
    target public.customer;
    mail text;
    original text;
    notes jsonb := '{}'::jsonb;
    note_name text;
    note text;
    stamp boolean := body->'update_order_email' = 'true'::jsonb;
    new_id text := shop.uid('ordch_');
    offer jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN PERFORM shop.reject(400); END IF;
    IF guest THEN
        IF body - ARRAY['email', 'description', 'internal_note'] <> '{}'::jsonb
           OR jsonb_typeof(body->'email') IS DISTINCT FROM 'string'
           OR octet_length(address) > 254
           OR address COLLATE "C" !~ '^[^@[:space:]]+@[^@.[:space:]][^@[:space:]]*[.][^@.[:space:]][^@[:space:]]*$'
           OR right(address, 1) = '.' THEN PERFORM shop.reject(400); END IF;
    ELSE
        IF body - ARRAY['customer_id', 'description', 'internal_note', 'update_order_email'] <> '{}'::jsonb
           OR jsonb_typeof(body->'customer_id') IS DISTINCT FROM 'string'
           OR recipient COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
           OR (body ? 'update_order_email'
               AND jsonb_typeof(body->'update_order_email') IS DISTINCT FROM 'boolean') THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    FOREACH note_name IN ARRAY ARRAY['description', 'internal_note'] LOOP
        IF body ? note_name THEN
            note := body->>note_name;
            IF jsonb_typeof(body->note_name) IS DISTINCT FROM 'string'
               OR btrim(note) = '' OR octet_length(note) > 512
               OR note COLLATE "C" ~ '[[:cntrl:]]' THEN PERFORM shop.reject(400); END IF;
            notes := notes || jsonb_build_object(note_name, note);
        END IF;
    END LOOP;

    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND o.deleted_at IS NULL AND NOT o.is_draft_order FOR UPDATE OF o;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF placed.status = 'canceled' OR placed.metadata->>'status' = 'cancelled' THEN
        PERFORM shop.reject(409);
    END IF;
    original := placed.metadata->>'subject';
    IF guest THEN
        PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('guest-transfer', t, lower(address))::text, 0));
        SELECT c.* INTO target FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND lower(c.email) = lower(address) AND c.deleted_at IS NULL
        ORDER BY c.has_account DESC, c.created_at, c.id LIMIT 1 FOR SHARE;
        IF placed.customer_id = target.id OR lower(placed.email) = lower(address) THEN
            RAISE SQLSTATE 'BC436' USING MESSAGE = coalesce(placed.customer_id, 'null');
        END IF;
        IF target.has_account THEN RAISE SQLSTATE 'BC437' USING MESSAGE = address; END IF;
        IF target.id IS NULL THEN
            recipient := shop.api_post_customers(t,who,'','','',
                jsonb_build_object('email',address))#>>'{customer,id}';
            target := shop.admin_customer_find(t, recipient);
        END IF;
        recipient := target.id;
        stamp := true;
    ELSE
        SELECT c.* INTO target FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
          AND (c.id = recipient OR c.metadata->>'subject' = recipient)
        ORDER BY (c.id = recipient) DESC LIMIT 1 FOR SHARE;
        IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
        IF NOT target.has_account THEN RAISE SQLSTATE 'BC433' USING MESSAGE = target.email; END IF;
        recipient := target.metadata->>'subject';
        IF nullif(recipient,'') IS NULL THEN PERFORM shop.reject(404); END IF;
    END IF;
    mail := coalesce(address, target.email);
    IF recipient = original THEN PERFORM shop.reject(400); END IF;
    IF placed.metadata->'transfer'->>'status' = 'pending' THEN PERFORM shop.reject(409); END IF;

    PERFORM shop.owner_transfer_record(placed);
    PERFORM shop.event(t, who, rid, 'transfer.requested');
    INSERT INTO public.order_change
        (id, order_id, version, description, status, internal_note, created_by,
         requested_by, requested_at, change_type, metadata)
    VALUES (new_id, rid, placed.version, notes->>'description', 'requested', notes->>'internal_note',
            who, who, CURRENT_TIMESTAMP, 'transfer',
            jsonb_build_object('owner_event_seq', currval('shop.event_seq')));
    INSERT INTO public.order_change_action
        (id, order_id, version, order_change_id, reference, reference_id, action, details)
    VALUES (shop.uid('ordchact_'), rid, placed.version + 1, new_id, 'customer', target.id,
            'TRANSFER_CUSTOMER', jsonb_build_object('from_subject', original, 'to_subject', recipient,
                'original_email', placed.email, 'new_email', mail, 'update_order_email', coalesce(stamp, false)));

    offer := jsonb_build_object('order_id', rid, 'from_subject', original, 'to_subject', recipient,
        'to_email', address, 'status', 'pending', 'notes', notes, 'created_at', CURRENT_TIMESTAMP);
    UPDATE public."order" o SET
        metadata = o.metadata || jsonb_build_object('transfer', offer,
            'transfer_customer_id', target.id, 'transfer_change_id', new_id),
        email = CASE WHEN guest THEN mail ELSE o.email END,
        updated_at = CURRENT_TIMESTAMP
    WHERE o.id = rid RETURNING o.* INTO placed;
    IF guest THEN
        offer := offer || jsonb_build_object('status','accepted');
        UPDATE public."order" o SET customer_id = target.id,
            metadata = (o.metadata - 'transfer_customer_id') || jsonb_build_object(
                'subject',recipient,'payment_subject',coalesce(o.metadata->>'payment_subject',original),
                'transfer',offer)
        WHERE o.id = rid RETURNING o.* INTO placed;
        PERFORM shop.owner_transfer_record(placed, who);
        PERFORM shop.event(t, who, rid, 'transfer.accepted');
    END IF;
    RETURN jsonb_build_object('order', (shop.order_document(placed, true) - 'items') ||
        jsonb_build_object('email', placed.email, 'transfer', offer));
END;
$$;

-- An offer against a genuinely guest-owned order can only be accepted by that guest, so the admin
-- request mails the approval credential to the order's original address and keeps only its digest.
CREATE FUNCTION shop.api_orderowner_transfer(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    offer jsonb := shop.owner_offer(t, who, rid, body, false);
    placed public."order";
    code text;
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL
      AND NOT o.is_draft_order AND o.metadata->'transfer'->>'status' = 'pending'
      AND o.metadata->'transfer'->>'from_subject' = o.metadata->>'subject'
    FOR UPDATE OF o;
    IF NOT FOUND OR nullif(placed.email,'') IS NULL OR EXISTS (
        SELECT FROM public.customer c WHERE c.id = placed.customer_id AND c.has_account
          AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
    ) THEN RETURN offer; END IF;

    code := shop.uid('') || shop.uid('');
    UPDATE public."order" o SET metadata = o.metadata || jsonb_build_object(
        'guest_approval', encode(sha256(convert_to(code,'UTF8')),'hex'))
    WHERE o.id = rid;
    PERFORM critical.queue_guest_approval(t, rid, code);
    RETURN offer;
END;
$$;

CREATE FUNCTION shop.api_orderowner_transfer_guest(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql SET search_path = pg_catalog AS $$
    SELECT shop.owner_offer(t, who, rid, body, true);
$$;

CREATE FUNCTION shop.api_orderowner_transfer_cancel(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    offer jsonb;
BEGIN
    IF body IS DISTINCT FROM '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    UPDATE public."order" o SET
        metadata = jsonb_set(o.metadata - ARRAY['transfer_customer_id','guest_approval'], '{transfer,status}', '"cancelled"'),
        updated_at = CURRENT_TIMESTAMP
    WHERE o.id = rid AND o.metadata->>'tenant' = t
      AND NOT o.is_draft_order AND o.deleted_at IS NULL
      AND o.metadata->'transfer'->>'status' = 'pending'
      AND o.metadata->'transfer'->>'from_subject' = o.metadata->>'subject'
    RETURNING o.* INTO placed;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    PERFORM shop.owner_transfer_record(placed, who);
    offer := placed.metadata->'transfer' || jsonb_build_object(
        'to_email', placed.metadata->'transfer'->'to_email',
        'notes', coalesce(placed.metadata->'transfer'->'notes', '{}'::jsonb));
    PERFORM shop.event(t, who, rid, 'transfer.cancelled');
    RETURN jsonb_build_object('order', (shop.order_document(placed, true) - 'items') ||
        jsonb_build_object('email', placed.email, 'transfer', offer));
END;
$$;

CREATE FUNCTION shop.owner_filter(body jsonb, field text, shape text)
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    values_json jsonb := body->field;
    seen text[];
BEGIN
    IF values_json IS NULL THEN RETURN '{}'::text[]; END IF;
    IF jsonb_typeof(values_json) = 'string' THEN
        values_json := jsonb_build_array(values_json);
    END IF;
    IF jsonb_typeof(values_json) IS DISTINCT FROM 'array'
       OR jsonb_array_length(values_json) NOT BETWEEN 1 AND 32 THEN PERFORM shop.reject(400); END IF;
    IF EXISTS (SELECT FROM jsonb_array_elements(values_json) v
               WHERE jsonb_typeof(v) IS DISTINCT FROM 'string' OR (v #>> '{}') COLLATE "C" !~ shape)
       THEN PERFORM shop.reject(400); END IF;
    SELECT array_agg(DISTINCT v) INTO seen FROM jsonb_array_elements_text(values_json) v;
    RETURN seen;
END;
$$;

CREATE FUNCTION shop.owner_projection(body jsonb, base text[], nested text, child text[])
RETURNS text[] LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    asked text[];
    path text;
    clean text;
    seen text[] := '{}';
    additive boolean := true;
BEGIN
    IF NOT body ? 'fields' THEN RETURN base; END IF;
    IF jsonb_typeof(body->'fields') IS DISTINCT FROM 'string'
       OR octet_length(body->>'fields') NOT BETWEEN 1 AND 1024 THEN PERFORM shop.reject(400); END IF;
    asked := string_to_array(body->>'fields', ',');
    IF cardinality(asked) > 48 THEN PERFORM shop.reject(400); END IF;
    FOREACH path IN ARRAY asked LOOP
        clean := regexp_replace(path, '^[+* ]', '');
        additive := additive AND path <> clean;
        IF clean = ANY(seen) OR NOT (
            clean = ANY(base) OR clean LIKE nested || '.%' AND split_part(clean, '.', 2) = ANY(child)
            AND regexp_count(clean, '[.]') = 1
        ) THEN PERFORM shop.reject(400); END IF;
        seen := array_append(seen, clean);
    END LOOP;
    IF additive THEN RETURN base || seen; END IF;
    RETURN seen;
END;
$$;

CREATE FUNCTION shop.owner_project(doc jsonb, picked text[], nested text)
RETURNS jsonb LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_object_agg(key, CASE WHEN key = nested AND NOT key = ANY(picked) THEN
        CASE jsonb_typeof(value)
            WHEN 'object' THEN (SELECT coalesce(jsonb_object_agg(k, v), '{}'::jsonb)
                FROM jsonb_each(value) f(k,v) WHERE (nested || '.' || k) = ANY(picked))
            WHEN 'array' THEN (SELECT coalesce(jsonb_agg((
                SELECT coalesce(jsonb_object_agg(k, v), '{}'::jsonb)
                FROM jsonb_each(el.doc) f(k,v) WHERE (nested || '.' || k) = ANY(picked)
            ) ORDER BY el.n), '[]'::jsonb) FROM jsonb_array_elements(value) WITH ORDINALITY el(doc,n))
        END ELSE value END), '{}'::jsonb)
    FROM jsonb_each(doc) f WHERE key = ANY(picked)
       OR key = nested AND EXISTS (SELECT FROM unnest(picked) p WHERE p LIKE nested || '.%');
$$;

CREATE FUNCTION shop.owner_change_row(placed public."order", change public.order_change)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT (to_jsonb(change) - 'metadata') || jsonb_build_object(
        'id', CASE WHEN change.change_type = 'bloodline_edit' THEN change.metadata->>'external_id' ELSE change.id END,
        'change_type', CASE WHEN change.change_type = 'bloodline_edit' THEN 'edit' ELSE change.change_type END,
        'description', CASE WHEN change.change_type = 'bloodline_edit' THEN change.internal_note ELSE change.description END,
        'metadata', CASE WHEN change.change_type = 'bloodline_edit' THEN NULL
            ELSE nullif(change.metadata - 'owner_event_seq', '{}'::jsonb) END,
        'status', coalesce(terminal.status, change.status),
        'confirmed_by', CASE WHEN terminal.status = 'confirmed' THEN terminal.actor ELSE change.confirmed_by END,
        'confirmed_at', CASE WHEN terminal.status = 'confirmed' THEN terminal.created_at ELSE change.confirmed_at END,
        'declined_by', CASE WHEN terminal.status = 'declined' THEN terminal.actor ELSE change.declined_by END,
        'declined_at', CASE WHEN terminal.status = 'declined' THEN terminal.created_at ELSE change.declined_at END,
        'canceled_by', CASE WHEN terminal.status = 'canceled' THEN terminal.actor ELSE change.canceled_by END,
        'canceled_at', CASE WHEN terminal.status = 'canceled' THEN terminal.created_at ELSE change.canceled_at END,
        'actions', (
            SELECT coalesce(jsonb_agg(
                (to_jsonb(a) - ARRAY['details','raw_amount','order_change_id']) ||
                jsonb_build_object(
                    'action', CASE WHEN a.details->>'removed' = 'true' THEN CASE a.details->>'type'
                            WHEN 'item' THEN 'remove_item' WHEN 'ship' THEN 'remove_ship' ELSE a.action END
                        WHEN a.action = 'ITEM_ADD' THEN 'add_item'
                        WHEN a.action = 'ITEM_UPDATE' THEN 'edit_item'
                        WHEN a.action = 'SHIPPING_ADD' THEN 'add_ship' ELSE a.action END,
                    'details', CASE WHEN a.action = 'TRANSFER_CUSTOMER' AND change.created_by = a.reference_id
                        THEN jsonb_build_object('original_email',a.details->'original_email')
                        ELSE CASE WHEN a.action = 'UPDATE_ORDER_PROPERTIES'
                                AND a.details->>'type' IN ('shipping_address','billing_address','email')
                            THEN a.details - ARRAY['token', 'action_id']
                            ELSE a.details - ARRAY['token', 'action_id', 'type'] END END,
                    'amount', trim_scale(a.amount * 100),
                    'applied', a.applied OR coalesce(terminal.status = 'confirmed', false),
                    'applied_at', CASE WHEN a.applied THEN a.updated_at
                        WHEN terminal.status = 'confirmed' THEN terminal.created_at END)
                ORDER BY a.ordering, a.id), '[]'::jsonb)
            FROM public.order_change_action a
            WHERE a.order_id = placed.id AND a.order_change_id = change.id AND a.deleted_at IS NULL
        ))
    FROM (VALUES (1)) as anchor(n)
    LEFT JOIN LATERAL (
        SELECT CASE n.trigger_type WHEN 'transfer.accepted' THEN 'confirmed'
                   WHEN 'transfer.declined' THEN 'declined' WHEN 'transfer.cancelled' THEN 'canceled' END AS status,
               n.data->>'actor' AS actor, n.created_at
        FROM public.notification n
        WHERE change.change_type = 'transfer' AND change.status = 'requested'
          AND n."to" = placed.metadata->>'tenant' AND n.channel = 'shop.outbox'
          AND n.resource_type = 'order' AND n.resource_id = placed.id AND n.deleted_at IS NULL
          AND (n.data->>'seq')::bigint > (change.metadata->>'owner_event_seq')::bigint
          AND n.trigger_type IN ('transfer.requested', 'transfer.cancelled', 'transfer.accepted', 'transfer.declined')
        ORDER BY (n.data->>'seq')::bigint LIMIT 1
    ) terminal ON true;
$$;

CREATE FUNCTION shop.api_get_orders_id_changes(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    placed public."order";
    base constant text[] := ARRAY['id','order_id','return_id','claim_id','exchange_id','version',
        'change_type','actions','description','status','internal_note','created_by','requested_by',
        'requested_at','confirmed_by','confirmed_at','declined_by','declined_reason','declined_at',
        'canceled_by','canceled_at','metadata','carry_over_promotions','no_notification',
        'created_at','updated_at','deleted_at'];
    children constant text[] := ARRAY['id','order_id','return_id','claim_id','exchange_id','ordering',
        'version','reference','reference_id','action','details','amount','internal_note','applied',
        'applied_at','created_at','updated_at','deleted_at'];
    date_fields constant text[] := ARRAY['created_at[$eq]','created_at[$ne]','created_at[$gt]',
        'created_at[$gte]','created_at[$lt]','created_at[$lte]'];
    picks text[];
    ids text[];
    states text[];
    kinds text[];
    doc jsonb;
    bound text;
    raw text;
BEGIN
    SELECT o.* INTO placed FROM public."order" o
    WHERE o.id = rid AND o.metadata->>'tenant' = t AND o.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF body - (ARRAY['fields','id','status','change_type'] || date_fields) <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    picks := shop.owner_projection(body, base, 'actions', children);
    ids := shop.owner_filter(body,'id','^[A-Za-z0-9_-]{1,64}$');
    states := shop.owner_filter(body,'status','^(pending|requested|confirmed|declined|canceled)$');
    kinds := shop.owner_filter(body,'change_type','^[A-Za-z0-9_-]{1,64}$');
    FOREACH bound IN ARRAY date_fields LOOP
        IF body ? bound THEN
            raw := body->>bound;
            IF jsonb_typeof(body->bound) IS DISTINCT FROM 'string' OR octet_length(raw) > 64
               OR raw COLLATE "C" !~ '^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])T([01][0-9]|2[0-3]):[0-5][0-9]:([0-5][0-9]|60)([.][0-9]+)?(Z|[-+]([01][0-5]|0[6-9]):[0-5][0-9])$' THEN
                PERFORM shop.reject(400);
            END IF;
            BEGIN
                PERFORM raw::timestamptz;
            EXCEPTION WHEN invalid_datetime_format OR datetime_field_overflow THEN
                PERFORM shop.reject(400);
            END;
        END IF;
    END LOOP;
    SELECT jsonb_build_object(
        'order_id', rid,
        'changes', (
            SELECT coalesce(jsonb_agg(to_jsonb(kept) ORDER BY kept.seq DESC), '[]'::jsonb)
            FROM (SELECT (n.data->>'seq')::bigint AS seq, n.trigger_type AS kind, n.created_at
                  FROM public.notification n
                  WHERE n."to" = t AND n.resource_id = rid AND n.resource_type = 'order'
                    AND n.channel = 'shop.outbox' AND n.deleted_at IS NULL
                  ORDER BY seq DESC LIMIT 100) kept),
        'order_changes', (
            SELECT coalesce(jsonb_agg(shop.owner_project(found.doc, picks, 'actions')
                ORDER BY found.created_at DESC, found.id DESC), '[]'::jsonb)
            FROM (
                SELECT c.id, c.created_at, view.doc
                FROM public.order_change c
                CROSS JOIN LATERAL (SELECT shop.owner_change_row(placed, c) AS doc) view
                WHERE c.order_id = rid AND c.deleted_at IS NULL
                  -- Withdrawn transfers remain available to an explicit status audit.
                  AND (cardinality(states) > 0 OR c.change_type IS DISTINCT FROM 'transfer'
                       OR view.doc->>'status' IS DISTINCT FROM 'canceled')
                  AND (cardinality(ids) = 0 OR view.doc->>'id' = ANY(ids))
                  AND (cardinality(states) = 0 OR view.doc->>'status' = ANY(states))
                  AND (cardinality(kinds) = 0 OR view.doc->>'change_type' = ANY(kinds))
                  AND (NOT body ? date_fields[1] OR c.created_at = (body->>date_fields[1])::timestamptz)
                  AND (NOT body ? date_fields[2] OR c.created_at <> (body->>date_fields[2])::timestamptz)
                  AND (NOT body ? date_fields[3] OR c.created_at > (body->>date_fields[3])::timestamptz)
                  AND (NOT body ? date_fields[4] OR c.created_at >= (body->>date_fields[4])::timestamptz)
                  AND (NOT body ? date_fields[5] OR c.created_at < (body->>date_fields[5])::timestamptz)
                  AND (NOT body ? date_fields[6] OR c.created_at <= (body->>date_fields[6])::timestamptz)
                ORDER BY c.created_at DESC, c.id DESC LIMIT 100
            ) found)
    ) INTO doc;
    RETURN doc;
END;
$$;

CREATE FUNCTION shop.api_get_orders_id_line_items(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.owner_order(t, rid);
    base constant text[] := ARRAY['id','order_id','item_id','version','item','history'];
    children constant text[] := ARRAY['id','product_id','variant_id','title','subtitle',
        'quantity','unit_price','discount','metadata','version'];
    picked text[];
    ids text[];
    goods text[];
    editions text[];
    result jsonb;
BEGIN
    IF body - ARRAY['fields','id','item_id','version'] <> '{}'::jsonb THEN PERFORM shop.reject(400); END IF;
    picked := shop.owner_projection(body, base, 'item', children) || ARRAY['item_id','version','history'];
    ids := shop.owner_filter(body,'id','^[A-Za-z0-9_:-]{1,128}$');
    goods := shop.owner_filter(body,'item_id','^[A-Za-z0-9_:-]{1,128}$');
    editions := shop.owner_filter(body,'version','^[0-9]{1,9}$');
    -- Editing may write a fresh snapshot row while keeping the variant identity.
    WITH candidate AS (
        SELECT i, l, p.metadata->>'external_id' AS external_id,
               min(i.version) OVER revision AS first_version,
               row_number() OVER (revision ORDER BY i.version DESC, i.id) AS rank
        FROM public.order_item i
        JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
        LEFT JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
        WHERE i.order_id = rid AND i.deleted_at IS NULL
          AND (cardinality(ids) = 0 OR i.id = ANY(ids) OR l.id = ANY(ids)
               OR p.metadata->>'external_id' = ANY(ids))
          AND (cardinality(goods) = 0 OR i.item_id = ANY(goods) OR p.metadata->>'external_id' = ANY(goods))
          AND (cardinality(editions) = 0 OR i.version = ANY(editions::integer[]))
        WINDOW revision AS (PARTITION BY coalesce(l.variant_id, l.product_id, i.item_id))
    ), latest AS (
        SELECT * FROM candidate WHERE rank = 1
        ORDER BY external_id, (i).item_id LIMIT 100
    )
    SELECT coalesce(jsonb_agg(shop.owner_project(jsonb_build_object(
        'id', (i).id, 'order_id', rid, 'item_id', (i).item_id, 'version', (i).version,
        'item', jsonb_build_object('id', (l).id, 'product_id', external_id,
            'variant_id', (l).variant_id, 'title', (l).title, 'subtitle', (l).subtitle,
            'quantity', trim_scale((i).quantity),
            'unit_price', trim_scale(coalesce((i).unit_price, (l).unit_price) * 100),
            'metadata', coalesce((l).metadata, '{}'::jsonb), 'version', (i).version),
        'history', jsonb_build_object('version', jsonb_build_object('from', first_version, 'to', (i).version))
    ), picked, 'item') ORDER BY external_id, (i).item_id), '[]'::jsonb) INTO result
    FROM latest;
    RETURN jsonb_build_object('order_id', rid, 'line_items', shop.order_document(placed, true)->'lines',
        'order_items', result);
END;
$$;

CREATE FUNCTION shop.api_get_orders_id_preview(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.owner_order(t, rid);
    change public.order_change;
    shown jsonb := shop.orders_ops_view(placed);
    quote jsonb := placed.metadata->'quote';
    change_doc jsonb;
    lines jsonb;
    subtotal numeric;
    shipping numeric;
    discount numeric;
    net numeric;
    tax numeric;
BEGIN
    IF body - ARRAY['fields','version'] <> '{}'::jsonb
       OR (body ? 'fields' AND (jsonb_typeof(body->'fields') IS DISTINCT FROM 'string' OR body->>'fields' = ''))
       OR (body ? 'version' AND (jsonb_typeof(body->'version') IS DISTINCT FROM 'string'
           OR body->>'version' !~ '^[0-9]{1,9}$')) THEN PERFORM shop.reject(400); END IF;

    SELECT c.* INTO change FROM public.order_change c
    WHERE c.order_id = rid AND c.deleted_at IS NULL
      AND ((c.change_type = 'bloodline_edit' AND c.status IN ('pending', 'requested'))
        OR (c.change_type = 'transfer' AND c.status = 'requested'
            AND c.id = placed.metadata->>'transfer_change_id'
            AND placed.metadata->'transfer'->>'status' = 'pending'
            AND c.created_at = (placed.metadata->'transfer'->>'created_at')::timestamptz))
    ORDER BY c.created_at DESC, c.id DESC LIMIT 1;

    IF FOUND THEN
        change_doc := shop.owner_change_row(placed, change);
        shown := shown || jsonb_build_object('order_change', change_doc - 'actions',
            'actions', change_doc->'actions');
        IF change.change_type = 'transfer' THEN
            shown := shown || jsonb_build_object('customer_id', placed.metadata->>'transfer_customer_id');
        END IF;
        IF change.change_type = 'bloodline_edit' THEN
            WITH staged AS (
                SELECT a.* FROM public.order_change_action a
                WHERE a.order_change_id = change.id AND a.order_id = rid AND a.deleted_at IS NULL
            ), merged AS (
                SELECT p.metadata->>'external_id' AS product_id, l.title, i.item_id AS id,
                    coalesce((a.details->>'quantity')::numeric, i.quantity) AS quantity,
                    coalesce((a.details->>'unit_price')::numeric, (coalesce(i.unit_price, l.unit_price) * 100)) AS unit_price,
                    l.metadata, NULL::text AS action_id
                FROM public.order_item i
                JOIN public.order_line_item l ON l.id = i.item_id AND l.deleted_at IS NULL
                LEFT JOIN public.product p ON p.id = l.product_id AND p.metadata->>'tenant' = t
                LEFT JOIN LATERAL (
                    SELECT a.details FROM staged a WHERE a.action = 'ITEM_UPDATE' AND a.reference_id = i.item_id
                    ORDER BY a.ordering DESC, a.id DESC LIMIT 1
                ) a ON true
                WHERE i.order_id = rid AND i.version = placed.version AND i.deleted_at IS NULL
                  AND a.details->>'removed' IS DISTINCT FROM 'true'
                UNION ALL
                SELECT a.details->>'product_id', a.details->>'title', a.reference_id,
                    (a.details->>'quantity')::numeric, (a.details->>'unit_price')::numeric,
                    NULL::jsonb, a.id
                FROM staged a WHERE a.action = 'ITEM_ADD' AND a.details->>'removed' IS DISTINCT FROM 'true'
            )
            SELECT coalesce(sum(m.quantity * m.unit_price), 0),
                coalesce(jsonb_agg(jsonb_build_object('product_id', m.product_id, 'title', m.title,
                    'quantity', trim_scale(m.quantity), 'unit_price', trim_scale(m.unit_price))
                    || CASE WHEN m.metadata IS NULL OR m.metadata = '{}'::jsonb THEN '{}'::jsonb
                            ELSE jsonb_build_object('metadata', m.metadata) END
                    || CASE WHEN m.action_id IS NULL THEN '{}'::jsonb
                            ELSE jsonb_build_object('action_id', m.action_id) END
                ORDER BY m.product_id, m.id), '[]'::jsonb),
                coalesce((SELECT a.amount * 100 FROM staged a
                    WHERE a.action = 'SHIPPING_ADD' AND a.details->>'removed' IS DISTINCT FROM 'true'
                    ORDER BY a.ordering DESC, a.id DESC LIMIT 1), (quote->>'shipping')::numeric)
            INTO subtotal, lines, shipping FROM merged m;
            discount := (quote->>'discount')::numeric;
            IF discount IS NULL OR shipping IS NULL OR subtotal < discount
               OR jsonb_array_length(lines) > 20 THEN PERFORM shop.reject(409); END IF;
            net := subtotal - discount;
            tax := round(net * 0.05);
            quote := quote || jsonb_build_object('subtotal', trim_scale(subtotal),
                'shipping', trim_scale(shipping), 'tax', tax, 'total', trim_scale(net + tax + shipping));
            shown := shown || jsonb_build_object('items', lines, 'lines', lines,
                'status', CASE WHEN shown->>'status' IN ('archived','completed') THEN shown->>'status'
                               ELSE change.metadata->>'requested' END);
        END IF;
    END IF;
    RETURN jsonb_build_object('order', shown || jsonb_build_object('quote', quote,
        'currency_code', placed.currency_code, 'subtotal', quote->'subtotal',
        'discount_total', quote->'discount', 'tax_total', quote->'tax',
        'shipping_total', quote->'shipping', 'total', quote->'total'));
END;
$$;

GRANT SELECT (id, order_id, cart_id, deleted_at) ON public.order_cart TO shop;
GRANT SELECT ON public.shipping_option, public.shipping_option_price_set, public.service_zone, public.geo_zone TO shop;

CREATE FUNCTION shop.api_get_orders_id_shipping_options(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    placed public."order" := shop.owner_order(t, rid);
    country text;
    address jsonb;
BEGIN
    address := shop.orders_ops_address(placed.shipping_address_id);
    IF address IS NULL THEN
        SELECT to_jsonb(a) INTO address
        FROM public.order_cart link
        JOIN public.cart c ON c.id = link.cart_id AND c.deleted_at IS NULL AND c.metadata->>'tenant' = t
        JOIN public.cart_address a ON a.id = c.shipping_address_id AND a.deleted_at IS NULL
        WHERE link.order_id = rid AND link.deleted_at IS NULL ORDER BY link.id LIMIT 1;
    END IF;
    country := lower(coalesce(address->>'country_code', address->>'country', placed.metadata#>>'{details,country}'));
    RETURN jsonb_build_object('order_id', rid, 'shipping_options', coalesce((
        SELECT jsonb_agg(jsonb_build_object('id', q.id, 'name', q.name, 'country', country,
                'currency', placed.currency_code, 'amount', q.amount,
                'insufficient_inventory', q.insufficient_inventory,
                'created_at', q.created_at, 'updated_at', q.updated_at) ORDER BY q.id)
        FROM (
            SELECT shop.shipping_option_external(t, o.id) AS id, o.name, o.created_at, o.updated_at,
                trim_scale(p.amount) AS amount, stock.short AS insufficient_inventory
            FROM public.shipping_option o
            JOIN LATERAL (
                SELECT p.amount FROM public.shipping_option_price_set link
                JOIN public.price p ON p.price_set_id = link.price_set_id AND p.deleted_at IS NULL
                    AND p.price_list_id IS NULL AND p.currency_code = placed.currency_code
                    AND coalesce(p.rules_count, 0) = 0
                WHERE link.shipping_option_id = o.id AND link.deleted_at IS NULL
                ORDER BY p.created_at, p.id LIMIT 1
            ) p ON true
            CROSS JOIN LATERAL (
                SELECT coalesce(array_agg(lf.stock_location_id), '{}'::text[]) AS sites
                FROM public.service_zone zone
                JOIN public.fulfillment_set fset ON fset.id = zone.fulfillment_set_id
                    AND fset.metadata->>'tenant' = t AND fset.deleted_at IS NULL
                JOIN public.location_fulfillment_set lf ON lf.fulfillment_set_id = fset.id
                    AND lf.deleted_at IS NULL
                JOIN shop.stock_locations(t, CASE WHEN placed.sales_channel_id IS NOT NULL
                    THEN ARRAY[placed.sales_channel_id] END) site ON site.location_id = lf.stock_location_id
                WHERE zone.id = o.service_zone_id AND zone.deleted_at IS NULL
            ) places
            CROSS JOIN LATERAL (
                -- The option's own locations must cover every component the order took, and the
                -- units this order already holds there count as covered: the flag answers whether
                -- this option could serve the order, so its reservation is not a shortage.
                SELECT EXISTS (
                    SELECT FROM (
                        SELECT want.item_id, sum(want.required) AS required
                        FROM shop.order_stock(placed) want
                        WHERE want.item_id IS NOT NULL
                        GROUP BY want.item_id
                    ) wanted
                    WHERE wanted.required > coalesce((
                        SELECT sum(greatest(live.stocked_quantity - live.reserved_quantity, 0) + (
                            SELECT coalesce(sum(held.consumed), 0) FROM shop.order_stock(placed) held
                            WHERE held.level_id = live.id AND held.item_id = live.inventory_item_id
                              AND held.consumed > 0))
                        FROM public.inventory_level live
                        WHERE live.deleted_at IS NULL AND live.location_id = ANY(places.sites)
                          AND live.inventory_item_id = wanted.item_id
                    ), 0)
                ) AS short
            ) stock
            WHERE o.deleted_at IS NULL AND o.metadata->>'tenant' = t AND (
                o.metadata->>'legacy_country' = country OR EXISTS (
                    SELECT FROM public.service_zone z
                    JOIN public.geo_zone g ON g.service_zone_id = z.id AND g.deleted_at IS NULL
                    WHERE z.id = o.service_zone_id AND z.deleted_at IS NULL AND g.country_code = country
                      AND (g.type = 'country' OR (
                          (g.province_code IS NULL OR lower(g.province_code) = lower(address->>'province'))
                          AND (g.city IS NULL OR lower(g.city) = lower(address->>'city'))
                          AND g.type IN ('province','city')
                      ))
                )
            )
            ORDER BY id LIMIT 100
        ) q
    ), '[]'::jsonb));
END;
$$;

CREATE FUNCTION shop.owner_export_csv(cells text[]) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT string_agg('"' || replace(regexp_replace(coalesce(value,''), '[[:cntrl:]]', '', 'g'), '"', '""')
        || '"', ',' ORDER BY position)
    FROM unnest(cells) WITH ORDINALITY AS cell(value, position);
$$;

CREATE FUNCTION shop.api_dataexports_orders(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    allowed constant text[] := ARRAY['id','subject','status','payment','currency','email','lines',
        'subtotal','discount','tax','shipping','total','metadata','updated_at','archived_at'];
    columns text[] := allowed;
    query jsonb := coalesce(nullif(current_setting('shop.query', true), '')::jsonb, '{}');
    query_fields text[];
    filters jsonb := coalesce(body->'filter', '{}');
    style text := coalesce(body->>'format', 'csv');
    batch integer := 200;
    seen integer;
    content text;
    export_id text := shop.uid('exp_');
    media text := CASE style WHEN 'csv' THEN 'text/csv' ELSE 'application/json' END;
    receipt jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['fields','filter','batch_size','format'] <> '{}'
       OR style NOT IN ('csv','json') OR (body ? 'format' AND jsonb_typeof(body->'format') <> 'string')
       OR jsonb_typeof(filters) IS DISTINCT FROM 'object'
       OR filters - ARRAY['id','subject','status','payment','currency'] <> '{}'
       OR jsonb_typeof(query) IS DISTINCT FROM 'object' OR query - 'fields' <> '{}' THEN
        PERFORM shop.reject(400);
    END IF;
    IF (SELECT count(*) FROM jsonb_object_keys(filters)) > 3 OR EXISTS (
        SELECT FROM jsonb_each(filters) f WHERE jsonb_typeof(f.value) <> 'string'
          OR octet_length(f.value #>> '{}') NOT BETWEEN 1 AND 64
          OR (f.value #>> '{}') COLLATE "C" ~ '[[:cntrl:]"]'
          OR strpos(f.value #>> '{}', chr(92)) > 0
    ) THEN PERFORM shop.reject(400); END IF;
    IF body ? 'batch_size' THEN
        IF jsonb_typeof(body->'batch_size') <> 'number' OR body->>'batch_size' !~ '^[0-9]{1,4}$'
           THEN PERFORM shop.reject(400); END IF;
        batch := (body->>'batch_size')::integer;
        IF batch NOT BETWEEN 1 AND 1000 THEN PERFORM shop.reject(400); END IF;
    END IF;
    IF query ? 'fields' THEN
        IF jsonb_typeof(query->'fields') <> 'string' OR octet_length(query->>'fields') > 1024
           THEN PERFORM shop.reject(400); END IF;
        query_fields := string_to_array(query->>'fields', ',');
        columns := query_fields;
    END IF;
    IF body ? 'fields' THEN
        IF jsonb_typeof(body->'fields') <> 'array' THEN PERFORM shop.reject(400); END IF;
        IF jsonb_array_length(body->'fields') NOT BETWEEN 1 AND cardinality(allowed)
            OR EXISTS (SELECT FROM jsonb_array_elements(body->'fields') v WHERE jsonb_typeof(v) <> 'string')
            THEN PERFORM shop.reject(400); END IF;
        columns := ARRAY(SELECT v FROM jsonb_array_elements_text(body->'fields') WITH ORDINALITY item(v,n) ORDER BY n);
        IF query_fields IS NOT NULL AND columns IS DISTINCT FROM query_fields THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF cardinality(columns) < 1 OR NOT columns <@ allowed
       OR cardinality(columns) <> (SELECT count(DISTINCT name) FROM unnest(columns) f(name)) THEN
        PERFORM shop.reject(400);
    END IF;

    WITH matched AS MATERIALIZED (
        SELECT o AS placed, o.id FROM public."order" o
        WHERE o.metadata->>'tenant' = t AND NOT o.is_draft_order AND o.deleted_at IS NULL
          AND (NOT filters ? 'id' OR o.id = filters->>'id')
          AND (NOT filters ? 'subject' OR o.metadata->>'subject' = filters->>'subject')
          AND (NOT filters ? 'status' OR o.metadata->>'status' = filters->>'status')
          AND (NOT filters ? 'currency' OR o.currency_code = filters->>'currency')
          AND (NOT filters ? 'payment' OR shop.order_payment(o) = filters->>'payment')
        ORDER BY o.id LIMIT batch + 1
    ), docs AS (
        SELECT id, jsonb_build_object('id', id, 'subject', (placed).metadata->>'subject',
            'status', (placed).metadata->>'status', 'payment', shop.order_payment(placed),
            'currency', (placed).currency_code, 'email', (placed).email,
            'lines', (SELECT count(*) FROM public.order_item i
                WHERE i.order_id = matched.id AND i.version = (placed).version AND i.deleted_at IS NULL),
            'metadata', coalesce((placed).metadata->'admin_metadata', '{}'::jsonb),
            'updated_at', extract(epoch FROM (placed).updated_at)::bigint,
            'archived_at', extract(epoch FROM ((placed).metadata->>'archived_at')::timestamptz)::bigint)
            || coalesce(((placed).metadata->'quote') - ARRAY['currency','delivery'], '{}'::jsonb) AS doc
        FROM matched
    )
    SELECT count(*), CASE style WHEN 'csv' THEN shop.owner_export_csv(columns)
        || coalesce(chr(10) || string_agg(shop.owner_export_csv(ARRAY(
            SELECT d.doc->>f.name FROM unnest(columns) WITH ORDINALITY f(name,n) ORDER BY f.n)),
            chr(10) ORDER BY d.id), '')
        ELSE coalesce(jsonb_agg((SELECT jsonb_object_agg(f.name, d.doc->f.name)
            FROM unnest(columns) f(name)) ORDER BY d.id), '[]'::jsonb)::text END
    INTO seen, content FROM docs d;
    IF seen > batch OR octet_length(content) > 65536 THEN PERFORM shop.reject(409); END IF;

    PERFORM shop.api_post_uploads(t, who, '', '', '', jsonb_build_object(
        'id', export_id, 'name', 'orders.' || style, 'media_type', media, 'content', content));
    receipt := jsonb_build_object('id', export_id, 'resource', 'orders', 'subject', who,
        'format', style, 'fields', columns, 'filter', filters, 'batch_size', batch,
        'row_count', seen, 'bytes', octet_length(content), 'artifact_id', export_id,
        'created_at', extract(epoch FROM CURRENT_TIMESTAMP)::bigint);
    INSERT INTO public.workflow_execution (id, workflow_id, transaction_id, execution, context, state)
    VALUES (export_id, 'bloodline.orders.data-export', export_id, receipt,
        jsonb_build_object('tenant', t, 'subject', who), 'done');
    RETURN jsonb_build_object('transaction_id', export_id, 'export', receipt);
END;
$$;
