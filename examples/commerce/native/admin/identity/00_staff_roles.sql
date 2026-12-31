-- Staff role catalog and permission resolution.
--
-- Before this lane, a role seat was only shape-checked: `shop.staffroles_assignment`
-- accepted any handle that matched the role alphabet, so a mistyped or since-deleted
-- role produced a seat that silently resolved to no access at all. These functions make
-- the catalog authoritative and give the native runtime the wildcard expansion that
-- `resource:*`, `*:action` and `*:*` grants need before a role can be used for anything.

-- The resource universe a `*:action` grant expands against. A resource joins this list
-- only when an admin surface actually answers to it, so an expansion never advertises
-- access to a route that would then refuse the caller.
CREATE FUNCTION shop.identity_resources() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT ARRAY['collection', 'coupon', 'customer', 'file', 'fulfillment', 'inventory',
        'location', 'order', 'payment', 'price_list', 'product', 'promotion', 'region',
        'reservation', 'sales_channel', 'shipping_option', 'store']::text[]
$$;

CREATE FUNCTION shop.identity_operations() RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT ARRAY['create', 'delete', 'read', 'update']::text[]
$$;

INSERT INTO public.rbac_role (id, name, description) VALUES
    ('admin', 'Admin', 'Full access to every commerce resource.'),
    ('staff', 'Staff', 'Day to day storefront operations.'),
    ('viewer', 'Viewer', 'Read only catalogue access.'),
    ('reviewer', 'Reviewer', 'Catalogue editing without pricing control.'),
    ('ops', 'Operations', 'Inventory, locations and fulfilment.'),
    ('auditor', 'Auditor', 'Read access across every resource.')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.rbac_permission (id, role_id, resource, action) VALUES
    ('rp_admin_all', 'admin', '*', '*'),
    ('rp_viewer_product', 'viewer', 'product', 'read'),
    ('rp_staff_product', 'staff', 'product', 'read'),
    ('rp_staff_order_read', 'staff', 'order', 'read'),
    ('rp_staff_order_update', 'staff', 'order', 'update'),
    ('rp_staff_customer', 'staff', 'customer', 'read'),
    ('rp_reviewer_product', 'reviewer', 'product', 'read'),
    ('rp_reviewer_update', 'reviewer', 'product', 'update'),
    ('rp_ops_inventory_read', 'ops', 'inventory', 'read'),
    ('rp_ops_inventory_update', 'ops', 'inventory', 'update'),
    ('rp_ops_location', 'ops', 'location', '*'),
    ('rp_auditor_read', 'auditor', '*', 'read')
ON CONFLICT (id) DO NOTHING;

-- The super admin role is whatever the catalog says holds `*:*` rather than a hardcoded
-- handle, so granting or revoking the wildcard is the only way to change the rule.
CREATE FUNCTION shop.identity_super_role() RETURNS text
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT min(p.role_id) FROM public.rbac_permission p
    WHERE p.resource = '*' AND p.action = '*'
$$;

-- Seats encode their scope inside the join key: a bare handle is global, `store:id:role`
-- is scoped. Resolution always works on the trailing handle.
CREATE FUNCTION shop.identity_handles(seats text[]) RETURNS text[]
LANGUAGE sql IMMUTABLE SET search_path = pg_catalog AS $$
    SELECT coalesce((SELECT array_agg(handle ORDER BY handle COLLATE "C")
        FROM (SELECT DISTINCT coalesce(nullif(split_part(seat, ':', 3), ''), seat) AS handle
            FROM unnest(coalesce(seats, '{}'::text[])) AS requested(seat)) AS unique_handles),
        '{}'::text[])
$$;

CREATE FUNCTION shop.identity_roles_known(seats text[]) RETURNS boolean
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT coalesce(bool_and(EXISTS (SELECT 1 FROM public.rbac_role catalog
            WHERE catalog.id = wanted.handle AND catalog.deleted_at IS NULL)), false)
    FROM (SELECT DISTINCT handle
        FROM unnest(shop.identity_handles(seats)) AS held(handle)) AS wanted
$$;

-- Expansion happens here rather than at the gate: a stored grant is three characters of
-- text, and the console needs the literal set the grant currently covers.
CREATE FUNCTION shop.identity_permissions(role_ids text[]) RETURNS text[]
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    WITH held_grants AS (
        SELECT DISTINCT p.resource, p.action FROM public.rbac_permission p
        WHERE p.role_id = ANY(coalesce(role_ids, '{}'::text[]))
    ), expanded AS (
        SELECT resource || ':' || action AS permission FROM held_grants
            WHERE resource <> '*' AND action <> '*'
        UNION
        SELECT g.resource || ':' || o.value FROM held_grants g
            CROSS JOIN unnest(shop.identity_operations()) AS o(value)
            WHERE g.resource <> '*' AND g.action = '*'
        UNION
        SELECT r.value || ':' || g.action FROM held_grants g
            CROSS JOIN unnest(shop.identity_resources()) AS r(value)
            WHERE g.resource = '*' AND g.action <> '*'
        UNION
        SELECT r.value || ':' || o.value FROM held_grants g
            CROSS JOIN unnest(shop.identity_resources()) AS r(value)
            CROSS JOIN unnest(shop.identity_operations()) AS o(value)
            WHERE g.resource = '*' AND g.action = '*'
        UNION
        SELECT '*:*' FROM held_grants WHERE resource = '*' AND action = '*'
    )
    SELECT coalesce(array_agg(permission ORDER BY permission COLLATE "C"), '{}'::text[])
    FROM expanded
$$;

-- Roles this caller may hand out without widening its own reach. A role with no grants is
-- never covered, because nothing vouches for what it will access once assigned.
CREATE FUNCTION shop.identity_covered(role_ids text[], granted text[]) RETURNS text[]
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    WITH candidate AS (
        SELECT catalog.id AS role_id,
            shop.identity_permissions(ARRAY[catalog.id]) AS needs
        FROM public.rbac_role catalog WHERE catalog.deleted_at IS NULL
    )
    SELECT coalesce(array_agg(role_id ORDER BY role_id COLLATE "C"), '{}'::text[])
    FROM candidate
    WHERE cardinality(needs) > 0
        AND NOT (role_id = ANY(coalesce(role_ids, '{}'::text[])))
        AND needs <@ coalesce(granted, '{}'::text[])
$$;

CREATE FUNCTION shop.identity_availability(physical_id text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    WITH held AS (
        SELECT coalesce(array_agg(seat.rbac_role_id ORDER BY seat.rbac_role_id COLLATE "C"),
            '{}'::text[]) AS seats
        FROM public.user_rbac_role seat
        WHERE seat.user_id = physical_id AND seat.deleted_at IS NULL
            AND strpos(seat.rbac_role_id, ':') = 0
    ), resolved AS (
        SELECT shop.identity_handles(seats) AS role_ids,
            shop.identity_permissions(shop.identity_handles(seats)) AS permissions
        FROM held
    )
    SELECT jsonb_build_object('permissions', to_jsonb(permissions),
        'covered_roles', to_jsonb(shop.identity_covered(role_ids, permissions)))
    FROM resolved
$$;

CREATE FUNCTION shop.identity_assigned(physical_id text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = pg_catalog AS $$
    SELECT coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
        'id', catalog.id, 'name', catalog.name,
        'scope', CASE WHEN strpos(seat.rbac_role_id, ':') > 0 THEN split_part(seat.rbac_role_id, ':', 1) END,
        'scope_id', nullif(split_part(seat.rbac_role_id, ':', 2), '')))
        ORDER BY seat.rbac_role_id COLLATE "C"), '[]'::jsonb)
    FROM public.user_rbac_role seat
    JOIN public.rbac_role catalog ON catalog.id = coalesce(
        nullif(split_part(seat.rbac_role_id, ':', 3), ''), seat.rbac_role_id)
    WHERE seat.user_id = physical_id AND seat.deleted_at IS NULL AND catalog.deleted_at IS NULL
$$;

-- Serialize removals across different staff rows before counting remaining holders.
CREATE FUNCTION shop.identity_strands_super(physical_id text, seats text[]) RETURNS boolean
LANGUAGE plpgsql VOLATILE SET search_path = pg_catalog AS $$
DECLARE
    tenant_id text;
    super_id text := shop.identity_super_role();
BEGIN
    IF super_id IS NULL OR NOT (super_id = ANY(seats)) THEN RETURN false; END IF;
    SELECT u.metadata->>'tenant' INTO STRICT tenant_id FROM public."user" u WHERE u.id = physical_id;
    PERFORM pg_advisory_xact_lock(hashtextextended('staff-super:' || tenant_id, 0));
    RETURN EXISTS (SELECT FROM public.user_rbac_role mine
        WHERE mine.user_id = physical_id AND mine.deleted_at IS NULL AND mine.rbac_role_id = super_id)
        AND NOT EXISTS (SELECT FROM public.user_rbac_role other
            JOIN public."user" u ON u.id = other.user_id
            WHERE other.user_id <> physical_id AND other.deleted_at IS NULL
                AND u.deleted_at IS NULL AND u.metadata->>'tenant' = tenant_id
                AND other.rbac_role_id = super_id);
END $$;
