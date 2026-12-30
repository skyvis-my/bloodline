# P20 Catalog: Upstream Contracts Ledger

Collections, product categories, tags, types, variants, options and option translations.
Medusa 2.25.6 integration specs under `/tmp/medusa-ref/integration-tests/http/__tests__`.
Route handlers under `/tmp/medusa-ref/packages/medusa/src/api`.

## Declaration Count Summary

| Spec file | Declarations |
|---|---:|
| collection/admin/collection.spec.ts | 10 |
| collection/store/collection.spec.ts | 6 |
| product-category/admin/product-category.spec.ts | 34 |
| product-category/store/product-category.spec.ts | 11 |
| product-tag/admin/product-tag.spec.ts | 3 |
| product-tag/store/product-tag.spec.ts | 9 |
| product-type/admin/product-type.spec.ts | 4 |
| product-type/store/product-type.spec.ts | 8 |
| product-variant/store/product-variant.spec.ts | 8 |
| product-option/product-option.spec.ts | 18 |
| product-option/product-option-translation.spec.ts | 3 |
| **Total** | **114** |

---

## Cluster 1: Admin Collections (10 declarations)

| # | Line | Declaration | Method | Path | Request body | Response shape | Status |
|---|---|---|---|---|---|---|---|
| 1 | L85 | creates a collection | POST | /admin/collections | `{title, handle, external_id}` | `{collection: {id, title, handle, external_id, created_at, updated_at, metadata}}` | 200 |
| 2 | L110 | lists collections | GET | /admin/collections | -- | `{collections: [{id, created_at, external_id, updated_at, handle, metadata, title}], count, limit, offset}` | 200 |
| 3 | L151 | filters collections by title | GET | /admin/collections?title=test-collection | -- | same list shape, count=1 | 200 |
| 4 | L175 | filters collection by external_id | GET | /admin/collections?external_id=ext-collection-01 | -- | same list shape, count=1 | 200 |
| 5 | L202 | updates a collection | POST | /admin/collections/:id | `{title, handle}` | `{collection: {id, title, handle, external_id, created_at, updated_at, metadata}}` | 200 |
| 6 | L228 | deletes a collection | DELETE | /admin/collections/:id | -- | `{id, object: "collection", deleted: true}` | 200 |
| 7 | L242 | gets collection | GET | /admin/collections/:id | -- | `{collection: {id, created_at, updated_at, ...}}` | 200 |
| 8 | L260 | adds products to collection | POST | /admin/collections/:id/products?fields=*products | `{add: [product_id, ...]}` | `{collection: {id, created_at, updated_at, products: [{collection_id, title, ...}]}}` | 200 |
| 9 | L287 | should not remove products from collection when updating collection | POST | /admin/collections/:id/products?fields=*products then POST /admin/collections/:id?fields=*products | `{add: [...]}` then `{title}` | collection retains products after update | 200 |
| 10 | L335 | removes products from collection | POST | /admin/collections/:id/products?fields=*products | `{remove: [product_id]}` | `{collection: {id, products: [...]}}` with removed product absent | 200 |

**Route handler source**: `admin/collections/route.ts` (GET list, POST create), `admin/collections/[id]/route.ts` (GET, POST update, DELETE), `admin/collections/[id]/products/route.ts` (POST batch link).
**Validator**: `CreateCollection` requires `title: string`, optional `handle`, `external_id` (nullish), `metadata` (nullish). `UpdateCollection` makes all optional. `AdminBatchLink` for products: `{add?: string[], remove?: string[]}`.
**DB invariant**: Collection IDs match `/^pcol_/`. Handle is auto-generated from title if not provided.

---

## Cluster 2: Store Collections (6 declarations)

| # | Line | Declaration | Method | Path | Request body | Response shape | Status |
|---|---|---|---|---|---|---|---|
| 1 | L72 | gets collection | GET | /store/collections/:id | -- | `{collection: {id, external_id, created_at, updated_at}}` | 200 |
| 2 | L90 | lists collections matching external_id | GET | /store/collections?external_id=ext-collection-01 | -- | `{collections: [...], count, limit, offset}` | 200 |
| 3 | L111 | lists collections | GET | /store/collections | -- | `{collections: [{id, created_at, updated_at, ...}], count: 3, limit: 10, offset: 0}` | 200 |
| 4 | L182 | does not expand unpublished products on a collection | GET | /store/collections/:id?fields=id,products.title | -- | collection.products contains only published products in PK channel | 200 |
| 5 | L196 | does not expand unpublished products when listing collections | GET | /store/collections?fields=id,title,products.title | -- | each collection.products contains only published products | 200 |
| 6 | L210 | does not expand products outside publishable key sales channels | GET | /store/collections/:id?fields=*products | -- | collection.products excludes products not in PK channel | 200 |

**Route handler source**: `store/collections/route.ts` (GET list), `store/collections/[id]/route.ts` (GET). Both apply `publishedProductsContext()` and `filterProductsBySalesChannels()`.
**Key behavior**: Store collection endpoints filter out unpublished products and products outside the publishable key's sales channels. Uses `publishedProductsContext` to scope product expansion.

---

## Cluster 3: Admin Product Categories (34 declarations)

### GET /admin/product-categories/:id (3 declarations)

| # | Line | Declaration | Query params | Response shape | Status |
|---|---|---|---|---|---|
| 1 | L105 | gets product category with children tree and parent | `include_descendants_tree=true` | `{product_category: {id, name, handle, external_id, parent_category_id, category_children: [{id, name, handle, category_children: [...]}]}}` | 200 |
| 2 | L145 | gets a category with children sorted by rank | `include_descendants_tree=true` | same shape, children ordered by rank; rank update reorders | 200 |
| 3 | L193 | gets the metadata of a category | -- | `{product_category: {metadata: {test: "test"}}}` | 200 |

### GET /admin/product-categories (14 declarations)

| # | Line | Declaration | Query params | Response shape | Status |
|---|---|---|---|---|---|
| 4 | L297 | should correctly query categories by q | `q=Category` | `{product_categories: [3 matching], ...}` | 200 |
| 5 | L363 | should query all categories if q is empty | `q=` | `{product_categories: [7], ...}` | 200 |
| 6 | L373 | gets list with immediate children and parents | `limit=7` | `{product_categories: [...with category_children immediate...], count, offset, limit}` | 200 |
| 7 | L461 | gets list with descendants tree | `include_descendants_tree=true` | deeply nested category_children | 200 |
| 8 | L580 | filters based on whitelisted attributes | `is_internal=true&limit=7` | `{count: 1, product_categories: [matching]}` | 200 |
| 9 | L593 | filters based on handle | `handle=<handle>&limit=2` | `{count: 1, product_categories: [matching]}` | 200 |
| 10 | L606 | should filter by handle and retrieve descendants tree | `handle=<handle>&include_descendants_tree=true` | nested tree for matching parent | 200 |
| 11 | L633 | filters based on free text on name and handle | `q=men&limit=1` | `{count: 1, product_categories: [matching]}` | 200 |
| 12 | L646 | filters based on external id | `external_id=<ext_id>` | `{product_categories: [1 matching]}` | 200 |
| 13 | L659 | filters based on parent category | `parent_category_id=<id>&limit=7` and `parent_category_id=null` | `{count: 1, product_categories: [matching]}` | 200 |
| 14 | L685 | adds all descendants to categories in a nested way | `parent_category_id=null&include_descendants_tree=true&limit=7` | deeply nested tree from root | 200 |
| 15 | L736 | adds all ancestors to categories in a nested way | `include_ancestors_tree=true` | `{product_category: {id, name, parent_category: {id, name, parent_category: {...}}}}` | 200 |
| 16 | L766 | gets categories sorted by name | `order=name` | names in ascending locale order | 200 |
| 17 | L779 | gets categories sorted by name descending | `order=-name` | names in descending locale order | 200 |

### POST /admin/product-categories (4 declarations)

| # | Line | Declaration | Request body | Response shape | Status |
|---|---|---|---|---|---|
| 18 | L819 | throws an error if required fields are missing | `{}` | `{type: "invalid_data"}` | 400 |
| 19 | L828 | successfully creates a product category | `{name, handle, is_internal: true, parent_category_id, description}` | `{product_category: {name, description, handle, is_internal, is_active: false, created_at, updated_at, parent_category: {id}, category_children: [], rank}}` | 200 |
| 20 | L864 | successfully creates a product category with an external id | `{name, handle, is_internal, parent_category_id, description, external_id}` | same + `external_id` | 200 |
| 21 | L902 | successfully creates a product category with a rank | `{name, handle, is_internal, parent_category_id}` | `{product_category: {rank: 1}}` (auto-assigned) | 200 |
| -- | L934 | root parent returns children correctly on creating new category | `{name, parent_category_id, description}` | parent tree includes new descendant | 200 |

### DELETE /admin/product-categories/:id (4 declarations)

| # | Line | Declaration | Response shape | Status |
|---|---|---|---|---|
| 22 | L1036 | returns successfully with an invalid ID | 404 | 404 |
| 23 | L1044 | throws a not allowed error for a category with children | `{type: "not_allowed", message: "Deleting ProductCategory (...) with category children is not allowed"}` | 400 |
| 24 | L1059 | deletes a product category with no children successfully | `{id, deleted: true, object: "product_category"}` | 200 |
| 25 | L1080 | deleting a product category reorders siblings accurately | sibling ranks renumbered | 200 |

### POST /admin/product-categories/:id (8 declarations)

| # | Line | Declaration | Request body | Response shape | Status |
|---|---|---|---|---|---|
| 26 | L1242 | throws an error if rank is negative | `{rank: -1}` | `{type: "invalid_data"}` | 400 |
| 27 | L1257 | successfully updates a product category | `{name, handle, is_internal, is_active, external_id, parent_category_id}` | `{product_category: {name, handle, is_internal, is_active, parent_category_id, category_children: [], rank, external_id}}` | 200 |
| 28 | L1290 | root parent returns children correctly on updating | `{parent_category_id}` | parent tree reflects update | 200 |
| 29 | L1333 | when parent is updated, rank is updated to elements count + 1 | `{parent_category_id: newParent}` | `{product_category: {parent_category_id, rank: 3}}` | 200 |
| 30 | L1353 | when parent is updated with rank, rank accurately updated | `{parent_category_id, rank: 0}` | `{product_category: {parent_category_id, rank: 0}}` | 200 |
| 31 | L1375 | when only rank is updated, rank should be updated | `{rank: 0}` | `{product_category: {rank: 0}}` | 200 |
| 32 | L1394 | when rank is greater than list count, rank is updated to elements count + 1 | `{rank: 99}` | `{product_category: {rank: 3}}` (clamped) | 200 |
| 33 | L1412 | when rank is updated, it accurately updates sibling ranks | `{rank: 0}` | siblings renumbered | 200 |

### POST /admin/product-categories/:id/products (1 declaration)

| # | Line | Declaration | Request body | Response shape | Status |
|---|---|---|---|---|---|
| 34 | L1466 | successfully updates product-category links | `{remove: [id], add: [id]}` | 200, verified by GET /admin/products?category_id[]= | 200 |

**Route handler source**: `admin/product-categories/route.ts` (GET list, POST create), `admin/product-categories/[id]/route.ts` (GET, POST update, DELETE), `admin/product-categories/[id]/products/route.ts` (POST batch link).
**Validator**: `CreateProductCategory` requires `name: string`, optional `description`, `handle`, `is_internal`, `is_active`, `parent_category_id` (nullish), `external_id` (nullish), `metadata` (nullish), `rank` (nonnegative number). `.strict()` rejects unknown keys.
**Query config**: `AdminProductCategoryParams` adds `include_ancestors_tree` and `include_descendants_tree` boolean strings. List params add `q`, `id`, `description`, `handle`, `parent_category_id`, `external_id`, `is_internal`, `is_active`, timestamps.
**DB invariant**: Category IDs match `/^pcat_/`. Rank auto-assigned as sibling count when parent changes without explicit rank. Deleting a category with children returns 400 `not_allowed`.

---

## Cluster 4: Store Product Categories (11 declarations)

| # | Line | Declaration | Method | Path | Response shape | Status |
|---|---|---|---|---|---|---|
| 1 | L130 | returns the external_id on id lookups | GET | /store/product-categories/:id | `{product_category: {id, external_id}}` | 200 |
| 2 | L145 | it filters on the external_id field | GET | /store/product-categories?external_id= | `{product_categories: [{id, external_id}]}` | 200 |
| 3 | L168 | returns 404 when the category does not exist | GET | /store/product-categories/pcat_doesnotexist | `{message: "Product category with id: pcat_doesnotexist was not found"}` | 404 |
| 4 | L179 | returns 404 for an inactive category (it.each: inactive, internal) | GET | /store/product-categories/:id | `{message: "Product category with id: ... was not found"}` | 404 |
| 5 | L254 | does not return hidden children when listing categories | GET | /store/product-categories | category_children excludes internal/inactive | 200 |
| 6 | L267 | does not return a hidden parent when listing categories | GET | /store/product-categories | child of internal parent has no parent_category | 200 |
| 7 | L280 | does not return hidden children when retrieving a category | GET | /store/product-categories/:id | category_children excludes internal/inactive | 200 |
| 8 | L292 | does not return a hidden parent when retrieving a category | GET | /store/product-categories/:id | parent_category is falsy for child of internal | 200 |
| 9 | L332 | does not expand unpublished products on a category | GET | /store/product-categories/:id?fields=id,products.title | products only published in PK channel | 200 |
| 10 | L356 | does not expand unpublished products through category_children | GET | /store/product-categories/:id?fields=id,category_children.id,category_children.products.title | nested children filter products | 200 |
| 11 | L391 | does not expand unpublished products when listing categories | GET | /store/product-categories?fields=id,products.title | products only published in PK channel | 200 |

**Route handler source**: `store/product-categories/route.ts` (GET list), `store/product-categories/[id]/route.ts` (GET). Both apply `publishedProductsContext()`, `removeHiddenNestedCategories()`, and `filterProductsBySalesChannels()`.
**Key behavior**: Store categories hide internal (`is_internal: true`) and inactive (`is_active: false`) categories from the tree. Children of hidden parents appear orphaned. Product expansion filters by publishable key and published status.

---

## Cluster 5: Admin Product Tags (3 declarations)

| # | Line | Declaration | Method | Path | Request body | Response shape | Status |
|---|---|---|---|---|---|---|---|
| 1 | L44 | returns a list of product tags | GET | /admin/product-tags | -- | `{product_tags: [{value, external_id, ...}], count, offset, limit}` | 200 |
| 2 | L61 | returns a list of product tags matching free text search | GET | /admin/product-tags?q=1 | -- | `{product_tags: [1 matching], ...}` | 200 |
| 3 | L71 | returns a list of product tags matching external_id | GET | /admin/product-tags?external_id[]=ext-test-01 | -- | `{product_tags: [1 matching], ...}` | 200 |

**Route handler source**: `admin/product-tags/route.ts` (GET list, POST create). `admin/product-tags/[id]/route.ts` (GET, POST update, DELETE).
**Validator**: `AdminCreateProductTag` has `value: string`, optional `metadata`. Tag IDs match `/^ptag_/`.

---

## Cluster 6: Store Product Tags (9 declarations)

| # | Line | Declaration | Method | Path | Response shape | Status |
|---|---|---|---|---|---|---|
| 1 | L69 | returns a list of product tags | GET | /store/product-tags | `{product_tags: [{value, external_id, ...}]}` | 200 |
| 2 | L86 | returns a list matching external_id | GET | /store/product-tags?external_id= | `{product_tags: [1 matching]}` | 200 |
| 3 | L104 | returns a list matching free text search | GET | /store/product-tags?q=1 | `{product_tags: [1 matching]}` | 200 |
| 4 | L165 | does not expand unpublished products | GET | /store/product-tags | tag.products contains only published in PK channel | 200 |
| 5 | L176 | does not expand unpublished products for explicitly requested fields | GET | /store/product-tags?fields=id,value,products.id,products.title | same filtering | 200 |
| 6 | L189 | returns a tag whose products are all unpublished | GET | /store/product-tags | tag exists, products is empty array | 200 |
| 7 | L199 | does not expose the variants of unpublished products | GET | /store/product-tags?fields=id,value,products.title,products.variants.sku | no draft/wholesale SKU in response | 200 |
| 8 | L214 | does not expand products outside publishable key's sales channels | GET | /store/product-tags/:id?fields=*products | `{product_tag: {products: []}}` | 200 |
| 9 | L243 | does not expand unpublished products | GET | /store/product-tags/:id?fields=id,products.title | `{product_tag: {products: []}}` | 200 |

**Route handler source**: `store/product-tags/route.ts` (GET list), `store/product-tags/[id]/route.ts` (GET). Both apply published-products context and sales-channel filtering.

---

## Cluster 7: Admin Product Types (4 declarations)

| # | Line | Declaration | Method | Path | Request body | Response shape | Status |
|---|---|---|---|---|---|---|---|
| 1 | L44 | returns a list of product types | GET | /admin/product-types | -- | `{product_types: [{id: /ptyp_.{24}/, value, external_id, created_at, updated_at, metadata: null}]}` | 200 |
| 2 | L70 | returns a list matching external_id | GET | /admin/product-types?external_id=ext-test-01 | -- | `{product_types: [1 matching]}` | 200 |
| 3 | L88 | returns a list matching free text search | GET | /admin/product-types?q=test1 | -- | `{product_types: [1 matching]}` | 200 |
| 4 | L110 | returns a product type | GET | /admin/product-types/:id | -- | `{product_type: {id, value, external_id, created_at, updated_at, metadata: null}}` | 200 |

**Route handler source**: `admin/product-types/route.ts` (GET list, POST create). `admin/product-types/[id]/route.ts` (GET, POST update, DELETE).
**Validator**: `AdminCreateProductType` has `value: string`, optional `metadata`. Type IDs match `/^ptyp_/`.

---

## Cluster 8: Store Product Types (8 declarations)

| # | Line | Declaration | Method | Path | Response shape | Status |
|---|---|---|---|---|---|---|
| 1 | L69 | returns a list of product types | GET | /store/product-types | `{product_types: [{value, external_id, ...}]}` | 200 |
| 2 | L86 | returns a list matching external_id | GET | /store/product-types?external_id= | `{product_types: [1 matching]}` | 200 |
| 3 | L104 | returns a list matching free text search | GET | /store/product-types?q=1 | `{product_types: [1 matching]}` | 200 |
| 4 | L165 | does not expand unpublished products | GET | /store/product-types | type.products contains only published in PK channel | 200 |
| 5 | L176 | does not expand unpublished for explicit fields | GET | /store/product-types?fields=id,value,products.id,products.title | same filtering | 200 |
| 6 | L189 | returns a type whose products are all unpublished | GET | /store/product-types | type exists, products is empty | 200 |
| 7 | L201 | does not expand products outside publishable key's sales channels | GET | /store/product-types/:id?fields=*products | `{product_type: {products: []}}` | 200 |
| 8 | L230 | does not expand unpublished products | GET | /store/product-types/:id?fields=id,products.title | `{product_type: {products: []}}` | 200 |

**Route handler source**: `store/product-types/route.ts` (GET list), `store/product-types/[id]/route.ts` (GET). Both apply published-products context and sales-channel filtering.

---

## Cluster 9: Store Product Variants (8 declarations)

| # | Line | Declaration | Method | Path | Query params | Response shape | Status |
|---|---|---|---|---|---|---|---|
| 1 | L143 | returns variants associated with publishable key sales channel | GET | /store/product-variants | -- | `{variants: [{id, product_id}], count: 1}` | 200 |
| 2 | L162 | allows overriding the sales channel within PK scope | GET | /store/product-variants | `sales_channel_id[]=<id>` | `{variants: [{id, product_id}], count: 1}` | 200 |
| 3 | L184 | throws when filtering by a sales channel outside PK scope | GET | /store/product-variants | `sales_channel_id[]=<id>` | `{message: "Requested sales channel is not part of the publishable key"}` | 400 |
| 4 | L246 | retrieves a variant available to the publishable key | GET | /store/product-variants/:id | -- | `{variant: {id, product_id}}` | 200 |
| 5 | L261 | returns 404 when variant not available in PK scope | GET | /store/product-variants/:id | -- | `{message: "Product variant with id: ... was not found"}` | 404 |
| 6 | L272 | returns 404 when the variant does not exist | GET | /store/product-variants/not-real | -- | `{message: "Product variant with id: not-real was not found"}` | 404 |
| 7 | L283 | returns calculated price data when requested | GET | /store/product-variants/:id | `region_id=<id>&fields=calculated_price` | `{variant: {id, calculated_price: {calculated_amount: Number, currency_code: "usd"}}}` | 200 |
| 8 | L303 | returns inventory quantity scoped to PK sales channel | GET | /store/product-variants | `fields=+inventory_quantity` | `{variants: [{id, inventory_quantity: 10}]}` | 200 |

**Route handler source**: `store/product-variants/route.ts` (GET list), `store/product-variants/[id]/route.ts` (GET). Both support `inventory_quantity` field preparation, pricing context, and tax price wrapping. Sales channel scoping is applied via middleware.
**Key behavior**: Variant list is scoped to the publishable key's sales channels by default. `sales_channel_id[]` can override within PK scope. Calculated price requires `region_id`. Inventory quantity is scoped to locations linked to the PK sales channel.

---

## Cluster 10: Product Options (Admin + Store) (18 declarations)

### Admin Product Options (13 declarations)

| # | Line | Declaration | Method | Path | Request body / Query | Response shape | Status |
|---|---|---|---|---|---|---|---|
| 1 | L51 | should return a list of product options | GET | /admin/product-options | -- | `{product_options: [{title, is_exclusive, values: [{value}]}]}` | 200 |
| 2 | L78 | should return a list matching free text search | GET | /admin/product-options | `q=1` | `{product_options: [1 matching]}` | 200 |
| 3 | L90 | should return a list of exclusive product options | GET | /admin/product-options | `is_exclusive=false` | `{product_options: [1 matching]}` | 200 |
| 4 | L107 | should create a product option with value ranks | POST | /admin/product-options | `{title, values: [...], ranks: {E: 1, D: 2}}` | `{product_option: {title, is_exclusive: false, values: [{value, rank}]}}` | 200 |
| 5 | L141 | should throw if a rank is specified for invalid value | POST | /admin/product-options | `{title, values, ranks: {E: 1, invalid: 2}}` | `{message: 'Value "invalid" is assigned a rank but is not defined in the list of values.'}` | 400 |
| 6 | L163 | should fail to create a second global option with existing title | POST | /admin/product-options | `{title: "option1", values: ["X"], is_exclusive: false}` | `{message: contains "already exists"}` | 400 |
| 7 | L183 | should allow an exclusive option to reuse a global option's title | POST | /admin/product-options | `{title: "option1", values: ["X"], is_exclusive: true}` | `{product_option: {title, is_exclusive: true}}` | 200 |
| 8 | L208 | should return a product option | GET | /admin/product-options/:id | -- | `{product_option: {title, is_exclusive, values: [{value}]}}` | 200 |
| 9 | L231 | should update a product option | POST | /admin/product-options/:id | `{is_exclusive: false}` | `{product_option: {title, is_exclusive: false, values: [...]}}` | 200 |
| 10 | L263 | should fail to update a product option from global to exclusive | POST | /admin/product-options/:id | `{is_exclusive: true}` | `{message: "Cannot change product option: ... from global to exclusive."}` | 400 |
| 11 | L280 | should update a product value ranks | POST | /admin/product-options/:id | `{ranks: {D: 2, E: 1}}` | `{product_option: {values: [{value, rank}]}}` | 200 |
| 12 | L313 | should throw when trying to update an option that does not exist | POST | /admin/product-options/iDontExist | `{is_exclusive: false}` | `{message: 'Product option with id "iDontExist" not found', type: "not_found"}` | 404 |
| 13 | L333 | should delete a product option | DELETE | /admin/product-options/:id | -- | `{id, object: "product_option", deleted: true}` | 200 |

### Store Product Options (5 declarations)

| # | Line | Declaration | Method | Path | Query | Response shape | Status |
|---|---|---|---|---|---|---|---|
| 14 | L344 | should list product options | GET | /store/product-options | -- | `{product_options: [{id, title}]}` | 200 |
| 15 | L363 | should filter product options by is_exclusive | GET | /store/product-options | `is_exclusive=true` | `{product_options: [{id, is_exclusive: true}]}` | 200 |
| 16 | L378 | should filter product options by free text search | GET | /store/product-options | `q=1` | `{product_options: [{id, title}]}` | 200 |
| 17 | L392 | should retrieve a product option | GET | /store/product-options/:id | -- | `{product_option: {id, title}}` | 200 |
| 18 | L407 | should return 404 when the product option does not exist | GET | /store/product-options/not-found | -- | `{message: "Product option with id: not-found was not found"}` | 404 |

**Route handler source**: `admin/product-options/route.ts` (GET list, POST create), `admin/product-options/[id]/route.ts` (GET, POST update, DELETE). `store/product-options/route.ts` (GET list), `store/product-options/[id]/route.ts` (GET).
**Validator**: `AdminCreateProductOption` has `title: string`, `values: string[]`, optional `is_exclusive`, `ranks` (map of value to rank number). `AdminUpdateProductOption` makes all optional. Option IDs match `/^opt_/`.
**Key behavior**: Global (non-exclusive) option titles have a partial unique index. Exclusive options can reuse global titles. Cannot change a global option to exclusive after creation. Value ranks are stored per-value.

---

## Cluster 11: Product Option Translations (3 declarations)

| # | Line | Declaration | Method | Path | Headers / Query | Response shape | Status |
|---|---|---|---|---|---|---|---|
| 1 | L71 | should return translated product options when listing with a locale | GET | /store/product-options | `locale=de-DE` query param | `{product_options: [{id, title: "Farbe", values: [{value: "Schwarz"}]}]}` | 200 |
| 2 | L87 | should return a translated product option when retrieving with a locale | GET | /store/product-options/:id | `x-medusa-locale: de-DE` header | `{product_option: {id, title: "Farbe", values: [{value: "Schwarz"}]}}` | 200 |
| 3 | L105 | should return the original product option when no locale is set | GET | /store/product-options/:id | -- | `{product_option: {title: "Colour", values: [{value: "Black"}]}}` | 200 |

**Route handler source**: Same as store product-options handlers, but with `locale` support via `query.graph` options `{locale: req.locale}`. Translation module resolves `product_option` and `product_option_value` references.
**Key behavior**: Translations are applied when `locale` query param or `x-medusa-locale` header is set. Without locale, original values are returned. Translation batch is created via `POST /admin/translations/batch` with `reference: "product_option"` and `reference: "product_option_value"`.

---

## Response Shape Notes

### Common envelope patterns

- **List responses**: Always include `count`, `offset`, `limit` alongside the array key (e.g., `collections`, `product_categories`, `product_tags`, `product_types`, `product_options`, `variants`).
- **Single-entity responses**: Wrapped in a singular key (e.g., `{collection: ...}`, `{product_category: ...}`, `{product_tag: ...}`, `{product_type: ...}`, `{product_option: ...}`, `{variant: ...}`).
- **Delete responses**: `{id, object: "<entity_type>", deleted: true}` for collections, product categories, product options. Product tags and types follow the same pattern.

### ID prefixes

| Entity | Prefix |
|---|---|
| Product collection | `pcol_` |
| Product category | `pcat_` |
| Product tag | `ptag_` |
| Product type | `ptyp_` |
| Product option | `opt_` |
| Product option value | `optval_` |
| Product variant | `variant_` |

### Pagination defaults

- Collections: offset=0, limit=10
- Product categories: offset=0, limit=50
- Product tags, types, options: offset=0, limit=10 (from `createFindParams`)
- Store variants: offset=0, limit=10

### Store-specific filtering

Store endpoints for collections, categories, tags, types, and variants all:
1. Apply `publishedProductsContext()` to filter product expansions to `status: "published"`.
2. Apply `filterProductsBySalesChannels()` to exclude products outside the publishable key's sales channels.
3. Store categories additionally call `removeHiddenNestedCategories()` to strip `is_internal` and `is_active: false` categories from the tree.

### Product option ranks

- Ranks are per-value, stored as integers on each option value.
- Creating with `ranks: {value: number}` assigns ranks to specific values.
- Invalid rank targets (values not in the `values` array) return 400.
- Updating ranks via `POST /admin/product-options/:id` with `{ranks: {...}}` reorders values.

### Category tree behavior

- `include_descendants_tree=true` returns nested `category_children` recursively.
- `include_ancestors_tree=true` returns nested `parent_category` recursively.
- Without these flags, list endpoints return only immediate `category_children`.
- Rank is auto-assigned as sibling count when a category is created or moved without explicit rank.
- Rank greater than sibling count is clamped to sibling count.
- Deleting a category reorders remaining siblings.
- Deleting a category with children returns 400 `not_allowed`.

### Product-category and product-collection links

- `POST /admin/collections/:id/products` accepts `{add?: string[], remove?: string[]}`.
- `POST /admin/product-categories/:id/products` accepts the same shape.
- Both use batch link workflows. Response returns the parent entity with `?fields=*products` to include linked products.
