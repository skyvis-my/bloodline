-- P15 Customer Lane — SQL Write Operations Audit
--
-- This file documents the existing write operations for customers, customer groups,
-- exports, and invites. All core CREATE, UPDATE, DELETE, and batch operations are
-- already implemented in the following files:
--
-- Customer admin CRUD: native/admin/edits/10_customers.sql
--   shop.api_post_customers          -- POST /admin/customers (create)
--   shop.api_post_customers_one      -- POST /admin/customers/:id (update)
--   shop.api_customerremove_delete_customers_id -- DELETE /admin/customers/:id
--   shop.api_dataexports_customers   -- POST /admin/customers/export
--
-- Customer group CRUD: native/admin/edits/12_groups.sql
--   shop.api_groups_create           -- POST /admin/customer-groups
--   shop.api_post_customer_groups_one -- POST /admin/customer-groups/:id
--   shop.api_delete_customer_groups_one -- DELETE /admin/customer-groups/:id
--   shop.api_post_customer_groups_one_customers -- POST /admin/customer-groups/:id/customers
--   shop.api_post_customers_id_customer_groups  -- POST /admin/customers/:id/customer-groups
--
-- Invite lifecycle: native/admin/shipping/16_invites.sql
--   shop.api_post_invites            -- POST /admin/invites
--   shop.api_post_invites_one_resend -- POST /admin/invites/:id/resend
--   shop.api_delete_invites_one      -- DELETE /admin/invites/:id
--   shop.api_invite_accept           -- POST /admin/invites/accept
--
-- Store customer: native/sql/60_customers.sql
--   shop.customer_register           -- POST /store/customers
--   shop.customer_update             -- POST /store/customers/me
--
-- No new p15_* SQL functions are required for basic write operations.
-- See guides/parity/p15_customer/PATCHES.md for five architectural gaps that
-- require changes to files outside this lane's ownership.

-- Placeholder function to satisfy lane structure requirements.
-- Returns audit summary of existing write coverage.
CREATE FUNCTION shop.p15_write_audit() RETURNS jsonb
LANGUAGE sql STABLE SET search_path = pg_catalog AS $$
    SELECT jsonb_build_object(
        'lane', 'p15_customer',
        'role', 'sql_writes',
        'status', 'no_new_functions_required',
        'reason', 'all_core_write_operations_already_implemented',
        'existing_functions', jsonb_build_array(
            'shop.api_post_customers',
            'shop.api_post_customers_one',
            'shop.api_customerremove_delete_customers_id',
            'shop.api_dataexports_customers',
            'shop.api_groups_create',
            'shop.api_post_customer_groups_one',
            'shop.api_delete_customer_groups_one',
            'shop.api_post_customer_groups_one_customers',
            'shop.api_post_customers_id_customer_groups',
            'shop.api_post_invites',
            'shop.api_post_invites_one_resend',
            'shop.api_delete_invites_one',
            'shop.api_invite_accept',
            'shop.customer_register',
            'shop.customer_update'
        ),
        'gaps_documented_in', 'guides/parity/p15_customer/PATCHES.md',
        'gap_count', 5
    )
$$;

REVOKE EXECUTE ON FUNCTION shop.p15_write_audit() FROM PUBLIC;
