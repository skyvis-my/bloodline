# P06 Search Engine - Parity Position

The [SQL prototype](prototype/) is retained for parity research. Historical paths under `native/admin/p06_search/` refer to these files. The application and migration rehearsal use the shared Medusa store and leave this prototype uninstalled.

Medusa 2.25.6 search, index admin, ingestion, hydration, fallback and RBAC.
68 declarations across 7 spec files.

**Current: 13 COVERED, 45 PARTIAL, 10 MISSING.**

COVERED: auth denial (A13/B2/B8/F6), strict validation (A12/B4/B5), sync strategies
(H2-H5), unknown-index 404 (B6/B7). All exercised by existing ops_search/ops_index.

PARTIAL blockers: (1) 9 duplicate Blood function names across three check files prevent
compilation; (2) 41 SQL functions authored in p06_sql_*.sql but not wired into route
dispatch (PATCHES.md documents 7 ordered patches); (3) admin search returns flat shape
not Medusa {results:[{entity,data,count,offset,limit}]}; (4) store search lacks sales
channel scoping, published-only filter, facets, Medusa response envelope.

MISSING: event-driven ingestion (D1-D3), hydration layer (E1-E3), prefix-match
semantics (A3), migration workflow (B11), sync/reset metadata transitions (H6/H7).

Distance to full parity: resolve duplicate names, apply PATCHES.md 0-5, add event
subscribers and hydration checks. RBAC checks (G1-G9) need role-based test identities.
