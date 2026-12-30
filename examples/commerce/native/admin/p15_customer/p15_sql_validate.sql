-- P15 Customer, Customer Group, Export, Invite validation helpers
-- These functions validate request bodies and return precise error codes matching Medusa 2.25.6 behavior.
-- All identifiers prefixed with p15_ to avoid collision with other lanes.

-- Validate admin customer create body against Medusa AdminCreateCustomer schema
-- Returns validated profile jsonb or raises 400
CREATE FUNCTION shop.p15_admin_customer_create_validate(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Allowed fields: email, company_name, first_name, last_name, phone, metadata, additional_data
    IF body - ARRAY['email','company_name','first_name','last_name','phone','metadata','additional_data'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Validate types: string or null for scalar fields
    IF EXISTS (
        SELECT FROM jsonb_each(body - ARRAY['metadata','additional_data'])
        WHERE jsonb_typeof(value) NOT IN ('string', 'null')
           OR octet_length(value#>>'{}') > CASE key
               WHEN 'email' THEN 254
               WHEN 'phone' THEN 32
               ELSE 128
           END
           OR (value <> '""'::jsonb AND (value#>>'{}') !~ '[^[:space:]]')
    ) THEN
        PERFORM shop.reject(400);
    END IF;
    -- Email format check if present and non-null
    IF body ? 'email' AND body->'email' <> 'null'::jsonb AND body->>'email' !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Metadata must be object or null
    IF body ? 'metadata' AND jsonb_typeof(body->'metadata') NOT IN ('object', 'null') THEN
        PERFORM shop.reject(400);
    END IF;
    -- Additional data must be object if present
    IF body ? 'additional_data' AND jsonb_typeof(body->'additional_data') <> 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb);
END $$;

-- Validate admin customer update body against Medusa AdminUpdateCustomer schema
-- Supports metadata merge semantics: empty string values remove keys
CREATE FUNCTION shop.p15_admin_customer_update_validate(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Same allowed fields as create
    IF body - ARRAY['email','company_name','first_name','last_name','phone','metadata','additional_data'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (
        SELECT FROM jsonb_each(body - ARRAY['metadata','additional_data'])
        WHERE jsonb_typeof(value) NOT IN ('string', 'null')
           OR octet_length(value#>>'{}') > CASE key
               WHEN 'email' THEN 254
               WHEN 'phone' THEN 32
               ELSE 128
           END
           OR (value <> '""'::jsonb AND (value#>>'{}') !~ '[^[:space:]]')
    ) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'email' AND body->'email' <> 'null'::jsonb AND body->>'email' !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'metadata' AND jsonb_typeof(body->'metadata') NOT IN ('object', 'null') THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'additional_data' AND jsonb_typeof(body->'additional_data') <> 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb);
END $$;

-- Validate store customer create body against Medusa StoreCreateCustomer schema
-- Note: Store validator does NOT include email in update, only in create
CREATE FUNCTION shop.p15_store_customer_create_validate(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    -- StoreCreateCustomer: email, company_name, first_name, last_name, phone, metadata
    IF body - ARRAY['email','company_name','first_name','last_name','phone','metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (
        SELECT FROM jsonb_each(body - 'metadata')
        WHERE jsonb_typeof(value) NOT IN ('string', 'null')
           OR octet_length(value#>>'{}') > CASE key
               WHEN 'email' THEN 254
               WHEN 'phone' THEN 32
               ELSE 128
           END
           OR (value <> '""'::jsonb AND (value#>>'{}') !~ '[^[:space:]]')
    ) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'email' AND body->'email' <> 'null'::jsonb AND body->>'email' !~ '^[^@[:space:]]+@[^@[:space:]]+[.][^@[:space:]]+$' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'metadata' AND jsonb_typeof(body->'metadata') NOT IN ('object', 'null') THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb);
END $$;

-- Validate store customer update body against Medusa StoreUpdateCustomer schema
-- StoreUpdateCustomer does NOT allow email changes
CREATE FUNCTION shop.p15_store_customer_update_validate(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    -- StoreUpdateCustomer: company_name, first_name, last_name, phone, metadata (NO email)
    IF body - ARRAY['company_name','first_name','last_name','phone','metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF EXISTS (
        SELECT FROM jsonb_each(body - 'metadata')
        WHERE jsonb_typeof(value) NOT IN ('string', 'null')
           OR octet_length(value#>>'{}') > CASE key
               WHEN 'phone' THEN 32
               ELSE 128
           END
           OR (value <> '""'::jsonb AND (value#>>'{}') !~ '[^[:space:]]')
    ) THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'metadata' AND jsonb_typeof(body->'metadata') NOT IN ('object', 'null') THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb);
END $$;

-- Validate customer group create/update body
-- Medusa returns 400 for duplicate names (not 409) due to unique constraint handling
CREATE FUNCTION shop.p15_group_validate(body jsonb, creating boolean) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE label text := body->>'name';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Creating requires name; updating may omit it
    IF creating THEN
        IF body - ARRAY['name','metadata','members'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
           OR label !~ '[^[:space:]]' OR octet_length(label) > 200 THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        IF body - ARRAY['name','metadata','members'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        IF body ? 'name' AND (jsonb_typeof(body->'name') IS DISTINCT FROM 'string'
           OR label !~ '[^[:space:]]' OR octet_length(label) > 200) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    IF body ? 'metadata' AND jsonb_typeof(body->'metadata') NOT IN ('object', 'null') THEN
        PERFORM shop.reject(400);
    END IF;
    -- Members array validation for batch operations
    IF body ? 'members' THEN
        IF jsonb_typeof(body->'members') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(body->'members') > 1000 OR jsonb_array_length(body->'members') = 0 THEN
            PERFORM shop.reject(400);
        END IF;
        IF EXISTS (
            SELECT FROM jsonb_array_elements(body->'members') AS m(value)
            WHERE jsonb_typeof(m.value) <> 'string'
               OR (m.value#>>'{}') COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
        ) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    RETURN coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb);
END $$;

-- Validate invite create body against Medusa AdminCreateInvite schema
-- Supports roles array with optional scopes for RBAC.
-- Delegates role/scope structure validation to shop.p15_validate_invite_roles when roles present.
CREATE FUNCTION shop.p15_invite_create_validate(body jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE email_address text := body->>'email';
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Strict: only email, roles, metadata, id, role (legacy) allowed
    IF body - ARRAY['id','email','role','roles','metadata'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Email is required and must be valid format
    IF jsonb_typeof(body->'email') IS DISTINCT FROM 'string'
       OR octet_length(email_address) NOT BETWEEN 1 AND 254
       OR email_address COLLATE "C" !~ '^[^@]+@[^@.]+([.][^@.]+)+$'
       OR email_address COLLATE "C" ~ '[^!-~]' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Optional id for custom external_id
    IF body ? 'id' AND (jsonb_typeof(body->'id') IS DISTINCT FROM 'string'
       OR body->>'id' COLLATE "C" !~ '^[a-z0-9][a-z0-9_-]{0,63}$') THEN
        PERFORM shop.reject(400);
    END IF;
    -- Legacy single role field (deprecated in favor of roles[])
    IF body ? 'role' THEN
        IF body->>'role' NOT IN ('admin','staff','viewer') THEN
            PERFORM shop.reject(400);
        END IF;
        IF body ? 'roles' THEN
            PERFORM shop.reject(400); -- Cannot mix legacy role with roles[]
        END IF;
    END IF;
    -- Roles array structural validation delegated to p15_validate_invite_roles in p15_sql_policy.sql
    -- That function also performs RBAC grant checks. Here we only validate the body shape.
    IF body ? 'roles' THEN
        IF jsonb_typeof(body->'roles') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(body->'roles') NOT BETWEEN 1 AND 8 THEN
            PERFORM shop.reject(400);
        END IF;
        -- Structural validation: each entry must have role_id (string) and optional scopes (array)
        DECLARE entry jsonb;
        BEGIN
            FOR entry IN SELECT value FROM jsonb_array_elements(body->'roles') LOOP
                IF jsonb_typeof(entry) IS DISTINCT FROM 'object'
                   OR entry - ARRAY['role_id','scopes'] <> '{}'::jsonb THEN
                    PERFORM shop.reject(400);
                END IF;
                IF jsonb_typeof(entry->'role_id') IS DISTINCT FROM 'string'
                   OR entry->>'role_id' = '' THEN
                    PERFORM shop.reject(400);
                END IF;
                IF entry ? 'scopes' THEN
                    IF jsonb_typeof(entry->'scopes') IS DISTINCT FROM 'array' THEN
                        PERFORM shop.reject(400);
                    END IF;
                    IF jsonb_array_length(entry->'scopes') NOT BETWEEN 1 AND 8 THEN
                        PERFORM shop.reject(400);
                    END IF;
                END IF;
            END LOOP;
        END;
    END IF;
    -- Metadata validation
    IF body ? 'metadata' AND (COALESCE(jsonb_typeof(body->'metadata'), 'null') NOT IN ('object','null')
       OR octet_length((body->'metadata')::text) > 2048) THEN
        PERFORM shop.reject(400);
    END IF;
    RETURN coalesce(nullif(body->'metadata', 'null'::jsonb), '{}'::jsonb);
END $$;

-- Validate invite accept body against Medusa AdminInviteAccept schema
CREATE FUNCTION shop.p15_invite_accept_validate(body jsonb) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Strict: only first_name, last_name allowed (email is ignored in native)
    IF body - ARRAY['first_name','last_name'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Both fields must be non-empty strings if present
    IF EXISTS (
        SELECT FROM jsonb_each(body)
        WHERE jsonb_typeof(value) <> 'string' OR octet_length(value#>>'{}') > 128
           OR (value#>>'{}') !~ '[^[:space:]]'
    ) THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Validate customer group membership change body (add/remove/members)
CREATE FUNCTION shop.p15_group_membership_validate(body jsonb, replace_mode boolean) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE additions text[]; removals text[];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' OR body = '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    IF replace_mode THEN
        -- Replace mode: only 'members' key allowed
        IF body - 'members' <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_typeof(body->'members') IS DISTINCT FROM 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(body->'members') > 1000 OR jsonb_array_length(body->'members') = 0 THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        -- Add/remove mode: only 'add' and 'remove' keys allowed
        IF body - ARRAY['add','remove'] <> '{}'::jsonb THEN
            PERFORM shop.reject(400);
        END IF;
        additions := ARRAY(SELECT value FROM jsonb_array_elements_text(COALESCE(body->'add','[]'::jsonb)) AS f(value));
        removals := ARRAY(SELECT value FROM jsonb_array_elements_text(COALESCE(body->'remove','[]'::jsonb)) AS f(value));
        -- Total limit 2000, no overlap between add and remove
        IF cardinality(additions) + cardinality(removals) > 2000 OR additions && removals THEN
            PERFORM shop.reject(400);
        END IF;
        -- Validate handle format
        IF EXISTS (
            SELECT FROM jsonb_array_elements(COALESCE(body->'add','[]'::jsonb) || COALESCE(body->'remove','[]'::jsonb)) AS h(value)
            WHERE jsonb_typeof(h.value) <> 'string'
               OR (h.value#>>'{}') COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
        ) THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
END $$;

-- Validate export request body against Medusa AdminExportCustomer schema
CREATE FUNCTION shop.p15_export_customer_validate(body jsonb, query_fields text[]) RETURNS text[]
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
DECLARE format text := coalesce(body->>'format', 'csv');
DECLARE batch_size integer;
DECLARE fields text[];
DECLARE default_fields text[] := ARRAY['id','subject','email','first_name','last_name','phone','created_at','updated_at'];
BEGIN
    IF jsonb_typeof(body) IS DISTINCT FROM 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    -- Only format, batch_size, filter, fields allowed
    IF body - ARRAY['fields','filter','format','batch_size'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Format must be csv or json
    IF body ? 'format' AND format NOT IN ('csv','json') THEN
        PERFORM shop.reject(400);
    END IF;
    -- Batch size validation
    IF body ? 'batch_size' THEN
        IF jsonb_typeof(body->'batch_size') IS DISTINCT FROM 'number'
           OR body->>'batch_size' !~ '^[0-9]{1,4}$' THEN
            PERFORM shop.reject(400);
        END IF;
        batch_size := (body->>'batch_size')::integer;
        IF batch_size NOT BETWEEN 1 AND 1000 THEN
            PERFORM shop.reject(400);
        END IF;
    END IF;
    -- Filter validation
    IF body ? 'filter' AND jsonb_typeof(body->'filter') <> 'object' THEN
        PERFORM shop.reject(400);
    END IF;
    IF body ? 'filter' AND (body->'filter') - ARRAY['id','subject','email'] <> '{}'::jsonb THEN
        PERFORM shop.reject(400);
    END IF;
    -- Fields validation
    IF body ? 'fields' THEN
        IF jsonb_typeof(body->'fields') <> 'array' THEN
            PERFORM shop.reject(400);
        END IF;
        IF jsonb_array_length(body->'fields') NOT BETWEEN 1 AND 16 THEN
            PERFORM shop.reject(400);
        END IF;
        IF EXISTS (SELECT FROM jsonb_array_elements(body->'fields') AS f(value) WHERE jsonb_typeof(value) <> 'string') THEN
            PERFORM shop.reject(400);
        END IF;
        fields := ARRAY(SELECT value FROM jsonb_array_elements_text(body->'fields') AS f(value));
        -- Check for duplicates
        IF (SELECT count(DISTINCT f) FROM unnest(fields) AS f(f)) <> cardinality(fields) THEN
            PERFORM shop.reject(400);
        END IF;
        -- Fields must be subset of defaults
        IF NOT fields <@ default_fields THEN
            PERFORM shop.reject(400);
        END IF;
        -- If query also has fields, they must match
        IF query_fields IS NOT NULL AND fields <> query_fields THEN
            PERFORM shop.reject(400);
        END IF;
    ELSE
        fields := coalesce(query_fields, default_fields);
    END IF;
    RETURN fields;
END $$;

-- Validate token format for invite accept (UUID v4 pattern)
CREATE FUNCTION shop.p15_validate_invite_token(token text) RETURNS void
LANGUAGE plpgsql IMMUTABLE SET search_path = pg_catalog AS $$
BEGIN
    IF token COLLATE "C" !~ '^[a-fA-F0-9]{8}(-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}$' THEN
        PERFORM shop.reject(400);
    END IF;
END $$;

-- Check if customer exists within tenant (for unknown ID validation)
CREATE FUNCTION shop.p15_customer_exists(t text, rid text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.customer c
        WHERE c.metadata->>'tenant' = t AND c.deleted_at IS NULL
          AND (c.id = rid OR c.metadata->>'subject' = rid)
    )
$$;

-- Check if customer group exists within tenant (for unknown ID validation)
CREATE FUNCTION shop.p15_group_exists(t text, gid text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.customer_group g
        WHERE g.id = gid AND g.metadata->>'tenant' = t AND g.deleted_at IS NULL
    )
$$;

-- Check if invite exists within tenant and is not accepted/deleted
CREATE FUNCTION shop.p15_invite_active(t text, iid text) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT EXISTS (
        SELECT FROM public.invite i
        WHERE i.id = shop.pid(t, iid) AND i.metadata->>'tenant' = t
          AND NOT i.accepted AND i.deleted_at IS NULL
    )
$$;

-- Validate cross-tenant access: ensure resource belongs to tenant
-- Returns true if accessible, caller should reject(404) if false
CREATE FUNCTION shop.p15_assert_tenant(t text, resource_type text, resource_id text) RETURNS void
LANGUAGE plpgsql STABLE SET search_path = pg_catalog AS $$
DECLARE found boolean;
BEGIN
    IF resource_type = 'customer' THEN
        found := shop.p15_customer_exists(t, resource_id);
    ELSIF resource_type = 'group' THEN
        found := shop.p15_group_exists(t, resource_id);
    ELSIF resource_type = 'invite' THEN
        found := shop.p15_invite_active(t, resource_id);
    ELSE
        PERFORM shop.reject(400);
    END IF;
    IF NOT found THEN
        PERFORM shop.reject(404);
    END IF;
END $$;

REVOKE EXECUTE ON ALL FUNCTIONS IN SCHEMA shop FROM PUBLIC;
