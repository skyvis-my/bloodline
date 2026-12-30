# P14 Shipping Lane — Parity Position

**Lane**: Fulfillment sets, providers, stock locations, shipping options and profiles
**Upstream declarations**: 73 (11 Medusa 2.25.6 specs)
**Date**: 2026-12-30

## Current Position

| Status | Count | Percentage |
|--------|-------|------------|
| COVERED | 53 | 72.6% |
| PARTIAL | 18 | 24.7% |
| MISSING | 2 | 2.7% |
| **Total** | **73** | **100%** |

## What Is Genuinely Covered Now

1. **Fulfillment set CRUD and service zones** (A1-A5): Create, update, delete fulfillment sets with service zones and discriminated geo-zones (country/province/city/zip). Implemented in `native/admin/shipping/18_sets.sql` (`shop.api_delete_fulfillment_sets_one`, `shop.api_zone_add/edit/drop`, `shop.shipping_zone_write`). Tested in `sets.blood` and `p14_read_checks.blood`.

2. **Fulfillment providers and stock locations** (B1-B22, 22 declarations): Full CRUD for stock locations with address metadata, sales channel link/unlink, fulfillment set creation, provider attach/detach, and filtered listing. Implemented in `native/admin/catalog/locations.sql` and `native/admin/shipping/11_layouts.sql`. Tested in `locations.blood` and `layouts.blood`.

3. **Admin shipping options lifecycle** (C1-C19, C21, 20 declarations): Create/update/delete with inline or referenced type, region/currency prices, price rules, rule batch, soft-delete with_deleted, provider validation, type exclusivity. Implemented in `native/admin/shipping/19_options.sql`. Tested in `options.blood` and `p14_read_checks.blood`.

4. **Shipping option types** (G1-G4): List, q free-text filter, code filter, retrieve with sotype_ prefix IDs. Implemented in `native/admin/shipping/10_profiles.sql`. Tested in `profiles.blood`.

5. **Shipping profiles** (H1): Full CRUD lifecycle (create, list, retrieve, update with metadata, delete, 404 after delete). Implemented in `native/admin/shipping/10_profiles.sql`. Tested in `profiles.blood`.

6. **Store shipping option cart_id validation** (D3): GET /store/shipping-options requires cart_id. Implemented in `native/sql/67_delivery.sql` (`shop.options_list`). Tested in `p14_read_checks.blood` and `p14_sql_validate.sql`.

7. **SQL validation layer** (p14 added): 22 validator functions in `p14_sql_validate.sql` covering geo-zone discriminators, postal expressions, price rule operators, shipping option body validation, store query params, and cross-tenant isolation.

## What Is Partial

1. **Store shipping options with cart state** (D1, D2, D4): Region-resolved amounts, tax_inclusive flag, item_total rule-based free shipping, insufficient_inventory flag. The SQL functions exist (`shop.options_list`, `shop.delivery_options`) but end-to-end verification requires cart creation with line items, regions and stock levels.

2. **Calculated shipping options** (E1-E12, 12 declarations): Calculated vs flat listing, POST /calculate pricing, cart-currency pass-through, add-to-cart shipping methods. Native calculates from total cart items matching profile, not per-location. No provider hook forwarding mechanism exists. Promotion adjustment recomputation after shipping price changes is not implemented.

3. **Shipping option translations** (F1-F3): Locale-driven name translation via `shop.cart_translation` exists but end-to-end verification with locale seeding and fallback behavior is incomplete.

## What Is Missing

1. **Fulfillment set RBAC** (A6, A7): Medusa tests fine-grained role-based access for fulfillment_set:update vs fulfillment_set:create permissions on service zone operations. Native uses a single admin flag. Guard functions exist in `p14_sql_policy.sql` but are not wired into `18_sets.sql` handlers.

## Distance to Full Parity

**Immediate**: Wire p14_write_checks() and p14_deny_checks() into study.blood (currently missing). Apply PATCHES.md to integrate RBAC guards into 18_sets.sql, converting A6/A7 from MISSING to COVERED. This brings coverage to 55/18/0 (75.3%/24.7%/0%).

**Medium-term**: Add cart-state integration tests for D1/D2/D4 (store shipping options with regions, items, stock levels). This requires coordinated setup across cart, region and inventory modules. Brings coverage to 58/15/0.

**Long-term**: Implement per-location item pricing for calculated options (E6-E8), provider hook forwarding (E10-E12), and promotion recomputation (E5). These require changes to `67_delivery.sql` calculation logic and a hook mechanism. Translation seeding for F1-F3 verification. Full parity: 73/0/0.

## Issues Found

1. **study.blood incomplete**: Current study.blood calls p14_smoke(), p14_sql_policy_wire(), p14_sql_validate(), p14_read_checks() but does not call p14_write_checks() or p14_deny_checks(). The 05-study-body.txt proposes adding them but the change was not applied.

2. **Citation error in ledger**: The 04-declaration-ledger cites "fulfillmentcfg.blood:60" for B1/B2/B17/B18/B21/B22 but that file does not exist. The correct file is `layouts.blood:66` (function `shipping_layout_providers()`).

3. **Checks index overclaims**: The 03-checks-index.md summary says "54 COVERED, 19 PARTIAL, 0 MISSING" but this counts A6/A7 as "COVERED (admin flag only)" when they are genuinely MISSING (no fine-grained RBAC). The 04-declaration-ledger numbers (53/18/2) are correct.

## Files in This Lane

**SQL implementations** (46KB):
- p14_sql_validate.sql (30KB, 22 validation functions)
- p14_sql_policy.sql (15KB, 13 authorization/policy functions)

**Blood checks** (159KB):
- p14_read_checks.blood (98KB, 56 functions)
- p14_write_checks.blood (45KB, 31 functions)
- p14_deny_checks.blood (22KB, 49 functions)

**Blood wiring** (17KB):
- smoke.blood (350B, entry point)
- study.blood (184B, orchestrator - incomplete)
- p14_sql_validate_wire.blood (9KB, 14 functions)
- p14_sql_policy_wire.blood (8KB, 9 functions)

**Documentation**:
- 01-upstream-contracts.md (29KB, 73 declarations from 11 specs)
- 02-native-audit.md (16KB, existing native implementation audit)
- 03-checks-index.md (8KB, check function index)
- 03-parity-ledger.md (12KB, detailed coverage mapping)
- 04-declaration-ledger.md (23KB, declaration-by-declaration mapping)
- 05-study-body.txt (202B, proposed study.blood wiring - not applied)
- PATCHES.md (5KB, 3 integration patches for serial integrator)
