CREATE FUNCTION shop.validate_reason_wording(body jsonb, extra_keys text[] DEFAULT '{}') RETURNS void
LANGUAGE plpgsql IMMUTABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object'
        OR body - (ARRAY['label', 'description'] || extra_keys) <> '{}'::jsonb
        OR jsonb_typeof(body->'label') IS DISTINCT FROM 'string'
        OR (body->>'label') COLLATE "C" !~ '[^[:space:]]'
        OR octet_length(body->>'label') > 128
        OR jsonb_typeof(body->'description') IS DISTINCT FROM 'string'
        OR octet_length(body->>'description') > 1024 THEN
        PERFORM shop.reject(400);
    END IF;
END;
$$;

CREATE FUNCTION shop.api_get_return_reasons(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.return_list_reason(t, who, rid, body);
$$;

CREATE FUNCTION shop.api_get_return_reasons_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT shop.return_get_reason(t, who, rid, body);
$$;

CREATE FUNCTION shop.api_reasons_create(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    reason_id text := shop.uid('reason_');
    reason_value text := body->>'value';
BEGIN
    body := '{"description":""}'::jsonb || body;
    PERFORM shop.validate_reason_wording(body, ARRAY['value']);
    IF jsonb_typeof(body->'value') IS DISTINCT FROM 'string'
        OR reason_value COLLATE "C" !~ '^[a-z0-9_][a-z0-9_-]{0,63}$' THEN
        PERFORM shop.reject(400);
    END IF;

    -- A retired value remains reserved. Medusa's value index is nonunique.
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.return_reason', t, reason_value)::text, 0));
    IF EXISTS (
        SELECT FROM public.return_reason r WHERE r.metadata->>'tenant' = t AND r.value = reason_value
    ) THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.return_reason (id, value, label, description, metadata)
    VALUES (reason_id, reason_value, body->>'label', body->>'description', jsonb_build_object('tenant', t));
    RETURN shop.return_get_reason(t, who, reason_id, body);
END;
$$;

CREATE FUNCTION shop.api_reasonedit_update(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    current_value text;
BEGIN
    PERFORM shop.validate_reason_wording(body, ARRAY['value']);
    IF jsonb_typeof(body->'value') IS DISTINCT FROM 'string'
        OR octet_length(body->>'value') NOT BETWEEN 1 AND 64 THEN
        PERFORM shop.reject(400);
    END IF;

    SELECT r.value INTO current_value FROM public.return_reason r
    WHERE r.id = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    IF current_value <> body->>'value' THEN PERFORM shop.reject(400); END IF;

    UPDATE public.return_reason
    SET label = body->>'label', description = body->>'description', updated_at = now()
    WHERE id = rid;
    RETURN shop.return_get_reason(t, who, rid, body);
END;
$$;

CREATE FUNCTION shop.api_reasonedit_delete(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    UPDATE public.return_reason r SET deleted_at = now(), updated_at = now()
    WHERE r.id = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('return_reason', jsonb_build_object('id', rid, 'deleted', true));
END;
$$;

-- The API exposes the catalog code as the ID. Medusa rows have a separate ID
-- so tenants can share a code and historical refunds can keep their original reason.
CREATE FUNCTION shop.refund_reason_json(reason public.refund_reason) RETURNS jsonb
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'id', reason.code, 'label', reason.label, 'description', reason.description,
        'created_at', reason.created_at, 'updated_at', reason.updated_at);
$$;

CREATE FUNCTION shop.api_get_refund_reasons(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE sql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('refund_reasons',
        coalesce(jsonb_agg(shop.refund_reason_json(r) ORDER BY r.code), '[]'::jsonb))
    FROM public.refund_reason r
    WHERE r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
$$;

CREATE FUNCTION shop.api_get_refund_reasons_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    reason jsonb;
BEGIN
    SELECT shop.refund_reason_json(r) INTO reason FROM public.refund_reason r
    WHERE r.code = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('refund_reason', reason);
END;
$$;

CREATE FUNCTION shop.api_post_refund_reasons(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    refund_code text := body->>'id';
    saved public.refund_reason;
BEGIN
    PERFORM shop.validate_reason_wording(body, ARRAY['id']);
    IF jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
        OR refund_code COLLATE "C" !~ '^[a-z0-9_-]{1,64}$'
        OR refund_code IN ('-', '_') THEN
        PERFORM shop.reject(400);
    END IF;

    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.refund_reason', t, refund_code)::text, 0));
    IF EXISTS (
        SELECT FROM public.refund_reason r
        WHERE r.code = refund_code AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
    ) THEN PERFORM shop.reject(409); END IF;

    INSERT INTO public.refund_reason (id, code, label, description, metadata)
    VALUES (shop.uid('refreas_'), refund_code, body->>'label', body->>'description', jsonb_build_object('tenant', t))
    RETURNING * INTO saved;
    RETURN jsonb_build_object('refund_reason', shop.refund_reason_json(saved));
END;
$$;

CREATE FUNCTION shop.api_post_refund_reasons_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
DECLARE
    saved public.refund_reason;
BEGIN
    PERFORM shop.validate_reason_wording(body);
    UPDATE public.refund_reason r
    SET label = body->>'label', description = body->>'description', updated_at = now()
    WHERE r.code = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL
    RETURNING r.* INTO saved;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('refund_reason', shop.refund_reason_json(saved));
END;
$$;

CREATE FUNCTION shop.api_delete_refund_reasons_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY INVOKER SET search_path = pg_catalog AS $$
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(jsonb_build_array('shop.refund_reason', t, rid)::text, 0));
    UPDATE public.refund_reason r SET deleted_at = now(), updated_at = now()
    WHERE r.code = rid AND r.metadata->>'tenant' = t AND r.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN jsonb_build_object('refund_reason', jsonb_build_object('id', rid, 'deleted', true));
END;
$$;

GRANT INSERT (id, value, label, description, metadata),
    UPDATE (label, description, deleted_at, updated_at) ON public.return_reason TO shop;
GRANT SELECT, INSERT (id, code, label, description, metadata),
    UPDATE (label, description, deleted_at, updated_at) ON public.refund_reason TO shop;
