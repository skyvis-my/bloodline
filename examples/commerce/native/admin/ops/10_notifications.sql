-- Feed notices store their tenant in the resource reference and their addressee in "to".
-- The resource type keeps these notices separate from lifecycle events and other Medusa messages.
GRANT SELECT (id, "to", channel, template, data, resource_id, resource_type,
    created_at, updated_at, deleted_at), INSERT (id, "to", channel, template,
    data, resource_id, resource_type, status) ON public.notification TO shop;

CREATE FUNCTION shop.notification_fields(raw text) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    allowed constant text[] := ARRAY['id','to','channel','template','data','title',
        'message','created_at','updated_at'];
    additive boolean := left(raw, 1) IN ('+', ' ');
    picked text[];
BEGIN
    IF raw = '' THEN RETURN allowed; END IF;
    picked := string_to_array(CASE WHEN additive THEN substr(raw, 2) ELSE raw END, ',');
    IF cardinality(picked) = 0 OR NOT allowed @> picked
       OR cardinality(picked) <> (SELECT count(DISTINCT name) FROM unnest(picked) AS x(name)) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN CASE WHEN additive THEN allowed ELSE picked END;
END $$;

CREATE FUNCTION shop.notification_doc(notice_id text, recipient text, delivery_channel text,
    template_name text, payload jsonb, made_at timestamptz, changed_at timestamptz,
    fields text[]) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_object_agg(key, value)
    FROM jsonb_each(jsonb_build_object('id', notice_id, 'to', recipient, 'channel', delivery_channel,
        'template', template_name, 'data', coalesce(payload, '{}'::jsonb), 'title', payload->>'title',
        'message', payload->>'message', 'created_at', made_at, 'updated_at', changed_at))
    WHERE key = ANY(fields);
$$;

CREATE FUNCTION shop.notification_token(value text, maximum integer, empty_allowed boolean) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT octet_length(value) <= maximum AND (empty_allowed OR value <> '')
        AND value !~ E'[\\x01-\\x1f\\x7f]';
$$;

CREATE FUNCTION shop.api_notifications_get(t text, who text, rid text, sub_id text, third_id text,
    body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    picked text[];
    result jsonb;
BEGIN
    IF rid = '' OR octet_length(rid) > 190 THEN PERFORM shop.reject(404); END IF;
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - 'fields' <> '{}'::jsonb
       OR (body ? 'fields' AND jsonb_typeof(body->'fields') <> 'string') THEN
        PERFORM shop.reject(400);
    END IF;
    picked := shop.notification_fields(coalesce(body->>'fields', ''));
    SELECT shop.notification_doc(n.id, n."to", n.channel, n.template,
        n.data, n.created_at, n.updated_at, picked) INTO result
    FROM public.notification n
    WHERE n.id = rid AND n.resource_type = 'shop.admin.notification'
        AND n.resource_id = t AND n.deleted_at IS NULL
        AND (n.channel <> 'feed' OR n."to" IN (who, ''));
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('notification', result);
END $$;

CREATE FUNCTION shop.api_notifications_create(t text, who text, rid text, sub_id text, third_id text,
    body jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    title text := body->>'title';
    message text := body->>'message';
    -- An omitted "to" addresses the caller. Only the empty string broadens the
    -- notice to every admin of the tenant; naming anyone else is not addressable.
    addressee text := coalesce(body->>'to', who);
    notice_id text;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body - ARRAY['title','message','to'] <> '{}'::jsonb
       OR jsonb_typeof(body->'title') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'message') IS DISTINCT FROM 'string'
       OR (body ? 'to' AND jsonb_typeof(body->'to') IS DISTINCT FROM 'string')
       OR NOT shop.notification_token(title, 256, false) OR btrim(title) = ''
       OR NOT shop.notification_token(message, 1024, false) OR btrim(message) = ''
       OR NOT shop.notification_token(addressee, 190, true)
       OR (addressee <> who AND addressee <> '') THEN
        PERFORM shop.reject(400);
    END IF;
    INSERT INTO public.notification (id, "to", channel, template, data, resource_id, resource_type, status)
    VALUES (shop.uid('notif_'), addressee, 'feed', 'admin-ui',
        jsonb_build_object('title', btrim(title), 'message', btrim(message)), t,
        'shop.admin.notification', 'success')
    RETURNING id INTO notice_id;
    RETURN shop.api_notifications_get(t, who, notice_id, '', '', '{}'::jsonb);
END $$;

CREATE FUNCTION shop.notification_filter(item jsonb, maximum integer, empty_allowed boolean) RETURNS text[]
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    member jsonb;
    word text;
    values_seen text[] := ARRAY[]::text[];
BEGIN
    IF item IS NULL THEN RETURN values_seen; END IF;
    IF jsonb_typeof(item) = 'string' THEN item := jsonb_build_array(item); END IF;
    IF jsonb_typeof(item) <> 'array' THEN PERFORM shop.reject(400); END IF;
    FOR member IN SELECT value FROM jsonb_array_elements(item) LOOP
        word := member #>> '{}';
        IF jsonb_typeof(member) <> 'string' OR NOT shop.notification_token(word, maximum, empty_allowed) THEN
            PERFORM shop.reject(400);
        END IF;
        IF NOT word = ANY(values_seen) THEN values_seen := array_append(values_seen, word); END IF;
        IF cardinality(values_seen) > 20 THEN PERFORM shop.reject(400); END IF;
    END LOOP;
    RETURN values_seen;
END $$;

CREATE FUNCTION shop.api_notifications_list(t text, who text, rid text, sub_id text, third_id text,
    body jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    take_raw text := coalesce(body->>'limit', '50');
    skip_raw text := coalesce(body->>'offset', '0');
    take integer;
    skip integer;
    order_raw text := coalesce(nullif(body->>'order', ''), '-created_at');
    sort_field text := ltrim(order_raw, '-');
    direction text := CASE WHEN left(order_raw, 1) = '-' THEN 'DESC' ELSE 'ASC' END;
    sort_expr text;
    picked text[];
    ids text[];
    channels text[];
    recipients text[];
    term text := body->>'q';
    pattern text;
    result jsonb;
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
       OR body - ARRAY['fields','q','order','limit','offset','id','channel','to'] <> '{}'::jsonb
       OR EXISTS (SELECT FROM jsonb_each(body - ARRAY['id','channel','to']) AS arg
                  WHERE jsonb_typeof(arg.value) <> 'string')
       OR take_raw !~ '^[0-9]{1,7}$' OR skip_raw !~ '^[0-9]{1,7}$'
       OR (term IS NOT NULL AND NOT shop.notification_token(term, 64, false))
       OR NOT shop.notification_token(who, 190, false) THEN
        PERFORM shop.reject(400);
    END IF;
    take := take_raw::integer;
    skip := skip_raw::integer;
    IF take > 200 OR skip > 1000000 OR left(order_raw, 2) = '--' THEN PERFORM shop.reject(400); END IF;
    sort_expr := CASE sort_field
        WHEN 'id' THEN 'id'
        WHEN 'created_at' THEN 'created_at'
        WHEN 'recipient' THEN 'recipient'
        WHEN 'to' THEN 'recipient'
        WHEN 'channel' THEN 'channel'
        WHEN 'template' THEN 'template'
        WHEN 'title' THEN '(data->>''title'')'
        WHEN 'message' THEN '(data->>''message'')'
    END;
    IF sort_expr IS NULL THEN PERFORM shop.reject(400); END IF;
    picked := shop.notification_fields(coalesce(body->>'fields', ''));
    ids := shop.notification_filter(body->'id', 190, false);
    channels := shop.notification_filter(body->'channel', 64, false);
    recipients := shop.notification_filter(body->'to', 190, true);
    pattern := '%' || replace(replace(replace(term, '!', '!!'), '%', '!%'), '_', '!_') || '%';

    EXECUTE format($query$
        WITH visible AS (
            SELECT n.id, n."to" AS recipient, n.channel, n.template, n.data, n.created_at, n.updated_at
            FROM public.notification n
            WHERE n.resource_type = 'shop.admin.notification' AND n.resource_id = $1
                AND n.deleted_at IS NULL AND (n.channel <> 'feed' OR n."to" IN ($2, ''))
                AND (cardinality($3) = 0 OR n.id = ANY($3))
                AND (cardinality($4) = 0 OR n.channel = ANY($4))
                AND (cardinality($5) = 0 OR n."to" = ANY($5))
                AND ($6 IS NULL OR concat_ws(' ', n.id, n."to", n.channel, n.template,
                    n.data->>'title', n.data->>'message') ILIKE $6 ESCAPE '!')
        ), page AS (
            SELECT visible.*, row_number() OVER (ORDER BY %1$s %2$s, id) AS position
            FROM visible ORDER BY %1$s %2$s, id LIMIT $7 OFFSET $8
        )
        SELECT jsonb_build_object('notifications', coalesce((SELECT jsonb_agg(
            shop.notification_doc(id, recipient, channel, template, data, created_at, updated_at, $9)
            ORDER BY position) FROM page), '[]'::jsonb),
            'count', (SELECT count(*) FROM visible), 'limit', $7, 'offset', $8)
    $query$, sort_expr, direction)
    INTO result USING t, who, ids, channels, recipients, pattern, take, skip, picked;
    RETURN result;
END $$;
