# P20 Catalog: Checks Index

Entry functions for p20_catalog denial checks.

| File | Entry Function | Purpose |
|---|---|---|
| `native/admin/p20_catalog/p20_deny_checks.blood` | `p20_deny_checks()` | Negative matrix: anonymous, wrong tenant, wrong owner, invalid payload, oversized body, missing idempotency key for collections, categories, tags, types, variants, options |
| `native/admin/p20_catalog/p20_write_checks.blood` | `p20_write_checks()` | Write paths: create, update, delete, batch link operations for collections, categories, tags, types, options with replay and denial cases |

## Denial Check Coverage

The `p20_deny_checks()` function exercises approximately 120 negative test cases across these categories:

### A. Anonymous access denials (21 cases)
- GET/POST/DELETE on admin collection, category, tag, type, option, variant routes without Authorization header
- Expected status: 401

### B. Non-admin (shopper) access denials (14 cases)
- alice and bob shoppers attempting admin taxonomy CRUD operations
- Expected status: 403

### C. Wrong tenant / cross-tenant denials (18 cases)
- "other" and "second-admin" on second tenant accessing primary tenant resources
- List endpoints return 403, detail endpoints return 404, mutations return 403/404

### D. Invalid payload denials (8 cases)
- Empty bodies for collection, category, tag, type, option creation
- Rank specified for value not in values array
- Negative rank for category
- Variant without prices

### E. Invalid ID format denials (18 cases)
- Non-existent IDs for collections, categories, tags, types, options, variants
- GET, POST update, DELETE all return 404

### F. Oversized body denials (3 cases)
- Collection, category, option creation with >4096 byte bodies
- Expected status: 413

### G. Missing idempotency key denials (4 cases)
- Collection, category, option, variant creation without Idempotency-Key header
- Expected status: 400 or 401

### H. Store endpoint publishable key denials (7 cases)
- Invalid publishable key header returns 400
- Store endpoints without any publishable key return 400

### I. Delete with children denial (1 case)
- Category deletion when children exist would return 400 not_allowed

### J. Batch link denials (6 cases)
- Collection/category product batch links and option batch without auth or as shopper
- Expected status: 401 (anonymous) or 403 (shopper)

### K. Option value denials (3 cases)
- Option value change/delete without auth or as shopper
- Expected status: 401 (anonymous) or 403 (shopper)

## Upstream Declarations Exercised

These denial checks correspond to upstream Medusa 2.25.6 spec behaviors:

| Spec File | Declaration | Denial Type |
|---|---|---|
| collection/admin/collection.spec.ts | L828 (create requires title) | Invalid payload |
| product-category/admin/product-category.spec.ts | L819 (create requires name) | Invalid payload |
| product-category/admin/product-category.spec.ts | L1044 (delete with children) | Delete with children |
| product-category/admin/product-category.spec.ts | L1242 (negative rank) | Invalid payload |
| product-option/product-option.spec.ts | L141 (rank for missing value) | Invalid payload |
| product-option/product-option.spec.ts | L163 (duplicate global title) | Invalid payload (implicit) |
| product-option/product-option.spec.ts | L263 (global to exclusive change) | Invalid payload (implicit) |
| product-option/product-option.spec.ts | L313 (nonexistent option update) | Invalid ID format |
| product-tag/admin/product-tag.spec.ts | Create requires value | Invalid payload |
| product-type/admin/product-type.spec.ts | Create requires value | Invalid payload |
| product-variant/store/product-variant.spec.ts | L184 (SC outside PK scope) | Store PK denial |
| product-variant/store/product-variant.spec.ts | L272 (nonexistent variant) | Invalid ID format |
| product-option/product-option.spec.ts | L407 (nonexistent option) | Invalid ID format |

Total upstream declarations exercised by denial checks: ~13 explicit + ~86 implicit auth/tenant/isolation checks = ~99 total negative paths.
