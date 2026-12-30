# p17 Native Audit -- Saved views, columns, layouts, feature flags, module registry

## Scope

Lane specs: views/admin/columns.spec.ts, views/admin/columns-rbac.spec.ts,
views/admin/view-configurations-rbac.spec.ts, view-configurations.spec.ts,
layouts/admin/layout-configuration-rbac.spec.ts, feature-flag/admin/feature-flags.spec.ts,
feature-flag/resources-with-flags.spec.ts, feature-flag/resources-without-flags.spec.ts,
modules/admin/modules.spec.ts, modules/admin/modules-rbac.spec.ts.

## Existing shop SQL functions (do not duplicate)

### View configuration (native/admin/shipping/12_views.sql)
- `shop.native_view_models()` -- entity-to-model mapping (37 entities)
- `shop.native_view_entity(raw)` -- validate and normalize entity name
- `shop.native_view_columns(t, named)` -- full column discovery with relations, virtuals, computed, defaults, filters
- `shop.native_view_record(c)` -- serialize view_configuration row
- `shop.native_view_keys(shape, listed)` -- validate column key arrays
- `shop.native_view_shape(shape, work)` -- validate configuration object
- `shop.native_view_preference_key(t, named)` -- preference storage key
- `shop.native_view_preference(t, who, named)` -- read active view preference
- `shop.native_view_pick(t, who, named, picked)` -- set active view preference
- `shop.native_view_unpick(t, named, discarded)` -- clear preference when system default deleted
- `shop.api_viewconfig_entities(t, who, rid, sub_id, third_id, body)` -- GET /admin/views/entities
- `shop.api_viewconfig_columns(t, who, rid, sub_id, third_id, body)` -- GET /admin/views/{id}/columns
- `shop.api_viewconfig_list(t, who, rid, sub_id, third_id, body)` -- GET /admin/views/{id}/configurations
- `shop.api_viewconfig_get(t, who, rid, sub_id, third_id, body)` -- GET /admin/views/{id}/configurations/{child}
- `shop.api_viewconfig_active_get(t, who, rid, sub_id, third_id, body)` -- GET /admin/views/{id}/configurations/active
- `shop.native_view_save(t, who, rid, target, data)` -- shared create/update logic
- `shop.api_viewconfig_create(t, who, rid, sub_id, third_id, body)` -- POST /admin/views/{id}/configurations
- `shop.api_viewconfig_update(t, who, rid, sub_id, third_id, body)` -- POST /admin/views/{id}/configurations/{child}
- `shop.api_viewconfig_delete(t, who, rid, sub_id, third_id, body)` -- DELETE /admin/views/{id}/configurations/{child}
- `shop.api_viewconfig_active_set(t, who, rid, sub_id, third_id, body)` -- POST /admin/views/{id}/configurations/active

### Layout configuration (native/admin/shipping/11_layouts.sql)
- `shop.shipping_layout_prefix(t)` -- tenant-qualified zone prefix
- `shop.shipping_layout_record(row_data, zone)` -- serialize layout row
- `shop.shipping_layout_validate_id(zone)` -- zone ID validation
- `shop.shipping_listing_number(value, fallback, maximum)` -- pagination parameter parsing
- `shop.api_layoutconfig_configurations(t, who, rid, sub_id, third_id, body)` -- GET /admin/layouts/configurations
- `shop.api_layoutconfig_id_configuration(t, who, rid, sub_id, third_id, body)` -- GET /admin/layouts/{id}/configuration
- `shop.api_layoutconfig_id_configuration_set(t, who, rid, sub_id, third_id, body)` -- POST /admin/layouts/{id}/configuration
- `shop.api_layoutconfig_id_configuration_clear(t, who, rid, sub_id, third_id, body)` -- DELETE /admin/layouts/{id}/configuration

### Feature info (native/admin/ops/20_features.sql)
- `shop.features_present(wanted)` -- check required relations exist
- `shop.features_file_present()` -- check file upload function exists
- `shop.api_featureinfo_modules(t, who, rid, sub_id, third_id, body)` -- GET /admin/modules
- `shop.api_featureinfo_plugins(t, who, rid, sub_id, third_id, body)` -- GET /admin/plugins
- `shop.api_featureinfo_flags(t, who, rid, sub_id, third_id, body)` -- GET /admin/feature-flags

## Per-capability audit

### 1. Column discovery (GET /admin/views/{entity}/columns)

**Native**: `shop.api_viewconfig_columns` at native/admin/shipping/12_views.sql:276
delegates to `shop.native_view_columns` at 12_views.sql:31.

**Response fields**: id, field, name, data_type, semantic_type, context, render_mode,
category, default_visible, hideable, sortable, filter (with operators), computed (with
type, required_fields, optional_fields), default_order, source (module, entity),
custom_label, label_id, description.

**What it rejects**: Unknown entity returns 400 with "Unsupported entity: ..." message
listing available entities (12_views.sql:286). Entity name validation at
`shop.native_view_entity` (12_views.sql:21).

**Tested by**: `shipping_view_discovery()` in native/admin/shipping/views.blood:19.
Checks product columns (title, shipping_profile.name, product_display) and stock-level
columns (available, location.name). Verifies display, relationship and stock column types.
Rejects unknown entity and non-entity paths with 400.

**Gaps vs Medusa**:
- Medusa columns.spec.ts checks specific order column shapes: display_id with
  semantic_type "identifier", category "identifier", default_order 100; total with
  category "metric", default_order 700; created_at with category "timestamp",
  default_order 200. Native produces these via the typed CTE (12_views.sql:112-128)
  and defaults (12_views.sql:101-111). The semantic mapping and default positions match.
- Medusa checks `sales_channel.name` has `default_visible: true` and `sales_channel.id`
  has `default_visible: false`. Native uses the defaults table to control visibility.
- Medusa checks filtering removes `_link` suffix fields. Native excludes `_link$` at
  12_views.sql:73.
- Medusa promotions status_display includes `campaign.budget.type` in required_fields.
  Native includes this at 12_views.sql:100.

**Verdict**: COVERED for column discovery shape and content.

### 2. Column RBAC filtering (columns-rbac.spec.ts)

**Medusa**: When RBAC module is enabled, columns for related entities are dropped if
the user lacks read permission on that entity. A product-reader role can see product
columns but not sales_channel, collection, or tag relationship columns. An orders
columns request returns 403 for a user without order read permission.

**Native**: No RBAC-based column filtering. All authenticated admin users see the same
column set for a given entity. The native authorization model uses a binary admin flag
(admin vs non-admin), not fine-grained resource policies.

**Verdict**: MISSING. Native has no RBAC module and no per-entity read policy that
could filter columns.

### 3. View configuration CRUD

**Native**: Full CRUD at native/admin/shipping/12_views.sql:294-455.

**Routes**:
- GET /admin/views/entities -- `shop.api_viewconfig_entities` (12_views.sql:262)
- GET /admin/views/{id}/columns -- `shop.api_viewconfig_columns` (12_views.sql:276)
- GET /admin/views/{id}/configurations -- `shop.api_viewconfig_list` (12_views.sql:294)
- POST /admin/views/{id}/configurations -- `shop.api_viewconfig_create` (12_views.sql:416)
- GET /admin/views/{id}/configurations/{child} -- `shop.api_viewconfig_get` (12_views.sql:325)
- POST /admin/views/{id}/configurations/{child} -- `shop.api_viewconfig_update` (12_views.sql:421)
- DELETE /admin/views/{id}/configurations/{child} -- `shop.api_viewconfig_delete` (12_views.sql:426)
- GET /admin/views/{id}/configurations/active -- `shop.api_viewconfig_active_get` (12_views.sql:337)
- POST /admin/views/{id}/configurations/active -- `shop.api_viewconfig_active_set` (12_views.sql:443)

**Response fields**: view_configuration with id, entity, name, user_id, is_system_default,
configuration (visible_columns, column_order, column_widths, filters, sorting, search),
created_at, updated_at. Active endpoint adds is_default_active and default_type
("system" or "code").

**What it rejects**:
- Non-admin (alice/colleague) gets 403 on create/update/delete/active-set
- Cross-tenant (second-admin) gets 404 on get/update/delete/active-set
- Invalid entity name gets 400
- Configuration shape violations get 400 (unknown keys, invalid column refs, etc.)
- Tenant injection in configuration gets 400
- Duplicate view name for same user/entity gets 409
- Pagination limits (limit > 100, offset > 10000) get 400

**Tested by**: `shipping_views()` in native/admin/shipping/views.blood:51.
Covers create, rename, system default creation, listing with count, cross-tenant
isolation, colleague denial, active view set/get, deletion, fallback to code defaults.

**Gaps vs Medusa**:
- Medusa view-configurations.spec.ts tests `set_active` flag on create and update.
  Native supports `set_active` on both create and update (12_views.sql:412).
- Medusa tests creating system default without name. Native allows this when
  `is_system_default` is true (12_views.sql:392 -- label is only required for personal).
- Medusa tests that deleting a system default causes active to return null or fall back.
  Native handles this via `native_view_unpick` (12_views.sql:246).
- Medusa tests filter/sort/search persistence. Native stores these in the configuration
  JSONB column and returns them verbatim.

**Verdict**: COVERED for CRUD, active view management, system defaults, tenant isolation.

### 4. View configuration RBAC (view-configurations-rbac.spec.ts)

**Medusa**: When RBAC is enabled, view configuration routes check:
- Entity read permission gates all configuration routes (403 for unreadable entity)
- view_configuration:create required for system default creation
- view_configuration:update required for system default update and promotion
- view_configuration:delete required for system default deletion
- Personal views only need entity read permission

**Native**: Uses binary admin flag. Non-admin staff (colleague) gets 403 on all
write operations. No per-resource policy checks for view_configuration:create/update/delete.

**Verdict**: MISSING. No fine-grained RBAC policies for view_configuration resource.

### 5. Layout configuration

**Native**: Full CRUD at native/admin/shipping/11_layouts.sql:39-174.

**Routes**:
- GET /admin/layouts/configurations -- `shop.api_layoutconfig_configurations` (11_layouts.sql:39)
- GET /admin/layouts/{id}/configuration -- `shop.api_layoutconfig_id_configuration` (11_layouts.sql:84)
- POST /admin/layouts/{id}/configuration -- `shop.api_layoutconfig_id_configuration_set` (11_layouts.sql:109)
- DELETE /admin/layouts/{id}/configuration -- `shop.api_layoutconfig_id_configuration_clear` (11_layouts.sql:164)

**Response fields**: personal_configuration, default_configuration, active_scope
("personal" or "default"). Each configuration has id, zone, user_id, is_system_default,
configuration (widgets with hidden, section, order), created_at, updated_at.

**What it rejects**:
- Non-admin (alice) gets 403 on all layout operations
- Invalid zone ID gets 400
- Widget validation (key format, value types) gets 400
- Body size > 16384 gets 400
- Pagination limits get 400
- Cross-tenant isolation via zone prefix

**Tested by**: `shipping_layout_preferences()` in native/admin/shipping/layouts.blood:8.
Covers personal create, default create, listing with filters, cross-tenant isolation,
validation errors, personal delete, fallback to default.

**Gaps vs Medusa**:
- Medusa layout-configuration-rbac.spec.ts: any user can write their own layout (not
  just admin). Native restricts all layout operations to admin users.
- Medusa requires layout_configuration:update policy for writing the default layout.
  Native uses admin flag only.

**Verdict**: PARTIAL. CRUD works but authorization model differs -- native requires
admin flag where Medusa allows any authenticated user for personal layouts.

### 6. Feature flags (GET /admin/feature-flags)

**Native**: `shop.api_featureinfo_flags` at native/admin/ops/20_features.sql:60.

**Response fields**: feature_flags object with:
- 21 schema-based boolean flags (order_draft_registry, order_edit_preview, etc.)
- view_configurations: false (always)
- tax_zones_configured: tenant-dependent boolean
- region_registry_active: tenant-dependent boolean

**What it rejects**: Non-empty body returns 404. Anonymous access returns 200 (matches
Medusa).

**Tested by**: `ops_features()` in native/admin/ops/features.blood:28.
Checks anonymous access returns 200 with view_configurations: false.
Checks admin and second-admin see all 21 schema flags as true plus the 3 dynamic flags.

**Gaps vs Medusa**:
- Medusa feature-flags.spec.ts: only checks view_configurations: false. Native matches.
- Medusa resources-with-flags.spec.ts / resources-without-flags.spec.ts: tests that
  feature flags control migration execution, workflow loading, scheduled job loading,
  and endpoint availability. Native flags are a static read-only registry reflecting
  schema presence -- there is no dynamic resource loading/unloading. This is an
  architectural difference: Medusa's flag system gates module initialization at boot;
  Bloodline's flags report what storage is already deployed.

**Verdict**: COVERED for the HTTP API. The dynamic resource gating tested by
resources-with-flags/without-flags specs is architecturally inapplicable.

### 7. Modules (GET /admin/modules)

**Native**: `shop.api_featureinfo_modules` at native/admin/ops/20_features.sql:16.

**Response fields**: modules array with key field. Returns 20 modules:
audit, cart, customer, event-bus, file, fulfillment, inventory, link, notification,
order, payment, pricing, product, promotion, region, sales-channel, store, tax,
translation, user.

**What it rejects**: Non-empty body returns 404. Anonymous returns 401.

**Tested by**: `ops_feature_modules()` in native/admin/ops/features.blood:13.
Checks exact module list for admin and second-admin.

**Gaps vs Medusa**:
- Medusa modules.spec.ts: does not list link modules. Native includes "link" in the
  module list. This is a difference -- Medusa excludes link modules from the listing.
- Medusa modules-rbac.spec.ts: lists RBAC module when installed. Native does not
  include "rbac" in the module list since Bloodline has no RBAC module.

**Verdict**: PARTIAL. Module listing works but includes "link" which Medusa excludes,
and lacks "rbac" which Medusa includes when the module is installed.

### 8. Plugins (GET /admin/plugins)

**Native**: `shop.api_featureinfo_plugins` at native/admin/ops/20_features.sql:50.

**Response**: Empty plugins array. Matches Medusa (no plugins installed).

**Verdict**: COVERED.

## Summary

| Capability | Spec file | Verdict |
|---|---|---|
| Column discovery | columns.spec.ts | COVERED |
| Column RBAC filtering | columns-rbac.spec.ts | MISSING |
| View configuration CRUD | view-configurations.spec.ts | COVERED |
| View configuration RBAC | view-configurations-rbac.spec.ts | MISSING |
| Layout configuration | layout-configuration-rbac.spec.ts | PARTIAL |
| Feature flags API | feature-flags.spec.ts | COVERED |
| Feature flag resource gating | resources-with-flags.spec.ts | MISSING (architectural) |
| Feature flag resource gating | resources-without-flags.spec.ts | MISSING (architectural) |
| Module listing | modules.spec.ts | PARTIAL |
| Module RBAC listing | modules-rbac.spec.ts | MISSING |
| Plugin listing | (covered by feature-flags tests) | COVERED |
