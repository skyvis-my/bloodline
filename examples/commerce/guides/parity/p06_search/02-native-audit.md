# p06 Search Engine - Native Audit

## Overview
Lane p06 covers search engine, ingestion, hydration, fallback and index admin. This audit traces the existing Bloodline implementation against Medusa 2.25.6 search and index routes.

## Existing SQL Functions (shop schema)

### Admin Search
- `shop.api_get_search(t, who, rid, sub_id, third_id, body)` - GET /admin/search
- `shop.api_get_search_indexes(t, who, rid, sub_id, third_id, body)` - GET /admin/search-indexes
- `shop.api_get_index_details(t, who, rid, sub_id, third_id, body)` - GET /admin/index/details
- `shop.api_indexjobs_reindex(t, who, rid, sub_id, third_id, body)` - POST /admin/search-indexes/:id/reindex
- `shop.api_indexjobs_delete(t, who, rid, sub_id, third_id, body)` - DELETE /admin/search-indexes/:id
- `shop.api_indexjobs_sync(t, who, rid, sub_id, third_id, body)` - POST /admin/index/sync
- `shop.ops_index_build(t, mode, since_time, filters)` - internal index builder

### Store Search
- `shop.product_search(t, who, body)` - POST /store/search (via shop.request dispatcher)

## Route Wiring

### Admin Routes
- GET /admin/search → `shop.api_get_search` (operations.blood:918, 91_admin.sql:521)
- GET /admin/search-indexes → `shop.api_get_search_indexes` (operations.blood:956, 91_admin.sql:540)
- GET /admin/index/details → `shop.api_get_index_details` (operations.blood:959, 91_admin.sql:541)
- POST /admin/search-indexes/:id/reindex → `shop.api_indexjobs_reindex` (operations.blood:362, 91_admin.sql:473)
- DELETE /admin/search-indexes/:id → `shop.api_indexjobs_delete` (operations.blood:364, 91_admin.sql:474)
- POST /admin/index/sync → `shop.api_indexjobs_sync` (operations.blood:366, 91_admin.sql:475)

### Store Route
- POST /store/search → `shop.product_search` (operations.blood:1174, 90_request.sql:36)

## Per-Capability Audit

### 1. GET /admin/search

**Native Implementation:**
- File: `native/admin/ops/70_search.sql` (lines 1-54)
- Function: `shop.api_get_search`
- Response shape: `{q, window, products[], orders[], customers[]}`
- Query validation: requires `q` (1-64 chars, trimmed, no control chars), rejects limit/offset/fields/entity
- Search scope: products (id, title, unit_price, stock), orders (id, subject, status, payment, currency), customers (subject, email, first_name, last_name, phone)
- Matching: ILIKE pattern on concatenated fields, max 20 rows per entity
- Tenant isolation: filters by `metadata->>'tenant' = t`
- Status: 200

**Medusa Contract (search/search.spec.ts:122-318):**
- Response shape: `{results: [{entity, data, count, offset, limit}]}`
- Query params: `q`, `entity` (single or array), `limit`, `offset`, `fields`
- Entity selection: restricts to requested entities, returns empty group for entities with no hits
- Per-entity pagination: each group has independent offset/limit/count
- Field selection: returns only index fields (id, title, handle, status, sales_channel_ids for product)
- Entity fallback: queries database for unindexed entities (region, return_reason)
- Status: 200, 400 (unknown params), 401 (anonymous)

**Gap Analysis:**
- **MISSING**: Entity selection (`entity` param) - native always returns all three entities
- **MISSING**: Per-entity pagination (offset/limit/count per group)
- **MISSING**: Empty group preservation (native drops entities with no hits)
- **MISSING**: Field selection (`fields` param)
- **MISSING**: Entity fallback for unindexed entities (region, return_reason)
- **MISSING**: Count per entity group
- **PARTIAL**: Tenant isolation (native has it, but shape differs)
- **PARTIAL**: Query validation (native rejects limit/offset, Medusa accepts them)

### 2. GET /admin/search-indexes

**Native Implementation:**
- File: `native/admin/ops/40_index.sql` (lines 191-197)
- Function: `shop.api_get_search_indexes`
- Response shape: `{search_indexes: [{name, provider, documents, indexed}], count}`
- Indexes listed: only "products"
- Fields: name (hardcoded "products"), provider (hardcoded "postgres"), documents (count), indexed (count of non-empty titles)
- Status: 200

**Medusa Contract (search/search.spec.ts:320-369):**
- Response shape: `{enabled, search_indexes: [{name, entity, status, last_synced_at, fields: [{name, type, searchable, sortable}]}]}`
- Indexes listed: product, customer, customer_directory
- Fields per index: name, type, searchable, sortable
- Status: ready/pending/processing
- Status: 200, 401 (anonymous)

**Gap Analysis:**
- **MISSING**: `enabled` field
- **MISSING**: `entity` field per index
- **MISSING**: `status` field per index (ready/pending/processing)
- **MISSING**: `last_synced_at` timestamp
- **MISSING**: `fields` array with name/type/searchable/sortable
- **MISSING**: customer and customer_directory indexes
- **PARTIAL**: Native only lists "products", Medusa lists three indexes

### 3. GET /admin/index/details

**Native Implementation:**
- File: `native/admin/ops/40_index.sql` (lines 199-213)
- Function: `shop.api_get_index_details`
- Response shape: `{index: {name, provider, matching, documents, fields: [{name, type, values, distinct}]}}`
- Fields: id (string), title (string), unit_price (number), stock (number)
- Matching: "substring"
- Status: 200

**Medusa Contract (index/index.spec.ts:36-86):**
- Response shape: `{metadata: [{id, entity, status, fields, updated_at, last_synced_key}]}`
- Entities: Product, ProductVariant, LinkProductVariantPriceSet, Price, SalesChannel, LinkProductSalesChannel, PriceSet (7 total)
- Fields per entity: array of field names
- Status: pending/processing/done
- Status: 200

**Gap Analysis:**
- **MISSING**: Multiple entities (native has only products index, Medusa has 7 entities)
- **MISSING**: `id` field per metadata entry
- **MISSING**: `entity` field
- **MISSING**: `status` field
- **MISSING**: `updated_at` timestamp
- **MISSING**: `last_synced_key`
- **PARTIAL**: Native returns one index with field details, Medusa returns metadata for 7 entities

### 4. POST /admin/search-indexes/:id/reindex

**Native Implementation:**
- File: `native/admin/ops/40_index.sql` (lines 98-145)
- Function: `shop.api_indexjobs_reindex`
- Response shape: `{job_id, indexes: ["products"]}`
- Path param: rid must be "products" (line 141)
- Body params: `since` (ISO timestamp), `filters` (object with id/title/unit_price/stock), `strategy` (swap/in_place)
- Status: 200

**Medusa Contract (search/search.spec.ts:371-431):**
- Response shape: `{job_id, indexes: ["product"]}`
- Path param: accepts any registered index (product, customer, customer_directory)
- Body params: `since` (ISO timestamp), `filters` (object)
- Status: 202 (accepted, runs in background), 400 (invalid since, unknown field), 404 (unknown index)

**Gap Analysis:**
- **MISSING**: 202 status (native returns 200)
- **MISSING**: Background execution (native runs synchronously)
- **MISSING**: Multiple index support (native only accepts "products")
- **MISSING**: 404 for unknown index name
- **PARTIAL**: Body validation (native accepts strategy, Medusa doesn't)

### 5. POST /admin/index/sync

**Native Implementation:**
- File: `native/admin/ops/40_index.sql` (lines 147-159)
- Function: `shop.api_indexjobs_sync`
- Response shape: `{}`
- Body params: `strategy` (full/reset)
- Status: 200

**Medusa Contract (index/index.spec.ts:88-172):**
- Response shape: `{}`
- Body params: `strategy` (default/continue, full, reset)
- Status: 200, 400 (invalid strategy)

**Gap Analysis:**
- **MISSING**: Default strategy (continue) - native only accepts full/reset
- **PARTIAL**: Strategy validation (native rejects invalid, but doesn't accept default)

### 6. DELETE /admin/search-indexes/:id

**Native Implementation:**
- File: `native/admin/ops/40_index.sql` (lines 161-189)
- Function: `shop.api_indexjobs_delete`
- Response shape: `{id, object: "search_index", deleted: true, deleted_versions}`
- Path param: rid must be "products" (line 170)
- Deletes: search_index, search_index_version, search_index_sync, search_postgres_index rows
- Status: 200

**Medusa Contract (search/search.spec.ts:435-530):**
- Response shape: `{id, object: "search_index", deleted: true, deleted_versions}`
- Path param: accepts any registered index
- Status: 200, 404 (unknown index), 401 (anonymous)

**Gap Analysis:**
- **MISSING**: Multiple index support (native only accepts "products")
- **MISSING**: 404 for unknown index name
- **COVERED**: Response shape matches
- **COVERED**: Deletes all versions and sync rows

### 7. POST /store/search

**Native Implementation:**
- File: `native/sql/10_catalog.sql` (lines 407-430)
- Function: `shop.product_search`
- Validation: `admin/catalog/discovery.blood` (lines 29-128)
- Response shape:
  - Single q: `{products, count, q, limit, offset}` (or without limit/offset if not echoed)
  - Queries array: `{results: [{nbHits, hits, limit, offset}]}`
- Body params: `q`, `queries`, `entity`, `filters`, `limit`, `offset`, `fields`, `pagination`
- Columns: id, title, unit_price, stock
- MAX_LIMIT: 100, MAX_OFFSET: 10_000
- Status: 200

**Medusa Contract (search/store-search.spec.ts:144-413):**
- Response shape: `{results: [{hits: [{id, document}], metadata: {skip, take}, facets}]}`
- Body params: `queries`, `entity`, `filters`, `fields`, `pagination` (take, skip, order), `search_options` (facets)
- Sales channel scoping: narrows to published products in key's channels
- Field validation: rejects fields index can't return
- Sort/order: supports order by field ASC/DESC
- Facets: returns facet counts for requested fields
- Status: 200, 400 (unknown fields, unknown search options, unknown order direction), 404 (non-indexed entity)

**Gap Analysis:**
- **MISSING**: Sales channel scoping (native doesn't filter by publishable key's channels)
- **MISSING**: Published-only scoping (native returns all products)
- **MISSING**: Sort/order (pagination.order)
- **MISSING**: Facets (search_options.facets)
- **MISSING**: 404 for non-indexed entities (native returns empty results)
- **MISSING**: Field validation against index retrievable fields
- **MISSING**: Response shape differs (native: hits array, Medusa: hits with id+document)
- **PARTIAL**: Pagination (native: limit/offset, Medusa: take/skip)
- **PARTIAL**: Field selection (native: fields string or array, Medusa: fields array)

## Summary of Absent Behaviors

1. **Admin search entity selection and per-entity pagination** - GET /admin/search doesn't support `entity` param or per-group offset/limit/count
2. **Admin search response shape** - Returns flat `{products, orders, customers}` instead of `{results: [{entity, data, count, offset, limit}]}`
3. **Search index metadata** - GET /admin/search-indexes and GET /admin/index/details lack status, entity, fields metadata, last_synced_at
4. **Reindex 202 and background execution** - POST /admin/search-indexes/:id/reindex returns 200 and runs synchronously, doesn't support multiple indexes
5. **Store search sales channel scoping and facets** - POST /store/search doesn't filter by publishable key's channels, doesn't support sort/order or facets

## Existing Check Files

- `native/admin/ops/search.blood` - Admin search checks (lines 1-53)
- `native/admin/ops/index.blood` - Index admin checks (lines 1-128)
- `admin/catalog/discovery.blood` - Store search validation (lines 1-198)
- `native/http/discovery.blood` - Store discovery checks (lines 1-91)

## Lane Entrypoint

- `native/admin/p06_search/study.blood` - calls `p06_smoke()`
- `native/admin/p06_search/smoke.blood` - placeholder smoke test
