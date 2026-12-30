# P05 Product Lane — Parity Position

**Lane**: Product CRUD, variants, import/export, SKU search
**Upstream declarations**: 219 (8 Medusa 2.25.6 specs)
**Date**: 2026-12-30

## Current Position

| Status | Count | Percentage |
|--------|-------|------------|
| COVERED | 65 | 29.7% |
| PARTIAL | 105 | 47.9% |
| MISSING | 49 | 22.4% |
| **Total** | **219** | **100%** |

Note: The declaration ledger table contains 209 rows; 10 declarations from upstream specs are not mapped.

## What Is Genuinely Covered Now

1. **Admin product list/query** (Cluster 1): Existing `shop.api_get_products` handles basic envelope, pagination, status/type/collection/tag/id/handle/external_id/is_giftcard/price_list/sales_channel filters, variant SKU/EAN/UPC/barcode matching, and search across title/description/SKU. Wired to GET /admin/products.

2. **Admin product get** (Cluster 2): Existing `shop.product_get` returns product with default relations. Wired to GET /admin/products/{id}.

3. **Product CRUD basics** (Cluster 3): Create via `shop.publish`, update via `shop.catalog_edit`, delete via `shop.api_catalog_delete`. All wired. Basic field updates work.

4. **Variant CRUD** (Clusters 7, 8, 12): Create via `shop.api_variants_create`, update via `shop.api_post_products_id_variants_variant`, delete via `shop.api_delete_products_id_variants_variant`. All wired.

5. **Batch operations** (Cluster 9): Product batch via `shop.api_catalog_batch`, variant batch via `shop.api_variantbatch_post_products_id_variants_batch`. Wired.

6. **Import/export** (Clusters 15, 16, 18): Legacy CSV import, JSON file_key import, export. All wired via existing import/export handlers.

7. **Auth denial matrix**: Anonymous 401, shopper 403, wrong-tenant 403/404 on all admin routes. Enforced by admin_bridge.blood middleware.

8. **Store product list/retrieve** (Clusters 20, 21, 24, 27): Existing `shop.product_list` handles PK/channel scoping, published-only filtering, basic field selection, collection/tag/handle/SKU filters, ordering. Wired to GET /store/products and /store/products/{id}.

## What Is Partial (Implemented But Not Wired)

The p05 lane implemented 57 SQL functions (8 reads, 11 writes, 18 validators, 18 policy, 2 helpers) that enhance Medusa parity but are **not yet connected to routes**:

- Enhanced product list with with_deleted support, complex filters
- Full product update with metadata deletion semantics, sales channel replace, image/tag replacement
- Variant update with price preservation
- Option batch dispatcher (add by ID, add inline, remove, update with ranks)
- Inventory item batch operations
- Full-shape product batch (complex products with variants/options)
- Collection-product batch add/remove
- Request validators (status, handle uniqueness, variant code uniqueness, inventory items, batch limits, import/export, idempotency)
- Publishable key validation and sales channel scoping helpers

These require route wiring via PATCHES.md to become functional.

## What Is Missing (Not Implemented)

1. **Price list calculation engine** (8 declarations): calculated_price with sale/override price list types. Requires pricing engine that picks lower of sale/default and always uses override.

2. **Tax computation engine** (9 declarations): Tax inclusive/exclusive regions, automatic_taxes gating, cart context tax. Not in native codebase.

3. **Store inventory visibility** (5 declarations): PK-scoped inventory quantity, SC-linked location levels, multi-SC+PK ambiguity detection.

4. **Advanced import features** (5 declarations): Region price import ("Variant Price Region [CUR]"), complex option configurations (Variant Option N Id/Is Exclusive columns), delimiter detection.

5. **Complex filter operators** (affects ~10 declarations): $$eq, $$ne, $$in, $$nin, $$gt, $$gte, $$lt, $$lte, $$like, $$ilike, $$re. Current implementation supports only equality and array membership.

6. **Fine-grained RBAC** (2 declarations): Import/export requiring product_variant:create/update/delete + sales_channel:update policies. Native uses simple admin flag.

7. **Workflow hook rollback** (1 declaration): Medusa's updateProductsWorkflow.hooks.productsUpdated throwing NOT_ALLOWED. Requires event system.

## Critical Issues

1. **Duplicate p05_smoke()**: Three files define `p05_smoke()` (smoke.blood, p05_sql_writes_wire.blood, p05_sql_policy_wire.blood). This causes compilation errors. Must consolidate into one.

2. **study.blood incomplete**: Only calls p05_smoke() and p05_sql_reads_study(). Missing p05_deny_checks() and p05_write_checks().

3. **Ledger overclaims**: The ledger summary claims 104/52/63 but the table contains 68/103/38. Many "COVERED" claims assume p05 functions are wired when they are not. Actual coverage is ~65/105/49.

## Distance to Full Parity

**Immediate (requires route wiring)**: ~40 PARTIAL→COVERED by applying PATCHES.md. This brings coverage to ~105/114/0 (48%/52%/0%).

**Medium-term (requires new engines)**: Price list calculation (+8), tax computation (+9), store inventory visibility (+5). Brings coverage to ~127/114/27 (58%/52%/12%).

**Long-term (requires schema/architecture changes)**: Complex filter operators (+10), advanced import (+5), fine-grained RBAC (+2), workflow hooks (+1). Brings coverage to ~145/114/42 (66%/52%/19%).

**Full parity**: 219/0/0 requires resolving all MISSING items plus verifying all PARTIAL behaviors match Medusa semantics exactly.

## Files in This Lane

**SQL implementations** (2,476 lines):
- p05_sql_reads.sql (558 lines, 8 functions)
- p05_sql_writes.sql (798 lines, 11 functions)
- p05_sql_validate.sql (581 lines, 15 functions)
- p05_sql_policy.sql (539 lines, 18 functions)

**Blood checks** (1,884 lines):
- p05_read_checks.blood (571 lines, 32 functions)
- p05_write_checks.blood (705 lines, 18 functions)
- p05_deny_checks.blood (440 lines, 30 functions)

**Blood wiring** (486 lines):
- smoke.blood (26 lines)
- p05_sql_reads_wire.blood (149 lines)
- p05_sql_writes_wire.blood (143 lines)
- p05_sql_policy_wire.blood (168 lines)

**Documentation**:
- 01-upstream-contracts.md (43KB, 219 declarations from 8 specs)
- 02-native-audit.md (22KB, existing native implementation audit)
- 03-implementation-ledger.md (12KB, SQL function details)
- 03-checks-index.md (1KB, check function index)
- 04-declaration-ledger.md (49KB, declaration-by-declaration mapping)
- 05-study-body.txt (5KB, proposed study.blood wiring)
- PATCHES.md (10KB, 7 integration patches for serial integrator)
