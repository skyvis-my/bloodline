-- p10 Translation Settings: translated_field_count recomputation
-- Implements the missing DB invariant from translation-settings.spec.ts declarations 16-22.
-- When translation settings change (activate, deactivate, add/remove fields),
-- all matching public.translation rows must have translated_field_count recomputed
-- to count only keys in translations that are in the active fields list,
-- and only when the setting is_active is true.

CREATE FUNCTION shop.p10_recompute_translated_field_count(t text, kind text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    active_fields text[];
BEGIN
    -- Get the active fields for this entity type
    SELECT ARRAY(SELECT value FROM jsonb_array_elements_text(coalesce(s.fields->'active', s.fields)))
    INTO active_fields
    FROM public.translation_settings s
    WHERE s.entity_type = t || ':' || kind AND s.deleted_at IS NULL AND s.is_active;

    -- If no active setting or not active, set all counts to 0
    IF active_fields IS NULL THEN
        UPDATE public.translation tr
        SET translated_field_count = 0, updated_at = now()
        WHERE tr.reference = kind
          AND ((t = 'demo' AND strpos(tr.reference_id, ':') = 0)
            OR (t <> 'demo' AND starts_with(tr.reference_id, t || ':')))
          AND tr.deleted_at IS NULL
          AND tr.translated_field_count > 0;
        RETURN;
    END IF;

    -- Recompute translated_field_count for all matching translations
    UPDATE public.translation tr
    SET translated_field_count = (
            SELECT count(*) FROM jsonb_object_keys(tr.translations) AS key
            WHERE key = ANY(active_fields)
        ),
        updated_at = CASE
            WHEN tr.translated_field_count <> (
                SELECT count(*) FROM jsonb_object_keys(tr.translations) AS key
                WHERE key = ANY(active_fields)
            ) THEN now()
            ELSE tr.updated_at
        END
    WHERE tr.reference = kind
      AND ((t = 'demo' AND strpos(tr.reference_id, ':') = 0)
        OR (t <> 'demo' AND starts_with(tr.reference_id, t || ':')))
      AND tr.deleted_at IS NULL;
END;
$$;

-- Recompute for all kinds when a setting is deleted
CREATE FUNCTION shop.p10_recompute_all_translated_field_counts(t text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    kind text;
BEGIN
    FOR kind IN SELECT DISTINCT substr(s.entity_type, length(t) + 2)
        FROM public.translation_settings s
        WHERE starts_with(s.entity_type, t || ':') AND s.deleted_at IS NOT NULL
    LOOP
        PERFORM shop.p10_recompute_translated_field_count(t, kind);
    END LOOP;
END;
$$;

-- Wrapper for batch settings changes: recompute after create/update/delete
CREATE FUNCTION shop.p10_post_settings_batch_recompute(t text, body jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    entry jsonb;
    kind text;
    kinds_seen text[] := ARRAY[]::text[];
BEGIN
    -- Collect all affected kinds from create and update
    FOR entry IN SELECT value FROM jsonb_array_elements(coalesce(body->'create', '[]')) LOOP
        kind := entry->>'entity_type';
        IF kind IS NOT NULL AND NOT kind = ANY(kinds_seen) THEN
            kinds_seen := array_append(kinds_seen, kind);
        END IF;
    END LOOP;

    FOR entry IN SELECT value FROM jsonb_array_elements(coalesce(body->'update', '[]')) LOOP
        kind := entry->>'id';
        IF kind IS NOT NULL AND NOT kind = ANY(kinds_seen) THEN
            kinds_seen := array_append(kinds_seen, kind);
        END IF;
    END LOOP;

    -- Also collect kinds from delete (need to recompute those too)
    FOR kind IN SELECT value FROM jsonb_array_elements_text(coalesce(body->'delete', '[]')) LOOP
        IF NOT kind = ANY(kinds_seen) THEN
            kinds_seen := array_append(kinds_seen, kind);
        END IF;
    END LOOP;

    -- Recompute for each affected kind
    FOREACH kind IN ARRAY kinds_seen LOOP
        PERFORM shop.p10_recompute_translated_field_count(t, kind);
    END LOOP;
END;
$$;

REVOKE EXECUTE ON FUNCTION shop.p10_recompute_translated_field_count(text,text),
    shop.p10_recompute_all_translated_field_counts(text),
    shop.p10_post_settings_batch_recompute(text,jsonb) FROM PUBLIC;
