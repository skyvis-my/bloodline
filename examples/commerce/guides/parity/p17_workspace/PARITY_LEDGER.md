# p17 Parity Ledger -- WRITE Operations

## Scope

Lane specs covering write operations:
- view-configurations.spec.ts (create, update, delete, active set)
- layouts/admin/layout-configuration-rbac.spec.ts (layout set/clear)
- views/admin/view-configurations-rbac.spec.ts (RBAC-gated CRUD)

## Existing Implementation

### View Configuration Writes

All view configuration write operations are implemented in `native/admin/shipping/12_views.sql`:

| Operation | SQL Function | Route | Status |
|-----------|-------------|-------|--------|
| Create personal/system default view | `shop.api_viewconfig_create` | POST /admin/views/{entity}/configurations | COVERED |
| Update view (including set_active flag) | `shop.api_viewconfig_update` | POST /admin/views/{entity}/configurations/{id} | COVERED |
| Delete view (triggers unpick if active) | `shop.api_viewconfig_delete` | DELETE /admin/views/{entity}/configurations/{id} | COVERED |
| Set active view | `shop.api_viewconfig_active_set` | POST /admin/views/{entity}/configurations/active | COVERED |
| Clear active view (via delete) | `shop.api_viewconfig_delete` + `shop.native_view_unpick` | DELETE /admin/views/{entity}/configurations/{id} | COVERED |

**Request body validation** (12_views.sql:378-414):
- Personal views require non-empty name (400 if missing)
- System defaults allow null name
- Configuration must have visible_columns and column_order arrays
- Rejects unknown configuration keys, invalid column references, tenant injection attempts
- Validates column_widths, filters, sorting, search types
- Enforces limit <= 100, offset <= 10000 for list operations

**State transitions**:
- Creating with `set_active: true` sets preference via `shop.native_view_pick` (12_views.sql:412)
- Updating with `set_active: true` switches active preference (12_views.sql:412)
- Deleting a view clears preference if it was active via `shop.native_view_unpick` (12_views.sql:246)
- Deleting a system default causes active to fall back to code defaults

**Tenant isolation**: All operations use tenant-qualified IDs via `shop.pid(t, ...)` pattern. Cross-tenant access returns 404.

**Tested by**: `shipping_views()` in `native/admin/shipping/views.blood:51`

### Layout Configuration Writes

All layout write operations are implemented in `native/admin/shipping/11_layouts.sql`:

| Operation | SQL Function | Route | Status |
|-----------|-------------|-------|--------|
| Set personal/default layout | `shop.api_layoutconfig_id_configuration_set` | POST /admin/layouts/{zone}/configuration | COVERED |
| Clear personal layout | `shop.api_layoutconfig_id_configuration_clear` | DELETE /admin/layouts/{zone}/configuration | COVERED |

**Request body validation** (11_layouts.sql:109-162):
- Requires configuration object with widgets record
- Widget keys must match `[a-z][a-z0-9_.-]{0,127}` pattern
- Widget values must be objects with optional hidden (boolean), section (string), order (number)
- Body size limited to 16384 bytes
- Zone ID validated via `shop.shipping_layout_validate_id`

**State transitions**:
- Setting `is_default: true` creates/updates system default layout
- Setting personal layout overrides default for that user
- Clearing personal layout falls back to default

**Tenant isolation**: Zone IDs are tenant-qualified via `shop.shipping_layout_prefix(t)` (11_layouts.sql:14).

**Tested by**: `shipping_layout_preferences()` in `native/admin/shipping/layouts.blood:8`

## Missing WRITE Capabilities

### RBAC-Gated Write Operations

The following write operations from Medusa specs require fine-grained RBAC policies that Bloodline does not implement:

| Spec | Operation | Required Policy | Native Behavior | Gap |
|------|-----------|-----------------|-----------------|-----|
| view-configurations-rbac.spec.ts:191 | Create system default view | view_configuration:create | Admin-only (binary flag) | No per-resource policy |
| view-configurations-rbac.spec.ts:208 | Update system default view | view_configuration:update | Admin-only (binary flag) | No per-resource policy |
| view-configurations-rbac.spec.ts:233 | Promote view to system default | view_configuration:update | Admin-only (binary flag) | No per-resource policy |
| view-configurations-rbac.spec.ts:257 | Delete system default view | view_configuration:delete | Admin-only (binary flag) | No per-resource policy |
| layout-configuration-rbac.spec.ts:69 | Write default layout | layout_configuration:update | Admin-only (binary flag) | No per-resource policy |

**Reason**: Bloodline uses a binary admin flag for authorization. There is no RBAC module, no per-resource policies, and no way to grant `view_configuration:create/update/delete` or `layout_configuration:update` to specific roles. Implementing these would require adding an RBAC module to Bloodline, which is outside this lane's scope.

**Verdict**: MISSING (architectural constraint)

### Layout Personal Write Access

Medusa allows any authenticated user to write their own personal layout (layout-configuration-rbac.spec.ts:58). Bloodline restricts all layout operations to admin users.

**Reason**: The native authorization model checks `bloodline.is_admin(who)` before allowing any layout operation (11_layouts.sql:111). This differs from Medusa where personal layout writes don't require special permissions.

**Verdict**: PARTIAL (authorization model differs)

## Filter/Sort/Search Persistence

The upstream specs test that filters, sorting, and search strings persist through create and update operations (view-configurations.spec.ts:772-893). The native implementation stores these in the configuration JSONB column and returns them verbatim. The `shop.native_view_shape` function validates the structure but does not enforce specific filter semantics.

**Coverage**: The configuration JSONB is stored and retrieved as-is. The native test `shipping_views()` exercises basic create/retrieve but does not explicitly test filter persistence round-trips with complex nested filter objects.

**Verdict**: PARTIAL (storage works, explicit filter round-trip tests not in native suite)

## Summary

| Capability | Upstream Specs | Native Implementation | Verdict |
|------------|---------------|----------------------|---------|
| View config create | view-configurations.spec.ts:42,69 | shop.api_viewconfig_create | COVERED |
| View config update | view-configurations.spec.ts:257 | shop.api_viewconfig_update | COVERED |
| View config delete | view-configurations.spec.ts:302 | shop.api_viewconfig_delete | COVERED |
| View config active set | view-configurations.spec.ts:400 | shop.api_viewconfig_active_set | COVERED |
| View config set_active flag | view-configurations.spec.ts:569,602 | Supported in create/update | COVERED |
| View config system default without name | view-configurations.spec.ts:545 | Allowed when is_system_default=true | COVERED |
| View config RBAC gates | view-configurations-rbac.spec.ts | Binary admin flag only | MISSING |
| Layout set personal | layout-configuration-rbac.spec.ts:58 | Admin-only restriction | PARTIAL |
| Layout set default | layout-configuration-rbac.spec.ts:81 | Admin-only (matches RBAC gate) | COVERED |
| Layout clear personal | layout-configuration-rbac.spec.ts | Admin-only restriction | PARTIAL |
| Filter/sort/search persistence | view-configurations.spec.ts:772-893 | Stored in JSONB, not explicitly tested | PARTIAL |

## Recommendations

1. **RBAC module**: To achieve full parity with Medusa's RBAC-gated write operations, Bloodline would need an RBAC module with per-resource policies. This is an architectural addition beyond this lane.

2. **Layout personal access**: Consider relaxing layout write authorization to allow any authenticated user to manage their own personal layouts, matching Medusa's behavior. This would require modifying `shop.api_layoutconfig_id_configuration_set` and `shop.api_layoutconfig_id_configuration_clear` in 11_layouts.sql.

3. **Filter round-trip tests**: Add explicit tests for filter/sort/search persistence in the native test suite to verify complex nested filter objects survive create/update cycles.
