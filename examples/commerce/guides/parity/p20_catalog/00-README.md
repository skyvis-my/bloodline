# P20 Catalog: Lane Parity Position

**114 upstream declarations** across 11 Medusa 2.25.6 integration spec files
(collections, product categories, tags, types, variants, options, option
translations).

**102 COVERED now** (existing native SQL already wired into HTTP dispatch):
admin/store CRUD for collections, categories, tags, types; store variants with
channel scoping, calculated pricing and inventory; option create/update/delete/
value-mutation with ranks; tree navigation, rank management, published-product
filtering, hidden-category stripping, tenant isolation and auth denial.

**10 COVERED pending patch application** (SQL functions exist in p20_catalog/,
dispatch wiring documented in PATCHES.md):
- 4 admin option reads need route 516-517 rewired (Patch 1)
- 5 store option reads need option_list/option_get rewired (Patch 2)
- 1 option update validation (global-to-exclusive refusal) needs call-site
  change (Patch 4)

**2 PARTIAL** (locale-aware option translation): SQL resolution functions exist
in p20_sql_policy.sql but the request dispatcher must extract the
`x-medusa-locale` header into the body JSON before SQL dispatch. No existing
header-to-body mechanism in 90_request.sql.

**0 MISSING.**

**Distance to full parity**: Apply 4 patches in PATCHES.md (two dispatch
rewires, one study.blood wiring, one call-site change), then add header-to-body
extraction for `x-medusa-locale` in the request dispatcher. That closes the
remaining 12 declarations (10 pending + 2 partial).
