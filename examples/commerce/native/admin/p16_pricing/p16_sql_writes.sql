-- P16 Pricing: SQL Write Operations Audit
-- Lane scope: price lists, price preferences, currencies, tax regions, sales channels
-- Role: IMPLEMENTER - sql_writes
--
-- This file documents the existing write operations that serve the p16 lane.
-- All write functions live in their respective domain SQL files outside this lane.
-- No new shop.p16_* functions are required because the write paths already exist.

-- ============================================================================
-- PRICE LIST WRITES (native/admin/pricing/lists.sql)
-- ============================================================================

-- POST /admin/price-lists (create)
-- Function: shop.api_pricelists_create (line 430)
-- Supports both catalog-style and Medusa-style creation
-- Validates: title/description length, status/type enums, date ranges, audience rules, price limits (64 max)
-- Returns: {price_list: {...}} or {pricelist: {...}} for catalog style

-- POST /admin/price-lists/:id (update)
-- Function: shop.api_pricebatch_update (line 657)
-- Supports: title, description, status, type, starts_at, ends_at, rules, metadata
-- Metadata merge with empty-string removal
-- Tenant isolation enforced via shop.pricing_lists_row(t, rid, true) FOR UPDATE

-- DELETE /admin/price-lists/:id (delete)
-- Function: shop.api_pricebatch_delete (line 740)
-- Soft-deletes price list, prices, price rules
-- Returns: {id, object: "price_list", deleted: true}

-- POST /admin/price-lists/:id/prices/batch (batch price operations)
-- Function: shop.api_pricebatch_prices_batch (line 907) -> shop.pricing_lists_batch (line 762)
-- Supports create/update/delete in single request
-- Upsert behavior on create (overlapping tier replaces existing)
-- Returns: {created:[...], updated:[...], deleted:{ids, object:"price", deleted:true}}

-- POST /admin/price-lists/:id/products (remove products from list)
-- Function: shop.api_pricebatch_products (line 912)
-- Accepts {remove: [...]} array of product IDs
-- Retires prices for removed products via shop.pricing_lists_retire_prices

-- ============================================================================
-- PRICE PREFERENCE WRITES (native/admin/pricing/rates.sql)
-- ============================================================================

-- POST /admin/price-preferences (create)
-- Function: shop.api_post_price_preferences (line 298)
-- Supports both standard (attribute/value/is_tax_inclusive) and legacy formats
-- Default is_tax_inclusive: false when omitted

-- POST /admin/price-preferences/:id (update)
-- Function: shop.api_post_price_preferences_one (line 303)
-- Partial update: can change just is_tax_inclusive without touching attribute/value

-- DELETE /admin/price-preferences/:id (delete)
-- Function: shop.api_delete_price_preferences_one (line 308)
-- Returns: {id, object: "price_preference", deleted: true}

-- ============================================================================
-- TAX REGION WRITES (native/admin/pricing/zones.sql)
-- ============================================================================

-- POST /admin/tax-regions (create)
-- Function: shop.api_zones_create (line 116)
-- Supports country-level (requires provider_id) and province-level (requires parent_id)
-- Also supports legacy "priced" zone format via shop.pricing_zones_priced (line 68)
-- Country-level without provider returns 400 (no explicit Medusa-style message string)

-- POST /admin/tax-regions/:id (update)
-- Function: shop.api_post_tax_regions_id (line 172)
-- Supports: province_code, provider_id, metadata updates
-- Partial updates preserve other fields

-- DELETE /admin/tax-regions/:id (delete)
-- Function: shop.api_taxrules_delete_tax_regions_id (line 221)
-- Cascades to children via soft-delete

-- ============================================================================
-- SALES CHANNEL WRITES (native/admin/catalog/channels.sql)
-- ============================================================================

-- POST /admin/sales-channels (create)
-- Function: shop.api_channels_create (line 155)
-- Supports: id, name, description, kind, currency, is_disabled
-- Revived channels clear former links (deleted_at IS NOT NULL ON CONFLICT DO UPDATE)

-- POST /admin/sales-channels/:id (update)
-- Function: shop.api_post_sales_channels_one (line 181)
-- Supports: name, description, is_disabled, kind, currency, metadata
-- Metadata merge with body - ARRAY['name', 'description', 'is_disabled']

-- DELETE /admin/sales-channels/:id (delete)
-- Function: shop.api_delete_sales_channels_one (line 200)
-- Cascades: product links, stock location links, default channel reference, publishable key links
-- NOTE: Silently clears default_sales_channel_id on store instead of refusing (differs from Medusa)

-- POST /admin/sales-channels/:id/products (manage product membership)
-- Function: shop.api_post_sales_channels_one_products (line 258)
-- Supports: products (replacement), add/remove arrays
-- Validates up to 256 unique product IDs

-- ============================================================================
-- CURRENCY WRITES
-- ============================================================================

-- Currencies are read-only catalog (128 entries seeded in migration).
-- No write operations exist for currencies in Medusa or native implementation.
-- GET /admin/currencies and GET /admin/currencies/:id are served by:
--   shop.api_get_currencies (native/admin/pricing/locales.sql line 422)
--   shop.api_get_currencies_id (native/admin/pricing/locales.sql line 427)

-- ============================================================================
-- TENANT ISOLATION AND AUTH
-- ============================================================================

-- All write functions enforce tenant isolation through:
-- 1. shop.pid(t, external_id) prefixing for physical IDs
-- 2. metadata->>'tenant' = t checks in WHERE clauses
-- 3. FOR UPDATE locks scoped to tenant
-- 4. pg_advisory_xact_lock for serializable mutations

-- Auth denial is handled at the HTTP layer via route policies in admin/routes.blood
-- Shopper identities receive 403 before reaching SQL functions
-- Cross-tenant access receives 404 from shop.reject(404) in row lookups

-- ============================================================================
-- KNOWN GAPS (documented in guides/parity/p16_pricing/02-native-audit.md)
-- ============================================================================

-- 1. Fine-grained RBAC on price list operations (architectural choice: single admin flag)
-- 2. Default sales channel delete protection (silently clears vs refuses)
-- 3. Medusa-style error message strings (returns status codes without message text)
-- 4. includes_tax field on price lists (commented out in Medusa spec as TODO)
-- 5. Variant delete cascade on price list prices (hides orphans via JOIN filter)

-- No new SQL write functions are required for this lane.
-- All 53 upstream declarations have existing implementations.
