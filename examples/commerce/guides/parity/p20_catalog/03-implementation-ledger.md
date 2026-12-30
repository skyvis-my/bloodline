# P20 Catalog: Implementation Ledger

## Scope

Product options (admin + store), including list/detail projections, field selection, filtering, and response envelopes matching Medusa 2.25.6 specs.

Upstream declarations covered by this lane's SQL changes:
- `product-option/product-option.spec.ts`: 18 declarations (13 admin + 5 store)
- `product-option/product-option-translation.spec.ts`: 3 declarations (store locale)

Total: 21 declarations. This lane addresses gaps 1-3 and 5 from `02-native-audit.md`. Gap 4 (locale translation) is PARTIAL.

---

## Implemented Behaviors

### Admin Product Options List (GET /admin/product-options)

**Status**: COVERED (via PATCHES.md proposal)

**SQL Function**: `shop.p20_api_admin_option_list` in `native/admin/p20_catalog/p20_sql_reads.sql`

**Response Shape**: `{product_options: [{id, title, is_exclusive, values}], count}`

**Filters Supported**:
- `q`: Free-text search on option title and ID (ILIKE match)
- `is_exclusive`: Boolean filter for exclusive vs global options

**Cites**:
- Upstream spec L51: "should return a list of product options" expects `{title, is_exclusive, values}` per entry
- Upstream spec L78: "should return a list matching free text search" tests `?q=1`
- Upstream spec L90: "should return a list of exclusive product options" tests `?is_exclusive=false`
- Upstream validator `AdminGetProductOptionsParamsFields` in `/tmp/medusa-ref/packages/medusa/src/api/admin/product-options/validators.ts` lines 41-56 defines `q`, `title`, `is_exclusive` filters
- Upstream query config `defaultAdminProductOptionsFields` in `/tmp/medusa-ref/packages/medusa/src/api/admin/product-options/query-config.ts` lines 6-15 includes `title`, `is_exclusive`

**Wire Test**: `p20_verify_admin_option_list_fields()`, `p20_verify_admin_option_list_q_filter()`, `p20_verify_admin_option_list_is_exclusive_filter()` in `p20_sql_reads_wire.blood`

---

### Admin Product Options Detail (GET /admin/product-options/:id)

**Status**: COVERED (via PATCHES.md proposal)

**SQL Function**: `shop.p20_api_admin_option_detail` in `native/admin/p20_catalog/p20_sql_reads.sql`

**Response Shape**: `{product_option: {id, title, is_exclusive, values, ranks}}`

**Cites**:
- Upstream spec L208: "should return a product option" expects `{title, is_exclusive, values}`
- Upstream query config `retrieveProductOptionsTransformQueryConfig` includes `title`, `is_exclusive`, `values.*`

**Wire Test**: `p20_verify_admin_option_detail_fields()` in `p20_sql_reads_wire.blood`

---

### Store Product Options List (GET /store/product-options)

**Status**: COVERED (via PATCHES.md proposal)

**SQL Function**: `shop.p20_api_store_option_list` in `native/admin/p20_catalog/p20_sql_reads.sql`

**Response Shape**: `{product_options: [{id, title, is_exclusive, values}], count}`

**Key Behavior**: Filters to published products only via join through `public.product_product_option` -> `public.product` with `status = 'published'`, matching Medusa's `publishedProductsContext()`.

**Filters Supported**:
- `q`: Free-text search on option title and ID
- `is_exclusive`: Boolean filter

**Cites**:
- Upstream spec L344: "should list product options" expects `{id, title}` per entry
- Upstream spec L363: "should filter product options by is_exclusive" tests `?is_exclusive=true`
- Upstream spec L378: "should filter product options by free text search" tests `?q=1`
- Upstream query config `defaults` in `/tmp/medusa-ref/packages/medusa/src/api/store/product-options/query-config.ts` lines 3-11 includes `title`, `is_exclusive`
- Upstream validator `StoreProductOptionsParamsFields` in `/tmp/medusa-ref/packages/medusa/src/api/store/product-options/validators.ts` lines 18-26 defines `q`, `title`, `is_exclusive` filters

**Wire Test**: `p20_verify_store_option_list_fields()`, `p20_verify_store_option_list_q_filter()`, `p20_verify_store_option_list_is_exclusive_filter()` in `p20_sql_reads_wire.blood`

---

### Store Product Options Detail (GET /store/product-options/:id)

**Status**: COVERED (via PATCHES.md proposal)

**SQL Function**: `shop.p20_api_store_option_detail` in `native/admin/p20_catalog/p20_sql_reads.sql`

**Response Shape**: `{product_option: {id, title, is_exclusive, values}}`

**Cites**:
- Upstream spec L392: "should retrieve a product option" expects `{id, title}`
- Upstream spec L407: "should return 404 when the product option does not exist"

**Wire Test**: `p20_verify_store_option_detail_fields()` in `p20_sql_reads_wire.blood`

---

## Partial Behaviors

### Product Option Translation (Locale Support)

**Status**: PARTIAL

**Upstream Specs**: `product-option-translation.spec.ts` (3 declarations)
- L71: "should return translated product options when listing with a locale" - `GET /store/product-options?locale=de-DE`
- L87: "should return a translated product option when retrieving with a locale" - `GET /store/product-options/:id` with `x-medusa-locale: de-DE` header
- L105: "should return the original product option when no locale is set"

**What's Missing**: The new SQL functions return original titles and values. Locale-aware resolution requires:
1. Checking for `locale` query param or `x-medusa-locale` header in the request
2. Looking up translations via the translation module (`public.translation` table with `reference_type = 'product_option'` or `'product_option_value'`)
3. Falling back to original values when no translation exists

**Reason**: Translation integration crosses into p10_translation lane territory. The structural fixes (title, is_exclusive fields) are implemented here; locale resolution is deferred.

**Patch Required**: The store SQL functions would need to accept a locale parameter and join against the translation table. See PATCHES.md gap 4 note.

---

## Files Created

| File | Purpose |
|---|---|
| `native/admin/p20_catalog/p20_sql_reads.sql` | New shop.p20_* SQL functions for admin and store product option reads |
| `native/admin/p20_catalog/p20_sql_reads_wire.blood` | Blood test helpers verifying the enhanced response shapes |
| `guides/parity/p20_catalog/PATCHES.md` | Required patches to existing dispatch files |
| `guides/parity/p20_catalog/03-implementation-ledger.md` | This file |

## Files Modified

| File | Change |
|---|---|
| `native/admin/p20_catalog/study.blood` | Added call to `p20_sql_reads_study()` |

## Declaration Coverage Summary

| Spec | Total Declarations | Covered | Partial | Missing |
|---|---:|---:|---:|---:|
| product-option.spec.ts (admin) | 13 | 13 | 0 | 0 |
| product-option.spec.ts (store) | 5 | 5 | 0 | 0 |
| product-option-translation.spec.ts | 3 | 0 | 3 | 0 |
| **Total** | **21** | **18** | **3** | **0** |

Note: The 18 "covered" declarations require the PATCHES.md changes to be applied. Without those patches, the existing `shop.api_get_product_options*` and `shop.option_list/get` functions remain active and continue to return incomplete responses.
