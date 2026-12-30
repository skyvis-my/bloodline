# P16 Pricing -- Checks Index

## Write Checks

**File:** `native/admin/p16_pricing/p16_write_checks.blood`
**Entry function:** `p16_write_checks()`
**Namespace:** `storefront.verify`

This file exercises write paths, lifecycle transitions, batch operations, replay and rollback cases, and denial scenarios (anonymous, cross-tenant) for:

- **Price Lists** (18 upstream declarations from price-list/admin/price-list.spec.ts + 4 RBAC from rbac.spec.ts)
  - Create with prices, get by id (no prices), list/search/filter, update (clear config, full), batch update price, batch create (no override, upsert, region rule), delete, remove products, batch delete prices
  - Denials: anonymous (403), cross-tenant (404)

- **Price Preferences** (8 upstream declarations from price-preference/admin/price-preference.spec.ts)
  - Create (with is_tax_inclusive, default false), list/filter, get by id, update (full, partial), delete
  - Denials: anonymous (403), cross-tenant (404)

- **Currencies** (3 upstream declarations from currency/admin/currency.spec.ts -- read-only)
  - List (128 entries), search by name (Haitian Gourde), search by substring (us)

- **Tax Regions** (5 upstream declarations from tax-region/admin/tax-region.spec.ts)
  - Update fields (partial updates preserve other fields), create province without provider, create country without provider fails (400), not found (404)
  - Denials: anonymous (403), cross-tenant (404)

- **Sales Channels** (15 upstream declarations from sales-channel/admin/sales-channel.spec.ts)
  - Get by id, list, list with q filter, list with name filter, search, update, create disabled, create enabled (default), delete, add products, remove products
  - Denials: anonymous (403), cross-tenant (404)

**Total upstream declarations exercised:** 53 (all p16 lane specs)

## SQL Policy Helpers

**File:** `native/admin/p16_pricing/p16_sql_policy.sql`
Provides shop.p16_* helper functions for RBAC enforcement at the Blood layer:
- `shop.p16_price_list_has_prices(body jsonb)` -- checks if price list creation includes prices
- `shop.p16_price_batch_nonempty(body jsonb)` -- validates batch has at least one action
- `shop.p16_product_removal_affects_prices(t, list_id, product_ids)` -- counts affected prices
- `shop.p16_batch_create_variant_ids(prices jsonb)` -- extracts variant IDs from batch create
- `shop.p16_batch_update_price_ids(prices jsonb)` -- extracts price IDs from batch update
- `shop.p16_batch_delete_price_ids(price_ids jsonb)` -- extracts price IDs from batch delete

## Request Validation Helpers

**File:** `native/admin/p16_pricing/p16_sql_validate.sql`
Provides shop.p16_* validation functions for request bodies and query parameters:
- Body validators: pricelist, price_entry, price_preference, tax_region, sales_channel, price_batch, product_removal, channel_products
- Query validator: list_params (limit, offset, q, order, custom filters)
- Existence checks: customer_groups, region, tax_region, variant, product, sales_channel, stock_location, publishable_key
- Utility: idempotency_key format, is_default_sales_channel check

## Patch Proposals

See [PATCHES.md](PATCHES.md) for proposed changes to files outside this lane's ownership.
