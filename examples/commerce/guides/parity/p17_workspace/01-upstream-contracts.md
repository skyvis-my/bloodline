# p17 Upstream Contracts -- Saved Views, Columns, Layouts, Feature Flags, Module Registry

Pinned Medusa 2.25.6. Source: `/tmp/medusa-ref/integration-tests/http/__tests__` (specs) and `/tmp/medusa-ref/packages/medusa/src/api` (route handlers).

---

## Cluster 1: View Column Discovery

Route: `GET /admin/views/:entity/columns`
Handler: `packages/medusa/src/api/admin/views/[entity]/columns/route.ts`
Feature flag: `view_configurations` (must be enabled)
Auth: required; RBAC filters columns by entity read permission when RBAC module is installed.

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status | DB/workflow invariant |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|----------------------|
| 1 | views/admin/columns.spec.ts | 39 | should return all order columns including relationships | GET /admin/views/orders/columns | -- | `{ columns: Column[] }` where each Column has `{ id, name, field, data_type, semantic_type, context, default_visible, sortable, computed?, default_order, category }`. Direct fields (display_id order=100 cat=identifier, total order=700 cat=metric, created_at order=200 cat=timestamp). Relationship fields flattened (sales_channel.name default_visible=true, sales_channel.id default_visible=false). Computed columns: customer_display (type=name, required_fields=[customer.first_name, customer.last_name, customer.email], optional=[customer.phone], default_order=300, cat=relationship, default_visible=true), order_shipping_country_display (type=country_code, required=[shipping_address.country_code], default_order=800, cat=metadata, default_visible=true). No raw relationship objects (sales_channel, customer, shipping_address all undefined). | 200 | Requires seeded order with relationships |
| 2 | views/admin/columns.spec.ts | 195 | should check filtering behavior | GET /admin/views/orders/columns | -- | `{ columns: Column[] }` -- no column id contains `_link` suffix | 200 | -- |
| 3 | views/admin/columns.spec.ts | 211 | should return product columns | GET /admin/views/products/columns | -- | `{ columns: Column[] }` with title (default_visible=false) and handle (default_visible=false) | 200 | -- |
| 4 | views/admin/columns.spec.ts | 247 | should include the campaign budget type in the status column | GET /admin/views/promotions/columns | -- | `{ columns }` where status_display.computed.required_fields includes campaign.budget.type and campaign.budget.limit and campaign.budget.used | 200 | -- |
| 5 | views/admin/columns.spec.ts | 273 | should return 400 for unsupported entity | GET /admin/views/unsupported-entity/columns | -- | `{ message: string }` containing "Unsupported entity" | 400 | -- |
| 6 | views/admin/columns-rbac.spec.ts | 57 | returns related columns and filters to a super admin | GET /admin/views/products/columns | -- | columns include filter.relationship.entity in [SalesChannel, ProductCollection, ProductTag] and fields matching /^(sales_channels\|collection\|tags)\./ | 200 | RBAC: super admin sees all |
| 7 | views/admin/columns-rbac.spec.ts | 67 | drops columns and filters for entities the user can't read | GET /admin/views/products/columns (productReaderHeaders) | -- | columns non-empty but no filter.relationship.entity in RELATED_ENTITIES and no fields matching the relationship regex | 200 | RBAC: product-reader role has product:read only; SalesChannel/ProductCollection/ProductTag columns dropped |
| 8 | views/admin/columns-rbac.spec.ts | 80 | forbids an entity the user can't read | GET /admin/views/orders/columns (productReaderHeaders) | -- | -- | 403 | product-reader lacks order:read |

---

## Cluster 2: View Configuration CRUD

Routes:
- `POST /admin/views/:entity/configurations` (create)
- `GET /admin/views/:entity/configurations` (list)
- `GET /admin/views/:entity/configurations/:id` (get)
- `POST /admin/views/:entity/configurations/:id` (update)
- `DELETE /admin/views/:entity/configurations/:id` (delete)
- `GET /admin/views/:entity/configurations/active` (get active)
- `POST /admin/views/:entity/configurations/active` (set active)

Handler: `packages/medusa/src/api/admin/views/[entity]/configurations/route.ts`, `[id]/route.ts`, `active/route.ts`
Feature flag: `view_configurations`
Auth: required; entity read permission checked via middleware; system default operations require `view_configuration:create/update/delete` RBAC policies.

### Create

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 9 | view-configurations.spec.ts | 42 | should create a personal view configuration | POST /admin/views/orders/configurations | `{ name: "My Order View", configuration: { visible_columns: string[], column_order: string[] } }` | `{ view_configuration: { entity: "orders", name, user_id: <actor>, configuration, is_system_default: falsy } }` | 200 |
| 10 | view-configurations.spec.ts | 69 | should create a system default view as admin | POST /admin/views/orders/configurations | `{ name, is_system_default: true, configuration: { visible_columns, column_order } }` | `{ view_configuration: { entity, name, user_id: null, is_system_default: true, configuration } }` | 200 |

### List

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 11 | view-configurations.spec.ts | 144 | should list system defaults and personal views | GET /admin/views/orders/configurations | -- | `{ view_configurations: ViewConfiguration[] }` -- includes system defaults and own views, excludes other users' views | 200 |
| 12 | view-configurations.spec.ts | 165 | should filter by entity | GET /admin/views/products/configurations | -- | `{ view_configurations: [] }` (empty when no views for that entity) | 200 |

### Get

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 13 | view-configurations.spec.ts | 197 | should retrieve own view configuration | GET /admin/views/orders/configurations/:id | -- | `{ view_configuration: { id, entity: "orders", name } }` | 200 |
| 14 | view-configurations.spec.ts | 213 | should prevent access to other user's view | GET /admin/views/orders/configurations/:id (other user's view) | -- | error | 400 |

### Update

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 15 | view-configurations.spec.ts | 257 | should update own view configuration | POST /admin/views/orders/configurations/:id | `{ name: "Updated View", configuration: { visible_columns, column_order } }` | `{ view_configuration: { id, name: "Updated View", configuration } }` | 200 |

### Delete

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 16 | view-configurations.spec.ts | 302 | should delete own view configuration | DELETE /admin/views/orders/configurations/:id | -- | `{ id, object: "view_configuration", deleted: true }`; subsequent GET returns 404 | 200 |

### Active view

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 17 | view-configurations.spec.ts | 352 | should retrieve active view configuration | GET /admin/views/orders/configurations/active | -- | `{ view_configuration: { entity, name, user_id } }` | 200 |
| 18 | view-configurations.spec.ts | 368 | should return null when no active view | GET /admin/views/products/configurations/active | -- | `{ view_configuration: null }` | 200 |
| 19 | view-configurations.spec.ts | 400 | should set active view configuration | POST /admin/views/orders/configurations/active | `{ view_configuration_id: string }` | `{ success: true }`; subsequent GET returns that view | 200 |
| 20 | view-configurations.spec.ts | 425 | should clear active view and return to default | POST /admin/views/orders/configurations/active | `{ view_configuration_id: null }` | `{ success: true }`; subsequent GET returns null or system default with is_default_active=true | 200 |

### System defaults and advanced behaviors

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 21 | view-configurations.spec.ts | 491 | should make system default views available to all users | POST + GET /admin/views/orders/configurations | create with is_system_default=true; third user lists and retrieves | system default visible to all users | 200 |
| 22 | view-configurations.spec.ts | 545 | should allow creating system default without name | POST /admin/views/customers/configurations | `{ is_system_default: true, configuration }` (no name) | `{ view_configuration: { user_id: null, is_system_default: true, name: falsy } }` | 200 |
| 23 | view-configurations.spec.ts | 569 | should set view as active when created with set_active flag | POST /admin/views/orders/configurations | `{ name, configuration, set_active: true }` | view created; GET active returns that view | 200 |
| 24 | view-configurations.spec.ts | 602 | should set view as active when updated with set_active flag | POST /admin/views/orders/configurations/:id | `{ name, set_active: true }` | active view switches to updated view | 200 |
| 25 | view-configurations.spec.ts | 661 | should allow resetting system default to code-level defaults | POST + DELETE /admin/views/orders/configurations | create system default, delete it; GET active returns null | `{ deleted: true }`; active returns null | 200 |
| 26 | view-configurations.spec.ts | 714 | should return system default view when created and no user view is active | POST + GET active | create system default; GET active | `{ view_configuration: { id, name, is_system_default: true }, is_default_active: true, default_type: "system" }` | 200 |

### Filter/sort/search persistence

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 27 | view-configurations.spec.ts | 772 | should save and restore filters, sorting, and search | POST + GET | configuration includes filters (object), sorting ({id, desc}), search (string) | round-trips filters, sorting, search exactly | 200 |
| 28 | view-configurations.spec.ts | 824 | should remove filters when updating a view without filters | POST update | configuration with filters={}, sorting=null, search="" | filters={}, sorting=null, search="" persisted | 200 |
| 29 | view-configurations.spec.ts | 893 | should update only specific filters while keeping others | POST update | configuration with partial filters (removed 'total') | only specified filters present; total undefined | 200 |

---

## Cluster 3: View Configuration RBAC

Same routes as Cluster 2, tested under RBAC module with fine-grained policies.

| # | Spec file | Line | Declaration | Routes tested | Expected statuses | Invariant |
|---|-----------|------|-------------|---------------|-------------------|-----------|
| 30 | views/admin/view-configurations-rbac.spec.ts | 97 | forbids every configuration route | GET list, POST create, GET :id, POST :id, GET active, POST active, DELETE :id (all on orders, productReaderHeaders) | all 403 | productReader lacks order:read; all 7 routes forbidden |
| 31 | views/admin/view-configurations-rbac.spec.ts | 134 | allows every configuration route on the actor's own view | GET list, GET :id, POST :id (rename), POST active (set), GET active, DELETE :id (all on products, productReaderHeaders) | all 200 | productReader has product:read; own views accessible |
| 32 | views/admin/view-configurations-rbac.spec.ts | 170 | does not expose another entity's view through the readable entity's path | GET /admin/views/products/configurations/:ordersViewId, POST same, DELETE same | all 404 | orders view not accessible via products path |
| 33 | views/admin/view-configurations-rbac.spec.ts | 191 | needs view_configuration:create to create one | POST with is_system_default=true (productReader -> 403; viewManager -> 200) | 403 / 200 | system default creation requires view_configuration:create |
| 34 | views/admin/view-configurations-rbac.spec.ts | 208 | needs view_configuration:update to update one | POST :id on system default (productReader -> 403; viewManager -> 200) | 403 / 200 | updating system default requires view_configuration:update |
| 35 | views/admin/view-configurations-rbac.spec.ts | 233 | needs view_configuration:update to promote a view to one | POST :id with is_system_default=true (productReader own view -> 403; viewManager own view -> 200) | 403 / 200 | promoting to system default requires view_configuration:update |
| 36 | views/admin/view-configurations-rbac.spec.ts | 257 | needs view_configuration:delete to delete one | DELETE system default (productReader -> 403; viewManager -> 200) | 403 / 200 | deleting system default requires view_configuration:delete |

---

## Cluster 4: Layout Configuration

Routes:
- `GET /admin/layouts/:zone/configuration` (get personal + default + active scope)
- `POST /admin/layouts/:zone/configuration` (set personal or default layout)
- `DELETE /admin/layouts/:zone/configuration` (clear personal layout)
- `GET /admin/layouts/configurations` (list with pagination/filtering)

Handler: `packages/medusa/src/api/admin/layouts/[zone]/configuration/route.ts`, `packages/medusa/src/api/admin/layouts/configurations/route.ts`
Auth: required; writing default layout requires `layout_configuration:update` RBAC policy.

### Request body (POST)

```
{
  is_default?: boolean (default false),
  configuration: {
    widgets: Record<string, { hidden?: boolean, section?: string, order?: number }>
  }
}
```

### Response shape (GET/POST)

```
{
  personal_configuration: LayoutConfig | null,
  default_configuration: LayoutConfig | null,
  active_scope: "personal" | "default"
}
```

### Response shape (DELETE)

```
{ success: true }
```

### Response shape (GET list)

```
{
  layout_configurations: LayoutConfig[],
  count: number,
  offset: number,
  limit: number
}
```

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 37 | layouts/admin/layout-configuration-rbac.spec.ts | 58 | lets any user write their own layout | POST /admin/layouts/products/configuration | `{ configuration: { widgets: { "product.details": { hidden: true } } } }` | `{ personal_configuration: truthy }` | 200 |
| 38 | layouts/admin/layout-configuration-rbac.spec.ts | 69 | forbids a user without layout_configuration:update from writing the default layout | POST /admin/layouts/products/configuration | `{ is_default: true, configuration }` | -- | 403 |
| 39 | layouts/admin/layout-configuration-rbac.spec.ts | 81 | lets a role holding layout_configuration:update write the default layout (it.each: role holder, super admin) | POST /admin/layouts/products/configuration | `{ is_default: true, configuration }` | `{ default_configuration: truthy }` | 200 |

---

## Cluster 5: Feature Flags

Route: `GET /admin/feature-flags`
Handler: `packages/medusa/src/api/admin/feature-flags/route.ts`
Auth: NOT required (`AUTHENTICATE = false`).

### Response shape

```
{ feature_flags: Record<string, boolean> }
```

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 40 | feature-flag/admin/feature-flags.spec.ts | 12 | should return feature flags when unauthenticated | GET /admin/feature-flags (no auth) | -- | `{ feature_flags: { view_configurations: false, ... } }` | 200 |
| 41 | feature-flag/admin/feature-flags.spec.ts | 24 | should return feature flags when authenticated as admin | GET /admin/feature-flags (adminHeaders) | -- | `{ feature_flags: { view_configurations: false, ... } }` | 200 |

---

## Cluster 6: Feature Flag Resource Loading (internal framework tests)

These specs test Medusa's internal feature flag mechanism for loading migrations, workflows, scheduled jobs and endpoints. They use a custom test fixture (`__fixtures__/feature-flag`) with a `CUSTOM_FF` flag. They do NOT test Medusa HTTP API contracts -- they verify framework internals.

| # | Spec file | Line | Declaration | What it checks |
|---|-----------|------|-------------|----------------|
| 42 | feature-flag/resources-with-flags.spec.ts | 32 | should load migration when feature flag is enabled and run job | MigrationTest migration ran; Noop did not; test job handler called once |
| 43 | feature-flag/resources-with-flags.spec.ts | 55 | should load workflow when feature flag is enabled | registeredWorkflow("test-workflow") defined |
| 44 | feature-flag/resources-with-flags.spec.ts | 59 | should load scheduled job when feature flag is enabled | registeredWorkflow("job-greeting-every-second") defined |
| 45 | feature-flag/resources-with-flags.spec.ts | 65 | should load endpoint when feature flag is enabled | GET /custom -> 200; POST /custom {foo:"test"} -> 200 |
| 46 | feature-flag/resources-with-flags.spec.ts | 76 | should return 400 for POST route with invalid body when feature flag is enabled | POST /custom {invalid:1} -> 400 |
| 47 | feature-flag/resources-without-flags.spec.ts | 29 | should not load migration when feature flag is disabled and not run job | MigrationTest did NOT run; Noop ran; test job handler NOT called |
| 48 | feature-flag/resources-without-flags.spec.ts | 47 | should not load workflow when feature flag is disabled | registeredWorkflow("test-workflow") undefined |
| 49 | feature-flag/resources-without-flags.spec.ts | 51 | should not load scheduled job when feature flag is disabled | registeredWorkflow("job-greeting-every-second") undefined |
| 50 | feature-flag/resources-without-flags.spec.ts | 57 | should not load endpoint when feature flag is disabled | GET /custom rejects |
| 51 | feature-flag/resources-without-flags.spec.ts | 61 | should return 404 (not 400) for POST route with middleware when feature flag is disabled | POST /custom {invalid:"test"} -> 404 |

---

## Cluster 7: Module Registry

Route: `GET /admin/modules`
Handler: `packages/medusa/src/api/admin/modules/route.ts`
Auth: required.

### Response shape

```
{ modules: { key: string }[] }
```

| # | Spec file | Line | Declaration | Method & Path | Request body | Response shape | Status |
|---|-----------|------|-------------|---------------|-------------|----------------|--------|
| 52 | modules/admin/modules.spec.ts | 16 | lists the installed modules without the disabled RBAC module | GET /admin/modules | -- | `{ modules: [{key:"product"},{key:"user"},...] }`; does NOT contain {key:"rbac"} | 200 |
| 53 | modules/admin/modules.spec.ts | 26 | does not list link modules | GET /admin/modules | -- | no module key ends with "Link" | 200 |
| 54 | modules/admin/modules.spec.ts | 34 | requires authentication | GET /admin/modules (no auth) | -- | -- | 401 |
| 55 | modules/admin/modules-rbac.spec.ts | 18 | lists the RBAC module to a user without roles | GET /admin/modules (no-roles user) | -- | modules contains {key:"rbac"} | 200 |

---

## Response Shape Notes

### Column object shape (Cluster 1)

```typescript
{
  id: string,               // e.g. "display_id", "sales_channel.name", "customer_display"
  name: string,             // human-readable, e.g. "Display Id"
  field: string,            // data path, e.g. "display_id", "sales_channel.name"
  data_type: "string" | "number" | "boolean" | "date",
  semantic_type: "identifier" | "computed" | ...,
  context: "both" | "display" | "filter",
  default_visible: boolean,
  sortable: boolean,
  default_order: number,    // sort position
  category: "identifier" | "metric" | "timestamp" | "relationship" | "metadata",
  computed?: {              // present for semantic_type="computed"
    type: string,           // "name", "country_code", etc.
    required_fields: string[],
    optional_fields: string[],
  },
  filter?: {                // present in RBAC context
    relationship?: { entity: string }
  }
}
```

### View configuration object shape (Clusters 2-3)

```typescript
{
  id: string,
  entity: string,
  name: string | null,
  user_id: string | null,        // null for system defaults
  is_system_default: boolean,
  configuration: {
    visible_columns: string[],
    column_order: string[],
    column_widths?: Record<string, number>,
    filters?: Record<string, any>,
    sorting?: { id: string, desc: boolean } | null,
    search?: string,
  },
  created_at: string,
  updated_at: string,
}
```

### Active view response shape

```typescript
// When a view is active:
{
  view_configuration: ViewConfiguration,
  is_default_active: boolean,       // true if the active view is a system default
  default_type?: "system" | "code", // "system" if system default, "code" if code-level fallback
}

// When no view is active:
{
  view_configuration: null,
  is_default_active: true,
  default_type: "code",
}
```

### Layout configuration response shape (Cluster 4)

```typescript
// GET/POST /admin/layouts/:zone/configuration:
{
  personal_configuration: {
    id: string,
    zone: string,
    user_id: string,
    configuration: { widgets: Record<string, { hidden?: boolean, section?: string, order?: number }> },
    is_system_default: boolean,
  } | null,
  default_configuration: { ... } | null,
  active_scope: "personal" | "default",
}

// DELETE: { success: true }

// GET /admin/layouts/configurations:
{
  layout_configurations: LayoutConfig[],
  count: number,
  offset: number,
  limit: number,
}
```

### Feature flags response shape (Cluster 5)

```typescript
{
  feature_flags: Record<string, boolean>
  // Always includes at least { view_configurations: false }
}
```

### Module list response shape (Cluster 7)

```typescript
{
  modules: { key: string }[]
  // Lists registered MedusaModule keys; excludes link modules and conditionally includes rbac
}
```

---

## Applicability notes for the Bloodline native example

- **Clusters 1-4** (Views, View Configurations, Layouts) are directly relevant. The native example already covers view column discovery, view configuration CRUD, active views, system defaults, layout preferences and layout RBAC in `native/admin/shipping/views.blood` and `native/admin/shipping/layouts.blood`. The feature flag `view_configurations` gates these routes.
- **Cluster 5** (Feature Flags) is directly relevant. The native example already covers `GET /admin/feature-flags` in `native/admin/ops/features.blood`.
- **Cluster 7** (Module Registry) is directly relevant. The native example already covers `GET /admin/modules` in `native/admin/ops/features.blood`.
- **Cluster 6** (Feature Flag Resource Loading) tests Medusa's internal framework mechanism for conditionally loading migrations, workflows, jobs and endpoints. These are NOT HTTP API contracts -- they verify internal module loading behavior. The native example does not replicate Medusa's feature flag module loading system. These 10 declarations are framework-internal and not applicable to the HTTP API parity model.
