-- p17 SQL Writes Registry
-- Documents existing write operations for saved views, layouts, feature flags, and modules.
-- Most write operations are implemented in native/admin/shipping/12_views.sql and 11_layouts.sql.
-- This file provides reference documentation and any lane-specific enhancements.

-- ============================================================================
-- VIEW CONFIGURATION WRITES (implemented in 12_views.sql)
-- ============================================================================

-- shop.api_viewconfig_create(t, who, rid, sub_id, third_id, body)
-- Route: POST /admin/views/{entity}/configurations
-- Creates a personal or system default view configuration.
-- Request body: { name?, is_system_default?, configuration: { visible_columns, column_order, ... }, set_active? }
-- Response: { view_configuration: { id, entity, name, user_id, is_system_default, configuration, created_at, updated_at } }
-- Validation: Personal views require name; system defaults allow null name; configuration shape validated.
-- State transition: If set_active=true, calls shop.native_view_pick to set as active preference.
-- Location: native/admin/shipping/12_views.sql:416

-- shop.api_viewconfig_update(t, who, rid, sub_id, third_id, body)
-- Route: POST /admin/views/{entity}/configurations/{id}
-- Updates an existing view configuration.
-- Request body: { name?, configuration?, is_system_default?, set_active? }
-- Response: { view_configuration: { ... } }
-- Validation: Cannot change entity; cannot promote non-admin's view to system default without admin rights.
-- State transition: If set_active=true, calls shop.native_view_pick to set as active preference.
-- Location: native/admin/shipping/12_views.sql:421

-- shop.api_viewconfig_delete(t, who, rid, sub_id, third_id, body)
-- Route: DELETE /admin/views/{entity}/configurations/{id}
-- Deletes a view configuration.
-- Request body: {} (empty)
-- Response: { id, object: "view_configuration", deleted: true }
-- State transition: If deleted view was active, calls shop.native_view_unpick to clear preference.
-- Location: native/admin/shipping/12_views.sql:426

-- shop.api_viewconfig_active_set(t, who, rid, sub_id, third_id, body)
-- Route: POST /admin/views/{entity}/configurations/active
-- Sets the active view configuration for the current user.
-- Request body: { view_configuration_id: string | null }
-- Response: { success: true }
-- State transition: Calls shop.native_view_pick with provided ID, or shop.native_view_unpick if null.
-- Location: native/admin/shipping/12_views.sql:443

-- ============================================================================
-- LAYOUT CONFIGURATION WRITES (implemented in 11_layouts.sql)
-- ============================================================================

-- shop.api_layoutconfig_id_configuration_set(t, who, rid, sub_id, third_id, body)
-- Route: POST /admin/layouts/{zone}/configuration
-- Sets personal or default layout configuration for a zone.
-- Request body: { is_default?: boolean, configuration: { widgets: { [key]: { hidden?, section?, order? } } } }
-- Response: { personal_configuration: LayoutConfig | null, default_configuration: LayoutConfig | null, active_scope: "personal" | "default" }
-- Validation: Zone ID validated; widget keys match pattern; body size <= 16384 bytes.
-- Authorization: Currently requires admin flag for all operations (see PATCHES.md for proposed relaxation).
-- Location: native/admin/shipping/11_layouts.sql:109

-- shop.api_layoutconfig_id_configuration_clear(t, who, rid, sub_id, third_id, body)
-- Route: DELETE /admin/layouts/{zone}/configuration
-- Clears personal layout configuration, falling back to default.
-- Request body: {} (empty)
-- Response: { success: true }
-- Authorization: Currently requires admin flag (see PATCHES.md for proposed relaxation).
-- Location: native/admin/shipping/11_layouts.sql:164

-- ============================================================================
-- FEATURE FLAGS AND MODULES (read-only, no writes)
-- ============================================================================

-- shop.api_featureinfo_flags(t, who, rid, sub_id, third_id, body)
-- Route: GET /admin/feature-flags
-- Returns static feature flag registry reflecting schema presence.
-- No write operations - flags are determined by database schema inspection.
-- Location: native/admin/ops/20_features.sql:60

-- shop.api_featureinfo_modules(t, who, rid, sub_id, third_id, body)
-- Route: GET /admin/modules
-- Returns registered module list.
-- No write operations - modules are determined by application registration.
-- Location: native/admin/ops/20_features.sql:16

-- ============================================================================
-- MISSING RBAC-GATED WRITES
-- ============================================================================

-- The following write operations from Medusa specs require fine-grained RBAC policies
-- that Bloodline does not implement. They are documented here for completeness:

-- view_configuration:create policy gate for system default creation
-- view_configuration:update policy gate for system default modification
-- view_configuration:delete policy gate for system default deletion
-- layout_configuration:update policy gate for default layout modification

-- These require an RBAC module with per-resource policies, which is outside this lane's scope.
-- See PARITY_LEDGER.md for detailed analysis.

-- ============================================================================
-- P17-SPECIFIC ENHANCEMENTS (none added - core writes already implemented)
-- ============================================================================

-- No new p17_ SQL functions are added because the core write operations are already
-- fully implemented in the existing SQL files. The parity ledger documents what exists
-- and what cannot be implemented due to architectural constraints.
