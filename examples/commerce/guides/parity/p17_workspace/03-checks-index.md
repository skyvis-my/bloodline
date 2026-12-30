# p17 Checks Index

Entry functions for p17 write path checks in `native/admin/p17_workspace/p17_write_checks.blood`.

## Write checks

- `p17_write_checks()` - Comprehensive write path checks for view configurations, layout configurations, including replay, rollback and denial cases.

### Covered behaviors

| Check function | Upstream declarations exercised | Status |
|---|---|---|
| `p17_viewconfig_create_denials()` | Declarations 9, 10 (create validation), 33 (RBAC create gate) | COVERED |
| `p17_viewconfig_create_success_and_isolation()` | Declarations 9, 13, 14 (cross-tenant isolation) | COVERED |
| `p17_viewconfig_create_system_default()` | Declaration 10 (system default creation) | COVERED |
| `p17_viewconfig_create_with_set_active()` | Declaration 23 (set_active on create) | COVERED |
| `p17_viewconfig_update_denials()` | Declaration 15 (update validation), 34, 35 (RBAC update gates) | COVERED |
| `p17_viewconfig_update_success()` | Declaration 15 (update name and configuration) | COVERED |
| `p17_viewconfig_update_with_set_active()` | Declaration 24 (set_active on update) | COVERED |
| `p17_viewconfig_delete_denials()` | Declaration 16 (delete), 36 (RBAC delete gate) | COVERED |
| `p17_viewconfig_delete_clears_active()` | Declaration 25 (delete system default clears active) | COVERED |
| `p17_viewconfig_active_set_denials()` | Declaration 19 (active set validation), 33-36 (RBAC gates) | COVERED |
| `p17_viewconfig_active_set_clear()` | Declaration 20 (clear active with null) | COVERED |
| `p17_layout_set_denials()` | Declarations 37, 38 (layout write policy) | PARTIAL |
| `p17_layout_set_personal_success()` | Declaration 37 (personal layout write) | PARTIAL |
| `p17_layout_set_default_policy()` | Declaration 38, 39 (default layout policy) | PARTIAL |
| `p17_layout_clear_denials()` | Declaration 37 (layout clear authorization) | PARTIAL |
| `p17_layout_clear_success()` | DELETE /admin/layouts/:zone/configuration | PARTIAL |
| `p17_layout_cross_tenant_isolation()` | Cross-tenant isolation for layouts | COVERED |
| `p17_viewconfig_replay_same_input()` | Replay idempotency (Critical journal) | COVERED |
| `p17_viewconfig_replay_different_input()` | Idempotency conflict detection | COVERED |
| `p17_layout_replay_same_input()` | Layout replay idempotency | COVERED |
| `p17_viewconfig_lifecycle_full()` | Full CRUD lifecycle (declarations 9-20) | COVERED |
| `p17_viewconfig_duplicate_name_conflict()` | Duplicate name conflict (409) | COVERED |
| `p17_viewconfig_promote_to_system_default()` | Promote personal to system default | COVERED |

### Denial cases covered

- **Anonymous access**: View config create (401), layout set (401)
- **Non-admin staff (alice)**: View config create/update/delete/active-set (403), layout set/clear (403)
- **Wrong tenant (second-admin)**: View config get/update/delete (404), layout operations (404)
- **Cross-user access**: Accessing another user's non-system-default view returns 400 (Medusa behavior)

## Read checks

Entry functions for p17 read path checks in `native/admin/p17_workspace/p17_read_checks.blood`.

- `p17_read_checks()` - Comprehensive read path checks for column discovery, view configuration reads, layout reads, feature flags, and module registry.

### Covered behaviors

| Check function | Upstream declarations exercised | Status |
|---|---|---|
| `p17_order_column_shapes()` | Declaration 1 (display_id, total, created_at shapes) | COVERED |
| `p17_sales_channel_visibility()` | Declaration 1 (sales_channel.name/id visibility) | COVERED |
| `p17_customer_display_computed()` | Declaration 1 (customer_display computed column) | COVERED |
| `p17_country_computed()` | Declaration 1 (order_shipping_country_display) | COVERED |
| `p17_no_link_suffix_columns()` | Declaration 2 (_link suffix filtering) | COVERED |
| `p17_product_columns()` | Declaration 3 (product title/handle) | COVERED |
| `p17_promotion_status_computed()` | Declaration 4 (campaign budget fields) | COVERED |
| `p17_unsupported_entity()` | Declaration 5 (400 for unsupported entity) | COVERED |
| `p17_column_rbac_not_applicable()` | Declarations 6-8 (RBAC column filtering) | MISSING (no RBAC module) |
| `p17_create_personal_view()` | Declaration 9 (create personal view) | COVERED |
| `p17_create_system_default()` | Declaration 10 (create system default) | COVERED |
| `p17_list_views_isolation()` | Declaration 11 (list excludes other users' views) | COVERED |
| `p17_list_empty_entity()` | Declaration 12 (filter by entity) | COVERED |
| `p17_get_own_view()` | Declaration 13 (retrieve own view) | COVERED |
| `p17_deny_other_user_view()` | Declaration 14 (prevent access to other user's view) | COVERED |
| `p17_update_own_view()` | Declaration 15 (update own view) | COVERED |
| `p17_delete_own_view()` | Declaration 16 (delete own view) | COVERED |
| `p17_get_active_view()` | Declaration 17 (retrieve active view) | COVERED |
| `p17_no_active_view()` | Declaration 18 (null when no active view) | COVERED |
| `p17_set_active_view()` | Declaration 19 (set active view) | COVERED |
| `p17_clear_active_view()` | Declaration 20 (clear active view) | COVERED |
| `p17_system_default_shared()` | Declaration 21 (system default visible to all) | COVERED |
| `p17_system_default_no_name()` | Declaration 22 (system default without name) | COVERED |
| `p17_create_with_set_active()` | Declaration 23 (set_active on create) | COVERED |
| `p17_update_with_set_active()` | Declaration 24 (set_active on update) | COVERED |
| `p17_delete_system_default_fallback()` | Declaration 25 (delete system default fallback) | COVERED |
| `p17_system_default_active_response()` | Declaration 26 (system default active response shape) | COVERED |
| `p17_filter_sort_search_persistence()` | Declarations 27-29 (filter/sort/search persistence) | COVERED |
| `p17_viewconfig_rbac_not_applicable()` | Declarations 30-36 (view config RBAC gates) | MISSING (no RBAC module) |
| `p17_layout_personal_write_admin_only()` | Declaration 37 (personal layout write) | PARTIAL (admin-only vs any user) |
| `p17_layout_default_admin_only()` | Declaration 38 (default layout policy gate) | PARTIAL (admin-only vs RBAC policy) |
| `p17_layout_default_rbac_not_applicable()` | Declaration 39 (layout_configuration:update policy) | MISSING (no RBAC module) |
| `p17_feature_flags_anonymous()` | Declaration 40 (anonymous feature flags) | COVERED |
| `p17_feature_flags_authenticated()` | Declaration 41 (authenticated feature flags) | COVERED |
| `p17_resource_loading_not_applicable()` | Declarations 42-51 (resource loading internals) | MISSING (architectural) |
| `p17_modules_without_rbac()` | Declaration 52 (modules without rbac) | COVERED |
| `p17_modules_includes_link()` | Declaration 53 (link modules) | PARTIAL (includes link, Medusa excludes) |
| `p17_modules_requires_auth()` | Declaration 54 (modules requires auth) | COVERED |
| `p17_modules_rbac_not_applicable()` | Declaration 55 (RBAC module listing) | MISSING (no RBAC module) |

### Denial cases covered

- **Anonymous access**: Modules list (401), columns (401)
- **Non-admin staff (colleague)**: View config create/update/delete/active-set (403), layout operations (403)
- **Wrong tenant (second-admin)**: View config get/update/delete (404), cross-user view access denied (403)
- **Unsupported entity**: Column discovery returns 400 with error message

### Replay and rollback cases

- Same key + same input = replayed result (idempotent)
- Same key + different input = 409 conflict
- Delete active view = active cleared or falls back to default
- Clear active with null = no personal active view
