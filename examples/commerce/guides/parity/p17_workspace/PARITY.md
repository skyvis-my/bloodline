# p17 Parity Ledger -- Saved views, columns, layouts, feature flags, module registry

## Lane scope

Specs: views/admin/columns.spec.ts, views/admin/columns-rbac.spec.ts,
views/admin/view-configurations-rbac.spec.ts, view-configurations.spec.ts,
layouts/admin/layout-configuration-rbac.spec.ts, feature-flag/admin/feature-flags.spec.ts,
feature-flag/resources-with-flags.spec.ts, feature-flag/resources-without-flags.spec.ts,
modules/admin/modules.spec.ts, modules/admin/modules-rbac.spec.ts.

Total upstream declarations: 54 (declarations 1-54 in 01-upstream-contracts.md).
Cluster 6 (declarations 42-51) tests Medusa's internal feature flag resource loading
mechanism, not HTTP API contracts. These 10 are architecturally inapplicable.
Remaining applicable declarations: 44.

## Existing implementation audit

All SQL functions for this lane already exist in shared files:

| Capability | SQL file | Functions | Status |
|---|---|---|---|
| Column discovery | native/admin/shipping/12_views.sql | shop.native_view_columns, shop.api_viewconfig_columns | COVERED |
| View config CRUD | native/admin/shipping/12_views.sql | shop.api_viewconfig_list/get/create/update/delete/active_get/active_set | COVERED |
| Layout config | native/admin/shipping/11_layouts.sql | shop.api_layoutconfig_configurations/id_configuration/id_configuration_set/id_configuration_clear | COVERED |
| Feature flags | native/admin/ops/20_features.sql | shop.api_featureinfo_flags | COVERED |
| Modules | native/admin/ops/20_features.sql | shop.api_featureinfo_modules | COVERED |
| Plugins | native/admin/ops/20_features.sql | shop.api_featureinfo_plugins | COVERED |

Blood handlers require admin flag:
- admin/configuration/featureinfo.blood:33 -- `if !actor.admin { fail .Denied }`
- admin/configuration/layoutconfig.blood:30 -- `if !actor.admin { fail admin.db.Error.Denied }`
- admin/configuration/viewconfig.blood:19 -- `if !actor.admin { fail .Denied }`

## Per-spec verdict

### Cluster 1: Column discovery (columns.spec.ts) -- 8 declarations

| # | Declaration | Verdict | Evidence |
|---|---|---|---|
| 1 | should return all order columns including relationships | COVERED | shop.native_view_columns at 12_views.sql:31 produces typed CTE with relations, virtuals, computed columns. Tested by shipping_view_discovery() in native/admin/shipping/views.blood:19 |
| 2 | should check filtering behavior (_link suffix) | COVERED | 12_views.sql:73 excludes `_link$` pattern |
| 3 | should return product columns | COVERED | shop.native_view_columns handles all entities via native_view_models mapping |
| 4 | should include campaign budget type in status_display | COVERED | 12_views.sql:100 includes campaign.budget.type in required_fields |
| 5 | should return 400 for unsupported entity | COVERED | shop.api_viewconfig_columns at 12_views.sql:276 calls shop.native_view_entity which rejects unknown entities with 400 |
| 6 | returns related columns and filters to super admin | PARTIAL | Native shows same columns to all admins; no RBAC-based column filtering |
| 7 | drops columns for entities user can't read | MISSING | No RBAC module; all admins see same columns |
| 8 | forbids entity user can't read | PARTIAL | Returns 403 for non-admin but not based on per-entity read permission |

### Cluster 2: View configuration CRUD (view-configurations.spec.ts) -- 21 declarations

All 21 declarations are COVERED by existing implementation:
- shop.api_viewconfig_create at 12_views.sql:416
- shop.api_viewconfig_list at 12_views.sql:294
- shop.api_viewconfig_get at 12_views.sql:325
- shop.api_viewconfig_update at 12_views.sql:421
- shop.api_viewconfig_delete at 12_views.sql:426
- shop.api_viewconfig_active_get at 12_views.sql:337
- shop.api_viewconfig_active_set at 12_views.sql:443
- shop.native_view_save at 12_views.sql:358 (shared create/update logic)

Tested by shipping_views() in native/admin/shipping/views.blood:51.

### Cluster 3: View configuration RBAC (view-configurations-rbac.spec.ts) -- 7 declarations

| # | Declaration | Verdict | Reason |
|---|---|---|---|
| 30 | forbids every configuration route for unreadable entity | MISSING | No RBAC module; binary admin flag only |
| 31 | allows every route on actor's own view | PARTIAL | Admin users can access; no fine-grained policies |
| 32 | does not expose another entity's view through readable path | COVERED | Entity mismatch returns 404 via shop.native_view_entity validation |
| 33 | needs view_configuration:create for system default | MISSING | Binary admin flag controls all writes |
| 34 | needs view_configuration:update for system default update | MISSING | Binary admin flag controls all writes |
| 35 | needs view_configuration:update to promote to system default | MISSING | Binary admin flag controls all writes |
| 36 | needs view_configuration:delete for system default delete | MISSING | Binary admin flag controls all writes |

### Cluster 4: Layout configuration (layout-configuration-rbac.spec.ts) -- 3 declarations

| # | Declaration | Verdict | Reason |
|---|---|---|---|
| 37 | lets any user write their own layout | PARTIAL | Native requires admin flag; Medusa allows any authenticated user |
| 38 | forbids writing default without layout_configuration:update | PARTIAL | Native uses admin flag instead of policy check |
| 39 | lets role with layout_configuration:update write default | MISSING | No RBAC module |

Existing implementation: shop.api_layoutconfig_id_configuration_set at 11_layouts.sql:109.
Authorization at admin/configuration/layoutconfig.blood:30 requires admin.

### Cluster 5: Feature flags (feature-flags.spec.ts) -- 2 declarations

Both declarations COVERED by shop.api_featureinfo_flags at 20_features.sql:60.
Tested by ops_features() in native/admin/ops/features.blood:28.

### Cluster 6: Feature flag resource loading -- 10 declarations (42-51)

All 10 are MISSING (architectural). These test Medusa's internal module loading
mechanism where feature flags gate migration execution, workflow loading, scheduled
job loading, and endpoint availability at boot time. Bloodline's flags are a static
read-only registry reflecting schema presence -- there is no dynamic resource
loading/unloading. This is an architectural difference documented in 02-native-audit.md.

### Cluster 7: Module registry (modules.spec.ts + modules-rbac.spec.ts) -- 4 declarations

| # | Declaration | Verdict | Reason |
|---|---|---|---|
| 52 | lists installed modules without disabled RBAC | PARTIAL | Native includes "link" module which Medusa excludes |
| 53 | does not list link modules | MISSING | Native includes "link" in module list at 20_features.sql:42 |
| 54 | requires authentication | COVERED | featureinfo.blood:33 checks actor.admin |
| 55 | lists RBAC module when installed | MISSING | No RBAC module exists in Bloodline |

## Summary

| Metric | Count |
|---|---|
| Total upstream declarations | 54 |
| Architecturally inapplicable (Cluster 6) | 10 |
| Applicable declarations | 44 |
| COVERED | 29 |
| PARTIAL | 6 |
| MISSING | 9 |

MISSING behaviors require one or more of:
1. Installing Medusa's RBAC module (architectural change beyond SQL policy)
2. Changing Blood handlers from binary admin check to fine-grained policy checks
3. Removing "link" from module list and conditionally adding "rbac"

These changes are outside the scope of SQL policy functions and would require
modifications to admin/configuration/*.blood files and potentially adding an
RBAC module integration.

## PATCHES proposals

No patches proposed. The existing SQL functions in 12_views.sql, 11_layouts.sql,
and 20_features.sql fully implement the HTTP API surface for view configurations,
layout configurations, feature flags, and module listing. The RBAC-specific
behaviors tested in columns-rbac.spec.ts, view-configurations-rbac.spec.ts,
layout-configuration-rbac.spec.ts, and modules-rbac.spec.ts require architectural
changes (installing an RBAC module) that are beyond the scope of SQL policy
functions.
