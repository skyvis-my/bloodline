-- The pinned Medusa schema delegates files to a provider. The example's
-- bounded text provider keeps the result of each upload in its workflow.
-- Context holds the listing metadata so listing never reads file bodies.
CREATE FUNCTION shop.upload_valid_id(id text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT id COLLATE "C" ~ '^[-a-z0-9_]{1,64}$' AND id NOT IN ('-', '_')
$$;

CREATE FUNCTION shop.upload_valid_name(name text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT octet_length(name) <= 256 AND btrim(name) NOT IN ('', '.', '..')
        AND btrim(name) COLLATE "C" !~ E'[\\x01-\\x1f\\x7f]'
        AND strpos(name, '/') = 0 AND strpos(name, chr(92)) = 0
$$;

CREATE FUNCTION shop.upload_valid_media(media text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $function$
    SELECT octet_length(media) <= 128 AND media COLLATE "C" ~
        $media$^[-!#$%&'*+.0-9^_a-z|~]+/[-!#$%&'*+.0-9^_a-z|~]+(; *[-!#$%&'*+.0-9^_a-z|~]+=[-!#$%&'*+.:=0-9A-Z^_a-z|~]+)*$$media$
$function$;

CREATE FUNCTION shop.upload_valid_content(content text) RETURNS boolean
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT octet_length(content) <= 65536 AND content COLLATE "C" !~ E'[\\x01-\\x08\\x0b\\x0c\\x0e-\\x1f\\x7f]'
$$;

CREATE FUNCTION shop.upload_doc(id text, name text, media text, content text, created timestamptz)
RETURNS jsonb LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object('id', id, 'name', name, 'media_type', media,
        'size', octet_length(content), 'content', content, 'created_at', created)
$$;

CREATE FUNCTION shop.upload_artifact(t text, artifact_id text) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE doc jsonb;
BEGIN
    SELECT (w.context->'artifact') || jsonb_build_object('content', w.execution) INTO doc
    FROM public.workflow_execution w
    WHERE w.workflow_id = 'bloodline.upload' AND w.run_id = 'artifact'
      AND w.transaction_id = shop.pid(t, artifact_id) AND w.context->>'tenant' = t
      AND w.state = 'done' AND w.deleted_at IS NULL;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN doc;
END
$$;

CREATE FUNCTION shop.upload_artifact_create(t text, who text, artifact_id text, name text, media text, content text)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE doc jsonb;
BEGIN
    IF shop.upload_valid_id(artifact_id) IS DISTINCT FROM true OR shop.upload_valid_name(name) IS DISTINCT FROM true
       OR shop.upload_valid_media(media) IS DISTINCT FROM true OR shop.upload_valid_content(content) IS DISTINCT FROM true THEN
        PERFORM shop.reject(400);
    END IF;
    doc := shop.upload_doc(artifact_id, btrim(name), media, content, statement_timestamp());
    INSERT INTO public.workflow_execution AS w
        (id, workflow_id, transaction_id, run_id, state, execution, context)
    VALUES (shop.uid('wf_exec_'), 'bloodline.upload', shop.pid(t, artifact_id), 'artifact',
        'done', to_jsonb(content), jsonb_build_object('tenant', t, 'subject', who, 'artifact', doc - 'content'))
    ON CONFLICT (workflow_id, transaction_id, run_id) DO UPDATE
    SET state = 'done', execution = excluded.execution, context = excluded.context,
        updated_at = now(), deleted_at = NULL, retention_time = NULL
    WHERE w.deleted_at IS NOT NULL AND w.context->>'tenant' = t;
    IF NOT FOUND THEN PERFORM shop.reject(409); END IF;
    RETURN doc;
END
$$;

CREATE FUNCTION shop.api_get_uploads(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    page_limit text := coalesce(body->>'limit', '100');
    page_offset text := coalesce(body->>'offset', '0');
BEGIN
    IF body - ARRAY['limit', 'offset'] <> '{}'::jsonb
       OR page_limit COLLATE "C" !~ '^[0-9]{1,7}$' OR page_offset COLLATE "C" !~ '^[0-9]{1,7}$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF page_limit::int > 100 OR page_offset::int > 1000000 THEN PERFORM shop.reject(400); END IF;
    RETURN (
        WITH filtered AS (
            SELECT w.context->'artifact' AS doc
            FROM public.workflow_execution w
            WHERE w.workflow_id = 'bloodline.upload' AND w.context->>'tenant' = t
              AND w.state = 'done' AND w.deleted_at IS NULL
        ), page AS (
            SELECT doc FROM filtered ORDER BY (doc->>'created_at')::timestamptz DESC, doc->>'id' DESC
            LIMIT page_limit::int OFFSET page_offset::int
        )
        SELECT jsonb_build_object('artifacts', coalesce(jsonb_agg(doc
            ORDER BY (doc->>'created_at')::timestamptz DESC, doc->>'id' DESC), '[]'::jsonb),
            'count', (SELECT count(*) FROM filtered), 'limit', page_limit::int, 'offset', page_offset::int)
        FROM page
    );
END
$$;

CREATE FUNCTION shop.api_get_uploads_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    artifact jsonb;
BEGIN
    IF rid COLLATE "C" ~ '^exp_[a-f0-9]{32}-(inventory-item|product)-exports[.]csv$' THEN
        artifact := shop.upload_artifact(t, left(rid, 36));
        IF artifact->>'name' IS DISTINCT FROM rid OR artifact->>'media_type' IS DISTINCT FROM 'text/csv'
           OR NOT EXISTS (SELECT FROM public.workflow_execution w
               WHERE w.id = left(rid, 36) AND w.workflow_id = 'bloodline.catalog.data-export'
                 AND w.context->>'tenant' = t AND w.execution->>'resource' =
                    CASE WHEN rid LIKE '%-product-exports.csv' THEN 'products' ELSE 'inventory' END
                 AND w.state = 'done' AND w.deleted_at IS NULL) THEN
            PERFORM shop.reject(404);
        END IF;
        RETURN jsonb_build_object('inventory_csv', artifact->'content', 'filename', rid);
    END IF;
    RETURN jsonb_build_object('artifact', shop.upload_artifact(t, rid));
END $$;

CREATE FUNCTION shop.api_post_uploads(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF body - ARRAY['id', 'name', 'media_type', 'content'] <> '{}'::jsonb
       OR jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'media_type') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'content') IS DISTINCT FROM 'string' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN jsonb_build_object('artifact', shop.upload_artifact_create(
        t, who, body->>'id', body->>'name', body->>'media_type', body->>'content'));
END
$$;

CREATE FUNCTION shop.api_delete_uploads_one(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE doc jsonb;
BEGIN
    SELECT w.context->'artifact' INTO doc
    FROM public.workflow_execution w
    WHERE w.workflow_id = 'bloodline.upload' AND w.run_id = 'artifact'
      AND w.transaction_id = shop.pid(t, rid) AND w.context->>'tenant' = t
      AND w.state = 'done' AND w.deleted_at IS NULL
    FOR UPDATE;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    UPDATE public.workflow_execution w SET deleted_at = now(), updated_at = now(),
        context = w.context - 'artifact', execution = NULL
    WHERE w.workflow_id = 'bloodline.upload' AND w.run_id = 'artifact'
      AND w.transaction_id = shop.pid(t, rid) AND w.context->>'tenant' = t;
    RETURN jsonb_build_object('artifact', doc);
END
$$;

CREATE FUNCTION shop.api_upload_grant(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    name text := body->>'originalname';
    media text := body->>'mime_type';
    width text := body->>'size';
    token text;
    artifact_id text;
    extension text;
BEGIN
    IF body - ARRAY['originalname', 'mime_type', 'size', 'access'] <> '{}'::jsonb
       OR jsonb_typeof(body->'originalname') IS DISTINCT FROM 'string'
       OR shop.upload_valid_name(name) IS DISTINCT FROM true
       OR jsonb_typeof(body->'size') IS DISTINCT FROM 'number'
       OR width COLLATE "C" !~ '^[0-9]{1,4}$'
       OR (body ? 'access' AND body->>'access' IS DISTINCT FROM 'private') THEN
        PERFORM shop.reject(400);
    END IF;
    IF width::int > 2048 THEN PERFORM shop.reject(400); END IF;
    extension := CASE media WHEN 'text/plain' THEN 'plain' WHEN 'text/csv' THEN 'csv'
        WHEN 'application/json' THEN 'json' END;
    IF extension IS NULL THEN PERFORM shop.reject(400); END IF;

    -- Retire expired grants in a bounded batch without waiting on another uploader.
    WITH expired AS (
        SELECT w.transaction_id, w.run_id
        FROM public.workflow_execution w
        WHERE w.workflow_id = 'bloodline.upload' AND w.state = 'waiting'
          AND w.context->>'tenant' = t AND w.deleted_at IS NULL
          AND w.created_at <= (clock_timestamp() AT TIME ZONE 'UTC') - interval '5 minutes'
        ORDER BY w.created_at
        LIMIT 32 FOR UPDATE SKIP LOCKED
    )
    UPDATE public.workflow_execution w
    SET id = shop.uid('wf_exec_'), state = 'failed', updated_at = now(), context = w.context - 'artifact'
    FROM expired e
    WHERE w.workflow_id = 'bloodline.upload' AND w.transaction_id = e.transaction_id AND w.run_id = e.run_id;

    token := gen_random_uuid()::text;
    artifact_id := shop.uid('file_');
    INSERT INTO public.workflow_execution
        (id, workflow_id, transaction_id, run_id, state, context, created_at, retention_time)
    VALUES ('upload_' || encode(sha256(convert_to(token, 'UTF8')), 'hex'),
        'bloodline.upload', shop.pid(t, artifact_id), 'artifact', 'waiting',
        jsonb_build_object('tenant', t, 'subject', who, 'artifact',
            jsonb_build_object('id', artifact_id, 'name', name, 'media_type', media, 'size', width::int)),
        clock_timestamp() AT TIME ZONE 'UTC', 300);

    RETURN jsonb_build_object('url', '/file-upload?token=' || token, 'filename', artifact_id,
        'originalname', name, 'mime_type', media, 'extension', extension, 'size', width::int);
END
$$;

CREATE FUNCTION shop.api_file_upload(t text, who text, rid text, sub_id text, third_id text, body jsonb)
RETURNS jsonb LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    content text := body->>'content';
    media text := body->>'mime_type';
    doc jsonb;
BEGIN
    IF char_length(rid) IS DISTINCT FROM 36
       OR jsonb_typeof(body->'content') IS DISTINCT FROM 'string'
       OR jsonb_typeof(body->'mime_type') IS DISTINCT FROM 'string'
       OR shop.upload_valid_content(content) IS DISTINCT FROM true THEN
        PERFORM shop.reject(400);
    END IF;
    -- A successful update consumes the grant and stores the file in the same row.
    UPDATE public.workflow_execution w
    SET id = shop.uid('wf_exec_'), state = 'done', updated_at = now(), retention_time = NULL,
        context = jsonb_set(w.context, '{artifact,created_at}', to_jsonb(statement_timestamp())),
        execution = to_jsonb(content)
    WHERE w.id = 'upload_' || encode(sha256(convert_to(rid, 'UTF8')), 'hex')
      AND w.workflow_id = 'bloodline.upload' AND w.run_id = 'artifact'
      AND w.state = 'waiting' AND w.deleted_at IS NULL
      AND w.created_at > (clock_timestamp() AT TIME ZONE 'UTC') - interval '5 minutes'
      AND w.context#>>'{artifact,media_type}' = media
      AND (w.context#>>'{artifact,size}')::int = octet_length(content)
    RETURNING (w.context->'artifact') - ARRAY['name', 'media_type', 'created_at'] INTO doc;
    IF NOT FOUND THEN PERFORM shop.reject(404); END IF;
    RETURN doc;
END
$$;

GRANT SELECT (id, workflow_id, transaction_id, run_id, state, execution, context, created_at, deleted_at)
    ON public.workflow_execution TO shop;
GRANT INSERT (id, workflow_id, transaction_id, run_id, state, execution, context, created_at, retention_time),
    UPDATE (id, state, execution, context, updated_at, deleted_at, retention_time)
    ON public.workflow_execution TO shop;
