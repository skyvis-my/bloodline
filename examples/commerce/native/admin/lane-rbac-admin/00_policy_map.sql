-- Migration: p01_rbac policy map for the Admin authorization gate.
--
-- Every row here is authorization configuration, not a test value. An admin route appears
-- only with the grants its own handler already depends on, a role states exactly which
-- resources it reaches, and a binding hands a role to one trusted request subject. The
-- subject arrives from the authenticated actor (the tenant and subject arguments
-- `shop.admin_request` already receives), never from request input, so a caller can never
-- choose its own role.
--
-- `role_super_admin` mirrors the upstream Super Admin role and is the only role holding the
-- single `*:*` grant. `shop.identity_super_role()` already resolves the super role from this
-- catalog rather than from a hardcoded handle, so revoking this row is the only way to move it.

ALTER TABLE public.rbac_role ADD COLUMN IF NOT EXISTS deleted_at timestamptz;

INSERT INTO public.rbac_role (id, name, description) VALUES
    ('role_super_admin', 'Super Admin', 'Holds every policy, including the `*:*` wildcard.'),
    ('role_catalog_editor', 'Catalog Editor', 'Prices and publishes the catalogue without moving money or stock.'),
    ('role_wide_operator', 'Wide Operator', 'Every operation on every governed resource, but never the wildcard pair.')
ON CONFLICT (id) DO NOTHING;

-- A grant is the (resource, action) pair an upstream `authorize([{resource, operation}])`
-- matcher asks for. `resource:*` covers every operation on one resource and `*:action`
-- covers one operation everywhere; neither implies the other, and neither is `*:*`.
INSERT INTO public.rbac_permission (id, role_id, resource, action) VALUES
    ('p01_super_all', 'role_super_admin', '*', '*'),
    -- Catalog Editor is deliberately short of the grants the gate must refuse: it reads
    -- prices but never writes them, reads fulfillment sets but cannot change them, and
    -- reads workflow executions but cannot run, cancel or retry one.
    ('p01_ce_price_list_read', 'role_catalog_editor', 'price_list', 'read'),
    ('p01_ce_price_list_create', 'role_catalog_editor', 'price_list', 'create'),
    ('p01_ce_price_list_update', 'role_catalog_editor', 'price_list', 'update'),
    ('p01_ce_price_list_delete', 'role_catalog_editor', 'price_list', 'delete'),
    ('p01_ce_price_read', 'role_catalog_editor', 'price', 'read'),
    ('p01_ce_product_read', 'role_catalog_editor', 'product', 'read'),
    ('p01_ce_product_create', 'role_catalog_editor', 'product', 'create'),
    ('p01_ce_product_update', 'role_catalog_editor', 'product', 'update'),
    ('p01_ce_fulfillment_set_read', 'role_catalog_editor', 'fulfillment_set', 'read'),
    ('p01_ce_service_zone_read', 'role_catalog_editor', 'service_zone', 'read'),
    ('p01_ce_stock_location_read', 'role_catalog_editor', 'stock_location', 'read'),
    ('p01_ce_workflow_execution_read', 'role_catalog_editor', 'workflow_execution', 'read')
ON CONFLICT (id) DO NOTHING;

-- Wide Operator holds all four operations on every resource the map below governs and still
-- lacks `*:*`, which is the distinction the workflow-run policy exists to enforce.
INSERT INTO public.rbac_permission (id, role_id, resource, action)
    SELECT 'p01_wide_' || wanted_resource.resource || '_' || wanted_action.action,
        'role_wide_operator', wanted_resource.resource, wanted_action.action
    FROM (VALUES ('fulfillment_set'), ('price'), ('price_list'), ('product'), ('service_zone'),
            ('stock_location'), ('workflow_execution')) AS wanted_resource(resource)
    CROSS JOIN (VALUES ('create'), ('delete'), ('read'), ('update')) AS wanted_action(action)
ON CONFLICT (id) DO NOTHING;

-- Bindings for the example's public fixture identities (`storefront/auth.blood`). They are
-- staff seats for a demo tenant, not a production default: a real deployment grants seats
-- through the staff-role surface, and a subject with no seat reaches no guarded route.
--
-- `wide` is the Wide Operator witness. Upstream runs the policy check before any lookup, so a
-- refusal on the run route is only attributable to the grant set when the actor is seated in the
-- same tenant as the workflow it is refused on; `demo/wide` is, and `second/admin` is not.
--
-- `second/admin` is the foreign tenant's own Super Admin, which is the actor the workflow studies
-- use for the tenant-miss 404: it passes the `*:*` gate exactly as an upstream Super Admin does,
-- and the handler then finds no execution scoped to its tenant. `rbac_actor_role` allows one live
-- seat per (tenant, subject), so the superseded binding is retired rather than left to widen the
-- union on a replayed install.
UPDATE public.rbac_actor_role SET deleted_at = now()
    WHERE tenant = 'second' AND subject = 'admin' AND role_id = 'role_wide_operator'
        AND deleted_at IS NULL;

INSERT INTO public.rbac_actor_role (tenant, subject, role_id) VALUES
    ('demo', 'admin', 'role_super_admin'),
    ('demo', 'colleague', 'role_catalog_editor'),
    ('demo', 'wide', 'role_wide_operator'),
    ('second', 'admin', 'role_super_admin')
ON CONFLICT (tenant, subject, role_id) DO NOTHING;

-- The route map. `route` is the persisted operation number `shop.admin_request` dispatches
-- on. `when_key` names a request-body array that makes one extra grant necessary, which is
-- how an upstream `authorizeIfNecessary(predicate, ...)` guard is expressed: a price list
-- with no prices needs no price policy, and a batch that creates prices does.
INSERT INTO public.rbac_route_policy (route, grant_resource, grant_action, when_key) VALUES
    -- POST /admin/price-lists, plus the price read the batch cases check afterwards.
    (170, 'price_list', 'create', ''),
    (170, 'price', 'create', 'prices'),
    (512, 'price', 'read', ''),
    -- POST /admin/price-lists/{id}/prices/batch: the list must be writable, and each of
    -- create, update and delete needs the matching price policy only when it carries rows.
    (862, 'price_list', 'update', ''),
    (862, 'price', 'create', 'create'),
    (862, 'price', 'update', 'update'),
    (862, 'price', 'delete', 'delete'),
    -- POST /admin/price-lists/{id}/products: detaching a product removes its prices.
    (863, 'price_list', 'update', ''),
    (863, 'price', 'delete', 'remove'),
    -- POST /admin/fulfillment-sets/{id}/service-zones.
    (544, 'fulfillment_set', 'update', ''),
    (544, 'service_zone', 'create', ''),
    (544, 'stock_location', 'update', ''),
    -- POST /admin/workflows-executions/{id}/run is the `*:*`-only operation.
    (1125, '*', '*', ''),
    -- POST /admin/workflows-executions/{id}/cancel and /compensation/retry.
    (1126, 'workflow_execution', 'read', ''),
    (1126, 'workflow_execution', 'update', ''),
    (1127, 'workflow_execution', 'read', ''),
    (1127, 'workflow_execution', 'update', '')
ON CONFLICT (route, grant_resource, grant_action, when_key) DO NOTHING;
