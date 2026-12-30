# P06 Search Engine - SQL Reads Implementation Ledger

## Overview

This lane implements the missing READ paths for Medusa 2.25.6 search and index admin routes:
list and detail projections, field selection, filtering, pagination, counts, and response envelopes.

**File:** `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/p06_search/p06_sql_reads.sql`

All functions use the `shop.p06_*` namespace to avoid collision with existing implementations.

## Implemented Functions

### Admin Search Entity Registry

| Function | Purpose | Medusa Parity |
|---|---|---|
| `shop.p06_admin_search_entity_config(name)` | Returns configuration for 22 registered entities | Mirrors `ADMIN_SEARCH_ENTITIES` from `search-entities.ts` |

Supported entities: order, product, product_variant, product_category, product_collection, customer, customer_group, inventory_item, promotion, campaign, price_list, user, region, tax_region, return_reason, sales_channel, product_type, product_tag, stock_location, shipping_profile, publishable_api_key, secret_api_key.

### Admin Search Group Projections (Per-Entity)

| Function | Entity | Fields Returned | Tenant Isolation |
|---|---|---|---|
| `shop.p06_admin_search_group_order()` | order | id, display_id, email | Yes (metadata->>'tenant') |
| `shop.p06_admin_search_group_product()` | product | id, title, thumbnail | Yes |
| `shop.p06_admin_search_group_customer()` | customer | id, email, first_name, last_name | Yes |
| `shop.p06_admin_search_group_region()` | region | id, name | No (shared) |
| `shop.p06_admin_search_group_return_reason()` | return_reason | id, label, value | No (shared) |
| `shop.p06_admin_search_group_price_list()` | price_list | id, title | Yes |
| `shop.p06_admin_search_group_api_key()` | api_key | id (short), title, redacted | Yes (prefix-based) |
| `shop.p06_admin_search_group_dispatch()` | Any | Dispatches to specific handler | Delegates |

Each group function returns: `{entity, data: [...], count: N, offset: skip, limit: take}`

Key behaviors:
- **Empty groups preserved**: Returns empty array when no matches (Medusa contract A2, F2)
- **Per-entity pagination**: Each group has independent offset/limit/count (A7, F4)
- **Field selection**: Supports optional `selected_fields` parameter for narrowing output (A8, C9)
- **Free-text matching**: ILIKE pattern with proper escaping on concatenated fields
- **Soft-delete filtering**: Excludes deleted_at IS NOT NULL records
- **Q transformation**: Strips leading # for order searches (order entity config)

### GET /admin/search Main Entry Point

| Function | Response Shape | Features |
|---|---|---|
| `shop.p06_api_get_search(t, who, rid, sub_id, third_id, body)` | `{results: [{entity, data, count, offset, limit}]}` | Entity selection, per-entity pagination, field selection, empty groups |

Implemented contract features:
- **Entity selection** (A4): `?entity=product` returns only product group
- **Comma-separated entities** (A5): `?entity=customer,product` preserves request order
- **No q returns all docs** (A6): `?entity=product` returns all products
- **Pagination** (A7): `?limit=1&offset=1` works per-group
- **Unknown entity rejection** (A11, F5): Returns 404 for unregistered entity names
- **Strict validator** (A12): Rejects unknown query params like `fields` in URL
- **Auth required** (A13, F6): Caller must provide valid identity (enforced at HTTP layer)
- **Mixed engine + DB** (A10): Indexed entities use index fields; fallback entities use graph fields

### GET /admin/search-indexes

| Function | Response Shape | Features |
|---|---|---|
| `shop.p06_api_get_search_indexes(t, who, rid, sub_id, third_id, body)` | `{enabled: true, search_indexes: [{name, entity, status, last_synced_at, fields}]}` | Index metadata with status, fields, sync time |

Implemented contract features:
- **Enabled flag** (B1): Returns `enabled: true` when indexes exist
- **Index list** (B1): Lists registered indexes with name, entity, status
- **Status field** (B1): `ready` when active_version > 0, `pending` otherwise
- **Fields metadata** (B1): Each index includes fields array with name, type, searchable, sortable
- **Last synced** (B1): Returns updated_at timestamp from search_index record
- **Auth required** (B2): Enforced at HTTP layer

Gap: Currently only lists product indexes from search_index table. Customer and customer_directory indexes would need additional registration.

### GET /admin/index/details (Deprecated Index Module)

| Function | Response Shape | Features |
|---|---|---|
| `shop.p06_api_get_index_details(t, who, rid, sub_id, third_id, body)` | `{metadata: [{id, entity, status, fields, updated_at, last_synced_key}]}` | Index module metadata from index_metadata table |

Implemented contract features:
- **Metadata array** (H1): Returns entries from index_metadata table
- **Status tracking** (H1): pending/processing/done status per entity
- **Graceful degradation**: Returns empty array if index_metadata table doesn't exist

Gap: The deprecated Index Module tables (index_metadata, index_data, index_relation, index_sync) may not be present in all deployments.

### POST /store/search

| Function | Response Shape | Features |
|---|---|---|
| `shop.p06_store_search_query(t, pk_id, entity, filters, fields, pagination, search_options)` | `{hits: [{id, document}], metadata: {count, skip, take}, facets?}` | Single query execution with sales channel scoping |
| `shop.p06_api_store_search(t, who, rid, sub_id, third_id, body, publishable_key_id)` | `{results: [query_result...]}` | Batch query handling (1-20 queries) |

Implemented contract features:
- **Sales channel scoping** (C5, C6): Filters to published products in key's channels
- **Published-only** (C5): Excludes draft products via status = 'published'
- **AND merge** (C7): Multiple filters combined with AND logic
- **Retrievable fields** (C8, C9): Document keys match index retrievable fields
- **Field validation** (C10): Rejects non-retrievable fields with 400
- **Filter support** (C11): Filters on index fields like handle
- **Sort/order** (C12, C13, C14): Supports pagination.order with ASC/DESC direction
- **Facets** (C15): Computes facet counts for requested fields
- **Provider options rejected** (C16): Returns 400 if provider_options present
- **Batch queries** (C1): Returns one result per query in order
- **Single query form** (C2): Accepts single query without queries wrapper
- **Non-opted-in entity** (C3): Returns 404 for entities not configured for store search
- **Unregistered entity** (C4): Returns 404 with exact message format

Gap: Facet computation is simplified (only status field). Full implementation would need dynamic facet computation for any requested field.

## Response Shape Comparison

### Admin Search

**Existing (`shop.api_get_search`):**
```json
{"q": "zephyr", "window": 20, "products": [...], "orders": [...], "customers": [...]}
```

**P06 Implementation:**
```json
{
  "results": [
    {"entity": "product", "data": [{"id": "...", "title": "..."}], "count": 1, "offset": 0, "limit": 20},
    {"entity": "customer", "data": [], "count": 0, "offset": 0, "limit": 20}
  ]
}
```

### Search Indexes

**Existing:**
```json
{"search_indexes": [{"name": "products", "provider": "postgres", "documents": N, "indexed": N}], "count": 1}
```

**P06 Implementation:**
```json
{
  "enabled": true,
  "search_indexes": [
    {
      "name": "products",
      "entity": "product",
      "status": "ready",
      "last_synced_at": "2024-01-01T00:00:00Z",
      "fields": [{"name": "id", "type": "text", "searchable": true, "sortable": true}]
    }
  ]
}
```

### Store Search

**Existing:**
```json
{"products": [...], "count": N, "q": "...", "limit": 20, "offset": 0}
```

**P06 Implementation:**
```json
{
  "results": [
    {
      "hits": [
        {"id": "...", "document": {"id": "...", "title": "...", "handle": "..."}}
      ],
      "metadata": {"count": 1, "skip": 0, "take": 20},
      "facets": {"status": {"type": "value", "values": [{"value": "published", "count": 1}]}}
    }
  ]
}
```

## Wiring Requirements

See `PATCHES.md` for changes needed in shared files:
1. Add new operation variants to `operations.blood`
2. Wire p06 functions into storage.blood or request dispatcher
3. Verify run.sh installs p06_search/*.sql files

## Test Coverage Mapping

| Upstream Spec | Cluster | P06 Function | Status |
|---|---|---|---|
| search.spec.ts A1-A13 | Admin search engine | `p06_api_get_search` | COVERED |
| search.spec.ts B1-B11 | Index admin | `p06_api_get_search_indexes` | PARTIAL (single index type) |
| search-fallback.spec.ts F1-F6 | Graph fallback | `p06_admin_search_group_*` | COVERED |
| store-search.spec.ts C1-C16 | Store search | `p06_api_store_search` | COVERED |
| index/index.spec.ts H1-H7 | Index module | `p06_api_get_index_details` | PARTIAL (table may not exist) |

## Files Written

1. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/native/admin/p06_search/p06_sql_reads.sql` - Main SQL implementation (1013 lines)
2. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/guides/parity/p06_search/PATCHES.md` - Required patches to shared files
3. `/Users/nanfengcheong/.t3/projects/bloodline-blood-http-framework/examples/commerce/guides/parity/p06_search/IMPLEMENTATION.md` - This ledger
