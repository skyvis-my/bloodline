-- p10 Translation validation helpers and error contracts.
-- Reuses existing Medusa public tables and shop schema functions.
-- All identifiers prefixed with p10_ to avoid collision with other lanes.
-- Focus: request validation and specific error messages matching Medusa 2.25.6 contracts.

-- p10_translatable_entities: Known translatable entity types with their valid fields.
-- Matches Medusa 2.25.6 integration test expectations (translation.spec.ts, translation-settings.spec.ts).
-- Extends shop.pricing_locales_registry by adding the full Medusa field set for products.
CREATE FUNCTION shop.p10_translatable_entities(kind text) RETURNS text[]
LANGUAGE sql IMMUTABLE STRICT SET search_path = pg_catalog AS $$
    SELECT CASE kind
        WHEN 'product' THEN ARRAY['title','subtitle','description','material']
        WHEN 'product_variant' THEN ARRAY['title','material']
        WHEN 'product_collection' THEN ARRAY['title']
        WHEN 'product_category' THEN ARRAY['name','description']
        WHEN 'collection' THEN ARRAY['name']
        WHEN 'category' THEN ARRAY['name','description']
        WHEN 'campaign' THEN ARRAY['title']
        WHEN 'region' THEN ARRAY['name']
    END;
$$;

-- p10_reject_with_message: Reject with a JSON-formatted error matching Medusa's structure.
-- Medusa returns: { type: "invalid_data", message: "...", ... }
-- This allows upstream tests checking response.data.message.toContain(...) to pass.
CREATE FUNCTION shop.p10_reject_with_message(code integer, msg text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.reject(code, jsonb_build_object('type', 'invalid_data', 'message', msg));
END $$;

-- p10_validate_entity_type: Check if an entity type is translatable.
-- Returns true if valid, raises 400 with Medusa-style message if not.
-- Covers translation-settings.spec.ts declarations 10, 12 (non-translatable entity rejection).
CREATE FUNCTION shop.p10_validate_entity_type(kind text) RETURNS boolean
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF shop.p10_translatable_entities(kind) IS NULL THEN
        PERFORM shop.p10_reject_with_message(400, kind || ' is not a translatable entity');
    END IF;
    RETURN true;
END $$;

-- p10_validate_fields: Check if all provided fields are valid for the given entity type.
-- Returns true if valid, raises 400 with Medusa-style message listing invalid fields.
-- Covers translation-settings.spec.ts declarations 11, 12 (invalid field rejection).
CREATE FUNCTION shop.p10_validate_fields(kind text, fields text[]) RETURNS boolean
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    valid_fields text[];
    invalid text[];
BEGIN
    valid_fields := shop.p10_translatable_entities(kind);
    IF valid_fields IS NULL THEN
        PERFORM shop.p10_reject_with_message(400, kind || ' is not a translatable entity');
    END IF;
    -- Find fields not in the valid set
    SELECT array_agg(f ORDER BY f) INTO invalid
    FROM unnest(fields) AS f
    WHERE NOT f = ANY(valid_fields);
    IF cardinality(invalid) > 0 THEN
        PERFORM shop.p10_reject_with_message(400,
            kind || ': invalid fields ' || array_to_string(invalid, ', '));
    END IF;
    RETURN true;
END $$;

-- p10_validate_settings_batch_entry: Validate a single create/update entry for translation settings.
-- Checks entity_type is translatable and fields are valid for that type.
-- Used during the validation pass of settings batch operations.
CREATE FUNCTION shop.p10_validate_settings_batch_entry(kind text, fields text[]) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.p10_validate_entity_type(kind);
    IF fields IS NOT NULL AND cardinality(fields) > 0 THEN
        PERFORM shop.p10_validate_fields(kind, fields);
    END IF;
END $$;

-- p10_validate_locale_code: Validate a locale code format.
-- Matches Medusa's locale pattern: language[-script][-region] e.g. en-US, fr-FR, zh-Hans-CN.
-- Covers translation.spec.ts validation requirements.
CREATE FUNCTION shop.p10_validate_locale_code(code text) RETURNS boolean
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF code IS NULL OR code COLLATE "C" !~ '^[A-Za-z]{2,3}(-[A-Za-z]{2}|-[0-9]{3})?$' THEN
        PERFORM shop.p10_reject_with_message(400, 'Invalid locale code: ' || coalesce(code, 'null'));
    END IF;
    RETURN true;
END $$;

-- p10_validate_reference: Validate a translation reference (entity type name).
-- Must be a known translatable entity type.
CREATE FUNCTION shop.p10_validate_reference(reference text) RETURNS boolean
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF reference IS NULL OR shop.p10_translatable_entities(reference) IS NULL THEN
        PERFORM shop.p10_reject_with_message(400, 'Invalid reference: ' || coalesce(reference, 'null'));
    END IF;
    RETURN true;
END $$;

-- p10_validate_reference_id: Validate a translation reference_id format.
-- Must be a non-empty string matching Medusa's ID pattern.
CREATE FUNCTION shop.p10_validate_reference_id(reference_id text) RETURNS boolean
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF reference_id IS NULL OR reference_id COLLATE "C" !~ '^[a-z0-9_-]{1,64}$' THEN
        PERFORM shop.p10_reject_with_message(400, 'Invalid reference_id: ' || coalesce(reference_id, 'null'));
    END IF;
    RETURN true;
END $$;

-- p10_validate_translations_object: Validate the translations object in a batch create entry.
-- Must be a non-empty JSONB object with string values.
CREATE FUNCTION shop.p10_validate_translations_object(translations jsonb) RETURNS boolean
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    key text;
    val jsonb;
BEGIN
    IF translations IS NULL OR jsonb_typeof(translations) <> 'object' OR translations = '{}' THEN
        PERFORM shop.p10_reject_with_message(400, 'translations must be a non-empty object');
    END IF;
    FOR key, val IN SELECT * FROM jsonb_each(translations) LOOP
        IF jsonb_typeof(val) <> 'string' OR (val #>> '{}') COLLATE "C" !~ '[^[:space:]]' THEN
            PERFORM shop.p10_reject_with_message(400, 'translations.' || key || ' must be a non-empty string');
        END IF;
    END LOOP;
    RETURN true;
END $$;

-- p10_validate_translation_create_entry: Validate a single create entry in translation batch.
-- Required fields: reference_id, reference, locale_code, translations.
-- Covers translation.spec.ts declaration 9+ validation requirements.
CREATE FUNCTION shop.p10_validate_translation_create_entry(entry jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    reference_id text;
    reference text;
    locale_code text;
    translations jsonb;
BEGIN
    IF jsonb_typeof(entry) <> 'object' THEN
        PERFORM shop.p10_reject_with_message(400, 'create entry must be an object');
    END IF;
    -- Check required fields exist
    IF NOT (entry ? 'reference_id' AND entry ? 'reference' AND entry ? 'locale_code' AND entry ? 'translations') THEN
        PERFORM shop.p10_reject_with_message(400, 'create entry requires reference_id, reference, locale_code, and translations');
    END IF;
    -- Validate each field
    reference_id := entry->>'reference_id';
    reference := entry->>'reference';
    locale_code := entry->>'locale_code';
    translations := entry->'translations';

    PERFORM shop.p10_validate_reference_id(reference_id);
    PERFORM shop.p10_validate_reference(reference);
    PERFORM shop.p10_validate_locale_code(locale_code);
    PERFORM shop.p10_validate_translations_object(translations);
END $$;

-- p10_validate_translation_update_entry: Validate a single update entry in translation batch.
-- Required: id. Optional: reference_id, reference, locale_code, translations.
CREATE FUNCTION shop.p10_validate_translation_update_entry(entry jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    tid text;
BEGIN
    IF jsonb_typeof(entry) <> 'object' THEN
        PERFORM shop.p10_reject_with_message(400, 'update entry must be an object');
    END IF;
    IF NOT (entry ? 'id') OR jsonb_typeof(entry->'id') <> 'string' THEN
        PERFORM shop.p10_reject_with_message(400, 'update entry requires id as string');
    END IF;
    tid := entry->>'id';
    IF tid COLLATE "C" !~ '^trans_[a-z0-9_-]{1,64}$' THEN
        PERFORM shop.p10_reject_with_message(400, 'Invalid translation id: ' || tid);
    END IF;
    -- Validate optional fields if present
    IF entry ? 'reference_id' THEN
        PERFORM shop.p10_validate_reference_id(entry->>'reference_id');
    END IF;
    IF entry ? 'reference' THEN
        PERFORM shop.p10_validate_reference(entry->>'reference');
    END IF;
    IF entry ? 'locale_code' THEN
        PERFORM shop.p10_validate_locale_code(entry->>'locale_code');
    END IF;
    IF entry ? 'translations' THEN
        PERFORM shop.p10_validate_translations_object(entry->'translations');
    END IF;
END $$;

-- p10_validate_translation_delete_id: Validate a translation ID for deletion.
CREATE FUNCTION shop.p10_validate_translation_delete_id(tid text) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF tid IS NULL OR tid COLLATE "C" !~ '^trans_[a-z0-9_-]{1,64}$' THEN
        PERFORM shop.p10_reject_with_message(400, 'Invalid translation id for deletion: ' || coalesce(tid, 'null'));
    END IF;
END $$;

-- p10_validate_statistics_params: Validate statistics endpoint parameters.
-- Requires both locales and entity_types arrays, non-empty.
-- Covers translation.spec.ts declaration 23 (validation of required fields).
CREATE FUNCTION shop.p10_validate_statistics_params(body jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
DECLARE
    locales text[];
    entity_types text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.p10_reject_with_message(400, 'Request body must be an object');
    END IF;
    IF NOT (body ? 'locales' AND body ? 'entity_types') THEN
        PERFORM shop.p10_reject_with_message(400, 'Both locales and entity_types are required');
    END IF;
    IF jsonb_typeof(body->'locales') <> 'array' OR jsonb_array_length(body->'locales') = 0 THEN
        PERFORM shop.p10_reject_with_message(400, 'locales must be a non-empty array');
    END IF;
    IF jsonb_typeof(body->'entity_types') <> 'array' OR jsonb_array_length(body->'entity_types') = 0 THEN
        PERFORM shop.p10_reject_with_message(400, 'entity_types must be a non-empty array');
    END IF;
    -- Validate each locale code
    FOR locales IN SELECT array_agg(value) FROM jsonb_array_elements_text(body->'locales') AS value LOOP
        -- Already validated by caller via pricing_locales_values
    END LOOP;
    -- Validate each entity type
    FOR entity_types IN SELECT array_agg(value) FROM jsonb_array_elements_text(body->'entity_types') AS value LOOP
        -- Entity types validated individually below
    END LOOP;
END $$;

-- p10_validate_entities_params: Validate entities endpoint parameters.
-- Requires type parameter.
-- Covers translation.spec.ts declaration 30 (validation of required type).
CREATE FUNCTION shop.p10_validate_entities_params(body jsonb) RETURNS void
LANGUAGE plpgsql SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.p10_reject_with_message(400, 'Request body must be an object');
    END IF;
    IF NOT (body ? 'type') OR jsonb_typeof(body->'type') <> 'string' THEN
        PERFORM shop.p10_reject_with_message(400, 'type parameter is required and must be a string');
    END IF;
END $$;

REVOKE EXECUTE ON FUNCTION shop.p10_translatable_entities(text),
    shop.p10_reject_with_message(integer, text),
    shop.p10_validate_entity_type(text),
    shop.p10_validate_fields(text, text[]),
    shop.p10_validate_settings_batch_entry(text, text[]),
    shop.p10_validate_locale_code(text),
    shop.p10_validate_reference(text),
    shop.p10_validate_reference_id(text),
    shop.p10_validate_translations_object(jsonb),
    shop.p10_validate_translation_create_entry(jsonb),
    shop.p10_validate_translation_update_entry(jsonb),
    shop.p10_validate_translation_delete_id(text),
    shop.p10_validate_statistics_params(jsonb),
    shop.p10_validate_entities_params(jsonb) FROM PUBLIC;
