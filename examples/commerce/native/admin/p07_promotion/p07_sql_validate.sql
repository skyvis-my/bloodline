-- P07 Promotion Lane - Validation Contracts
-- Implements request validation and error contracts for promotion/campaign endpoints.
-- Aligns with Medusa 2.25.6 error messages and status codes.

-- Validate promotion creation payload against Medusa's required field contract.
-- Returns validated fields or raises 400 with Medusa-shaped error.
CREATE FUNCTION shop.p07_validate_promotion_create(body jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    missing text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: body must be an object');
    END IF;

    -- Required fields: code, application_method
    missing := ARRAY[]::text[];
    IF NOT (body ? 'code') OR jsonb_typeof(body->'code') IS DISTINCT FROM 'string'
       OR btrim(body->>'code') = '' THEN
        missing := missing || 'code';
    END IF;
    IF NOT (body ? 'application_method') OR jsonb_typeof(body->'application_method') IS DISTINCT FROM 'object' THEN
        missing := missing || 'application_method';
    END IF;

    IF cardinality(missing) > 0 THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Field ''' || array_to_string(missing, ''' is required; Field ''') || ''' is required');
    END IF;

    -- Type must be standard or buyget
    IF body ? 'type' AND body->>'type' NOT IN ('standard', 'buyget') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Expected: ''standard, buyget'' for field ''type'', but got: ''' || body->>'type' || '''');
    END IF;

    -- Status must be draft, active, or inactive
    IF body ? 'status' AND body->>'status' NOT IN ('draft', 'active', 'inactive') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Expected: ''draft, active, inactive'' for field ''status'', but got: ''' || body->>'status' || '''');
    END IF;

    -- Buyget-specific validation: requires buy_rules, target_rules, and quantities
    IF body->>'type' = 'buyget' AND body ? 'application_method' THEN
        IF NOT (body#>'{application_method}' ? 'buy_rules')
           OR jsonb_array_length(coalesce(body#>'{application_method,buy_rules}', '[]'::jsonb)) = 0 THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Invalid request: Buyget promotions require at least one buy rule and quantities to be defined');
        END IF;
        IF NOT (body#>'{application_method}' ? 'target_rules')
           OR jsonb_array_length(coalesce(body#>'{application_method,target_rules}', '[]'::jsonb)) = 0 THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Invalid request: Buyget promotions require target rules to be defined');
        END IF;
        IF NOT (body#>'{application_method}' ? 'apply_to_quantity')
           OR NOT (body#>'{application_method}' ? 'buy_rules_min_quantity') THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Invalid request: Buyget promotions require apply_to_quantity and buy_rules_min_quantity');
        END IF;
    END IF;

    -- Automatic promotions cannot have usage limit
    IF coalesce((body->>'is_automatic')::boolean, false) AND body ? 'limit' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Automatic promotions cannot have a usage limit');
    END IF;

    -- line_item_min_quantity only valid for items target_type
    IF body ? 'application_method' AND (body#>'{application_method}') ? 'line_item_min_quantity' THEN
        IF (body#>'{application_method}')->>'target_type' <> 'items' THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'application_method.line_item_min_quantity is only allowed when application_method.target_type is ''items''');
        END IF;
        -- Must be positive integer >= 2
        IF jsonb_typeof(body#>'{application_method,line_item_min_quantity}') = 'number' THEN
            DECLARE minq numeric := (body#>>'{application_method,line_item_min_quantity}')::numeric;
            BEGIN
                IF minq < 2 OR minq <> trunc(minq) THEN
                    PERFORM shop.api_error(400, 'invalid_data',
                        'application_method.line_item_min_quantity must be a positive integer >= 2');
                END IF;
            END;
        END IF;
    END IF;

    -- target_selection_strategy validation
    IF body ? 'application_method' AND (body#>'{application_method}') ? 'target_selection_strategy' THEN
        DECLARE strategy text := (body#>'{application_method}')->>'target_selection_strategy';
        BEGIN
            IF strategy NOT IN ('most_expensive_first', 'cheapest_first') THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Expected: ''most_expensive_first, cheapest_first'' for field ''application_method.target_selection_strategy'', but got: ''' || strategy || '''');
            END IF;
            -- cheapest_first only allowed for buyget
            IF strategy = 'cheapest_first' AND body->>'type' <> 'buyget' THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'application_method.target_selection_strategy ''cheapest_first'' is only allowed for Promotion type of buyget');
            END IF;
        END;
    END IF;
END
$$;

-- Validate promotion update payload.
-- Stricter than create: cannot change certain fields, must respect current state.
CREATE FUNCTION shop.p07_validate_promotion_update(p public.promotion, body jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    internal jsonb := p.metadata->'_bloodline';
    new_limit integer;
BEGIN
    -- Cannot send idempotency-conflicting fields
    IF body ?& ARRAY['id', 'rate_bps', 'minimum', 'cap', 'active']
       AND body - ARRAY['id', 'rate_bps', 'minimum', 'cap', 'active'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;

    -- Type can only be updated to same type or remain unchanged
    IF body ? 'type' AND body->>'type' <> p.type THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Cannot change promotion type from ''' || p.type || ''' to ''' || body->>'type' || '''');
    END IF;

    -- Status validation
    IF body ? 'status' AND body->>'status' NOT IN ('draft', 'active', 'inactive') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Expected: ''draft, active, inactive'' for field ''status'', but got: ''' || body->>'status' || '''');
    END IF;

    -- Limit validation: cannot reduce below current usage
    IF body ? 'limit' THEN
        new_limit := (body->>'limit')::integer;
        IF new_limit < p.used THEN
            PERFORM shop.api_error(400, 'invalid_data',
                format('Promotion limit (%s) cannot be less than current usage (%s)', new_limit, p.used));
        END IF;
    END IF;

    -- Automatic + limit conflict on update
    IF coalesce((body->>'is_automatic')::boolean, p.is_automatic)
       AND coalesce((body->>'limit')::integer, p."limit") IS NOT NULL THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Automatic promotions cannot have a usage limit');
    END IF;
END
$$;

-- Validate campaign creation payload.
CREATE FUNCTION shop.p07_validate_campaign_create(body jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.api_error(400, 'invalid_data', 'Invalid request: body must be an object');
    END IF;

    -- Required: name, campaign_identifier
    IF NOT (body ? 'name') OR jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
       OR btrim(body->>'name') = '' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Field ''name'' is required');
    END IF;
    IF NOT (body ? 'campaign_identifier') OR jsonb_typeof(body->'campaign_identifier') IS DISTINCT FROM 'string'
       OR btrim(body->>'campaign_identifier') = '' THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Field ''campaign_identifier'' is required');
    END IF;

    -- Budget type validation if budget provided
    IF body ? 'budget' AND jsonb_typeof(body->'budget') = 'object' THEN
        IF NOT (body#>'{budget}' ? 'type') OR (body#>'{budget}')->>'type' NOT IN ('spend', 'usage', 'use_by_attribute', 'spend_by_attribute') THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Invalid request: Expected: ''spend, usage, use_by_attribute, spend_by_attribute'' for field ''budget.type''');
        END IF;
        IF (body#>'{budget}' ? 'limit') AND jsonb_typeof(body#>'{budget,limit}') IS DISTINCT FROM 'number' THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Invalid request: Field ''budget.limit'' must be a number');
        END IF;
        -- use_by_attribute requires attribute field
        IF (body#>'{budget}')->>'type' IN ('use_by_attribute', 'spend_by_attribute')
           AND NOT (body#>'{budget}' ? 'attribute') THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Invalid request: Field ''budget.attribute'' is required for use_by_attribute budget type');
        END IF;
    END IF;
END
$$;

-- Validate campaign update payload.
CREATE FUNCTION shop.p07_validate_campaign_update(campaign public.promotion_campaign, body jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    -- Name must be non-empty string if provided
    IF body ? 'name' AND (jsonb_typeof(body->'name') IS DISTINCT FROM 'string' OR btrim(body->>'name') = '') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Field ''name'' must be a non-empty string');
    END IF;

    -- campaign_identifier must be non-empty string if provided
    IF body ? 'campaign_identifier' AND (jsonb_typeof(body->'campaign_identifier') IS DISTINCT FROM 'string'
       OR btrim(body->>'campaign_identifier') = '') THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Field ''campaign_identifier'' must be a non-empty string');
    END IF;

    -- Budget limit update validation
    IF body ? 'budget' AND jsonb_typeof(body->'budget') = 'object' AND (body->'budget') ? 'limit' THEN
        IF jsonb_typeof(body#>'{budget,limit}') IS DISTINCT FROM 'number' THEN
            PERFORM shop.api_error(400, 'invalid_data',
                'Invalid request: Field ''budget.limit'' must be a number');
        END IF;
        -- Cannot reduce budget limit below current used amount
        DECLARE budget public.promotion_campaign_budget;
        DECLARE new_limit numeric;
        BEGIN
            SELECT * INTO budget FROM public.promotion_campaign_budget
            WHERE campaign_id = campaign.id AND deleted_at IS NULL;
            IF FOUND THEN
                new_limit := (body#>>'{budget,limit}')::numeric;
                IF new_limit < budget.used THEN
                    PERFORM shop.api_error(400, 'invalid_data',
                        format('Campaign budget limit (%s) cannot be less than current usage (%s)', new_limit, budget.used));
                END IF;
            END IF;
        END;
    END IF;
END
$$;

-- Validate rule batch operation payload.
-- Supports create, update, delete arrays.
CREATE FUNCTION shop.p07_validate_rule_batch(lane text, body jsonb)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE
    has_create boolean := body ? 'create' AND jsonb_typeof(body->'create') = 'array';
    has_update boolean := body ? 'update' AND jsonb_typeof(body->'update') = 'array';
    has_delete boolean := body ? 'delete' AND jsonb_typeof(body->'delete') = 'array';
    item jsonb;
BEGIN
    -- Must have at least one operation
    IF NOT has_create AND NOT has_update AND NOT has_delete THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Must provide at least one of create, update, or delete');
    END IF;

    -- Cannot mix operations beyond supported combinations
    IF body - ARRAY['create', 'update', 'delete'] <> '{}'::jsonb THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Unexpected fields in rule batch payload');
    END IF;

    -- Validate create items
    IF has_create THEN
        FOR item IN SELECT * FROM jsonb_array_elements(body->'create') LOOP
            IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Each create item must be an object');
            END IF;
            -- Required: attribute, operator, values
            IF NOT (item ? 'attribute') OR jsonb_typeof(item->'attribute') IS DISTINCT FROM 'string' THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Field ''attribute'' is required for rule creation');
            END IF;
            IF NOT (item ? 'operator') OR item->>'operator' NOT IN ('in', 'eq', 'ne') THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Expected: ''in, eq, ne'' for field ''operator''');
            END IF;
            IF NOT (item ? 'values') OR jsonb_typeof(item->'values') IS DISTINCT FROM 'array'
               OR jsonb_array_length(item->'values') = 0 THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Field ''values'' must be a non-empty array');
            END IF;
        END LOOP;
    END IF;

    -- Validate update items
    IF has_update THEN
        FOR item IN SELECT * FROM jsonb_array_elements(body->'update') LOOP
            IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Each update item must be an object');
            END IF;
            -- Required: id, attribute, operator, values
            IF NOT (item ? 'id') OR jsonb_typeof(item->'id') IS DISTINCT FROM 'string' THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Field ''id'' is required for rule update');
            END IF;
            IF NOT (item ? 'attribute') OR jsonb_typeof(item->'attribute') IS DISTINCT FROM 'string' THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Field ''attribute'' is required for rule update');
            END IF;
            IF NOT (item ? 'operator') OR item->>'operator' NOT IN ('in', 'eq', 'ne') THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Expected: ''in, eq, ne'' for field ''operator''');
            END IF;
            IF NOT (item ? 'values') OR jsonb_typeof(item->'values') IS DISTINCT FROM 'array' THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Field ''values'' must be an array');
            END IF;
        END LOOP;
    END IF;

    -- Validate delete array
    IF has_delete THEN
        FOR item IN SELECT * FROM jsonb_array_elements(body->'delete') LOOP
            IF jsonb_typeof(item) IS DISTINCT FROM 'string' THEN
                PERFORM shop.api_error(400, 'invalid_data',
                    'Invalid request: Each delete item must be a rule ID string');
            END IF;
        END LOOP;
    END IF;

    -- Buy rules can only be added to buyget promotions
    IF lane = 'buy_rules' AND has_create THEN
        -- This check requires the promotion context; caller must verify type
        NULL; -- Placeholder: actual check happens in the batch function with promotion lookup
    END IF;
END
$$;

-- Check cross-tenant access for a promotion.
-- Returns true if the promotion belongs to the given tenant.
CREATE FUNCTION shop.p07_check_tenant_access(t text, promotion_id text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.promotion p
        WHERE p.id = shop.pid(t, promotion_id)
          AND p.metadata #>> '{_bloodline,tenant}' = t
          AND p.deleted_at IS NULL
    );
$$;

-- Check cross-tenant access for a campaign.
CREATE FUNCTION shop.p07_check_campaign_tenant(t text, campaign_id text)
RETURNS boolean LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.promotion_campaign c
        WHERE c.id = shop.pid(t, campaign_id)
          AND c.metadata #>> '{_bloodline,tenant}' = t
          AND c.deleted_at IS NULL
    );
$$;

-- Format a Medusa-style 404 error for promotions.
CREATE FUNCTION shop.p07_promotion_not_found(rid text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.api_error(404, 'not_found',
        'Promotion with id or code: ' || rid || ' was not found');
END
$$;

-- Format a Medusa-style 404 error for campaigns.
CREATE FUNCTION shop.p07_campaign_not_found(rid text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    PERFORM shop.api_error(404, 'not_found',
        'Campaign with id: ' || rid || ' was not found');
END
$$;

-- Validate idempotency key format for promotion-related operations.
-- Idempotency keys must be non-empty strings <= 128 bytes.
CREATE FUNCTION shop.p07_validate_idempotency_key(key text)
RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF key IS NULL OR btrim(key) = '' OR octet_length(key) > 128 THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Invalid request: Idempotency-Key must be a non-empty string up to 128 bytes');
    END IF;
END
$$;

-- Check if a rule ID exists within a promotion's lane.
-- Returns the rule record if found, otherwise raises 400.
CREATE FUNCTION shop.p07_find_rule_in_lane(promotion_id text, lane text, rule_id text)
RETURNS public.promotion_rule LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE
    rule public.promotion_rule;
    link_exists boolean;
BEGIN
    -- Check if the rule is linked to this promotion in the specified lane
    SELECT EXISTS (
        SELECT FROM public.promotion_rule r
        JOIN (
            SELECT promotion_rule_id FROM public.promotion_promotion_rule
            WHERE promotion_id = promotion_id AND lane = 'rules'
            UNION ALL
            SELECT promotion_rule_id FROM public.application_method_buy_rules ab
            JOIN public.promotion_application_method m ON m.id = ab.application_method_id
            WHERE m.promotion_id = promotion_id AND lane = 'buy_rules'
            UNION ALL
            SELECT promotion_rule_id FROM public.application_method_target_rules at
            JOIN public.promotion_application_method m ON m.id = at.application_method_id
            WHERE m.promotion_id = promotion_id AND lane = 'target_rules'
        ) links ON links.promotion_rule_id = r.id
        WHERE r.id = rule_id AND r.deleted_at IS NULL
    ) INTO link_exists;

    IF NOT link_exists THEN
        PERFORM shop.api_error(400, 'invalid_data',
            'Promotion rules with id - ' || rule_id || ' not found');
    END IF;

    SELECT * INTO rule FROM public.promotion_rule WHERE id = rule_id AND deleted_at IS NULL;
    RETURN rule;
END
$$;

-- Revoke execute permissions from PUBLIC on all validation helpers.
REVOKE EXECUTE ON FUNCTION
    shop.p07_validate_promotion_create(jsonb),
    shop.p07_validate_promotion_update(public.promotion, jsonb),
    shop.p07_validate_campaign_create(jsonb),
    shop.p07_validate_campaign_update(public.promotion_campaign, jsonb),
    shop.p07_validate_rule_batch(text, jsonb),
    shop.p07_check_tenant_access(text, text),
    shop.p07_check_campaign_tenant(text, text),
    shop.p07_promotion_not_found(text),
    shop.p07_campaign_not_found(text),
    shop.p07_validate_idempotency_key(text),
    shop.p07_find_rule_in_lane(text, text, text)
FROM PUBLIC;
