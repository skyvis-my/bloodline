# Import an existing legacy market snapshot

The import writes the supported legacy data to a fresh Medusa PostgreSQL database with the native commerce SQL installed. A rehearsal runs the same writes, checks and reconciliation as an apply, then rolls back. A successful apply records the source counts, reconciliation and ID mappings in the private `commerce_import` schema. Only one apply can commit per target.

## Prepare a frozen source and an isolated target

1. Drain the legacy queues while their workers are still running. Fence all legacy clients, jobs and workers before the source check, and keep them fenced through acceptance. Keep the full source backup in access-controlled storage. It contains customer data, legacy command receipt history and other data needed for rollback. Only restore dumps from the trusted source.
2. Create a new database with PostgreSQL 18 or 19 and the `pg_trgm` and `unaccent` extensions available. Use an owner distinct from `shop` and `shop_worker`. Provision those runtime roles before installing the native SQL. Keep all target clients and workers stopped until acceptance.
3. From `examples/commerce`, use owner connections for `LEGACY_DSN` and `TARGET_DSN`. Set `BACKUP_DIR` to a protected, existing directory and use distinct source and target databases.

```sh
umask 077
psql -X "$LEGACY_DSN" -f native/migration/source-check.sql
pg_dump --format=custom --file="$BACKUP_DIR/legacy.backup" "$LEGACY_DSN"
pg_dump --schema=market --no-owner --no-acl --file="$BACKUP_DIR/market.sql" "$LEGACY_DSN"

psql -X "$TARGET_DSN" -1 -v ON_ERROR_STOP=1 -f prototype/medusa/schema.sql
for ddl in native/sql/*.sql native/admin/*/*.sql native/grants.sql native/worker/*.sql native/payments/*.sql native/workflow/store.sql native/workflow/compensate.sql; do
    psql -X "$TARGET_DSN" -v ON_ERROR_STOP=1 -f "$ddl" || exit 1
done
psql -X "$TARGET_DSN" -1 -v ON_ERROR_STOP=1 -f "$BACKUP_DIR/market.sql"
```

The target installer includes a small set of native reference and demo rows inside the SQL files. Skip `native/seed.sql`. The preflight and database constraints reject conflicts with rows already present. Use a clean target for a fresh attempt and resolve business identity conflicts before cutover.

## Rehearse, apply and verify

```sh
psql -X "$TARGET_DSN" -v source_fenced=true -v apply=false -f native/migration/import.sql
psql -X "$TARGET_DSN" -v source_fenced=true -v apply=true -f native/migration/import.sql
psql -X "$TARGET_DSN" -c 'TABLE commerce_import.run'
```

Proceed to apply only after a successful rehearsal and review of all reconciliation totals. `source_fenced=true` attests that the source check passed, the dump came from that frozen source and legacy clients and workers are fenced. The source check rejects every unfinished or quarantined task. It reports historical receipts and work to retain in the source archive.

For each historical order line with a configured variant, establish which stock the checkout used. Placed orders with retained warehouse holds use those recorded allocations. For every other configured line, prepare a reviewed `requirements.csv` from purchase-time records. List every original component as `warehouse` with its units per ordered item, or document a `counter` purchase using the line's product ID and one unit per ordered item. Current inventory links may have changed or been removed. If the original stock source or component requirements cannot be established, resolve the evidence gap before cutover. Legacy checkout routes lines without a configured variant through the product counter for inventory-managed products.

```csv
tenant,order_id,line_id,inventory_source,inventory_item_id,units_per_item,evidence_ref
demo,cart_11111111111111111111111111111111,item_order,warehouse,miso,1.5,checkout-assembly:demo
```

For shipped, delivered or canceled warehouse lines, prepare a reviewed `allocations.csv` with one row per legacy tenant, order, completed cart line and stock level. Provide the originally allocated units, including fractional quantities. Use an opaque `evidence_ref` in each CSV that identifies the retained record in your archive. The importer checks the tenant, order status, line, stock level and component, and reconciles the allocation quantities against the reviewed purchase-time requirements. The files document your review of the archive records, which remain under your control.

```csv
tenant,order_id,line_id,stock_level_id,quantity,evidence_ref
demo,cart_11111111111111111111111111111111,item_order,shelf-miso,1,warehouse-ledger:demo-east
demo,cart_11111111111111111111111111111111,item_order,west-miso,0.5,warehouse-ledger:demo-west
```

Run the following from `examples/commerce`. The temporary evidence tables live in the same psql session as the import. Load only the files needed for your snapshot. After reviewing the rehearsal, repeat the command with `apply=true` and the same evidence. The import retains the reviewed requirements and validated allocations with their references in the private `commerce_import.inventory_requirements` and `commerce_import.warehouse_allocations` tables.

```sh
psql -X "$TARGET_DSN" -v ON_ERROR_STOP=1 -v source_fenced=true -v apply=false \
    -f native/migration/inventory-evidence.sql \
    -c "\\copy pg_temp.migration_inventory_requirements FROM 'requirements.csv' WITH (FORMAT csv, HEADER MATCH)" \
    -c "\\copy pg_temp.migration_inventory_evidence FROM 'allocations.csv' WITH (FORMAT csv, HEADER MATCH)" \
    -f native/migration/import.sql
```

Verify representative products, tenant visibility, customer addresses, carts, historical orders and related financial records against the frozen source through the native API before admitting new traffic. Reconcile warehouse inventory and any external provider ledger independently of the database totals. When an item has both product counter stock and available warehouse stock, the importer requires `-v inventory_disjoint=true` for rehearsal and apply. Set it after confirming the two balances represent different physical units. The import checks each counter and shelf separately. A product with 22 counter units and four additional shelf units retains both levels. Unscoped native checkout can draw from all 26 units, while a legacy product-counter line could draw only from the 22 counter units. After acceptance, remove the restored staging schema from the **target** to restore the usual native schema footprint. Keep the secured backup and migration audit. On a freshly initialized, verified target, the only expected cascading dependents are the staging schema objects installed by `market.sql`.

```sh
psql -X "$TARGET_DSN" -v ON_ERROR_STOP=1 -c 'DROP SCHEMA market CASCADE'
psql -X "$TARGET_DSN" -v ON_ERROR_STOP=1 -f native/checks/storage.sql
```

Before new target writes, rollback is a return to the frozen legacy database and disposal of the isolated target. After writes on the target, a rollback needs a separate decision about reconciling those writes. Keep historical legacy requests and idempotency keys out of the new runtime. The migration does not import Critical replay state or replay historical notifications. Cutover must use fresh sessions and requests and keep legacy retries blocked.

## Data coverage

| Legacy data | Import behavior |
| --- | --- |
| Products and variants | Copies base USD prices and product counter stock using the native default variant convention. Configured variants retain titles, SKUs, option choices, backorder flags, inventory-component links and supplemental prices. A variant without an explicit component uses its product's inventory item at one unit per sale. The Admin API retains legacy variant handles. Storefront IDs use the native IDs recorded in `commerce_import.id_map`. |
| Warehouse inventory | Preserves named stock locations, addresses, metadata, and fractional available and incoming balances for product-backed inventory items. Placed-order warehouse holds must account for the entire reserved balance at each level. Native order snapshots record the held units as already consumed, preserving available stock and restoring the original units to their warehouse if the order is canceled. Warehouse and counter stock remain in distinct native levels. Native checkout can allocate across both. |
| Sale pricing | Copies USD sale lists, date bounds, customer group eligibility and non-overlapping quantity tiers without regional rules. Supplemental variant prices are available to the Admin catalog. Simple coupon rules preserve their rate in basis points, minimum payable amount, cap and active state. Advanced promotion or campaign definitions require a separate migration. |
| Taxonomy | Copies category hierarchies, collections, tags, types and product links. Medusa's global unique indexes can reject duplicate handles or labels. |
| Customers | Preserves account and guest profiles, contact addresses, default flags, groups and memberships. A legacy address with inconsistent name fields uses the displayed legacy name. |
| Carts | Preserves IDs, tenant, owner, lines, contact details and completion. Open quotes are cleared and their versions advanced so checkout requires a fresh quote. |
| Orders | Preserves historical item titles, variant subtitles, unit prices and line metadata after checking each order line against its completed cart. Configured variant lines use the current legacy SKU because the order snapshot did not record it. Preserves exact recorded line savings and prorates residual order-level savings over the remaining line values for native adjustments. Historical configured lines use the original warehouse allocations or product-counter consumption according to the inventory evidence above. Whole-order shipped, delivered and canceled states require matching outbox timestamps. Display numbers are assigned in historical order. If the placement date was never recorded, the import timestamp is used. |
| Payments | Copies USD offline/system collections, sessions, full captures and matched refunds. Payment metadata records cart versions and the ledger is reconciled in cents; provider data, partial captures, manually requested collections and unsupported states are rejected. |
| History | Source outbox, audit, event history and generated search change rows remain in the secured legacy archive. The import checks built-in legacy registry definitions and records all source table counts. |

Populated tables outside those mappings and archival classifications block the import. Examples include explicit option definitions and links, manual reservations, external providers, regional and product-level pricing, advanced shipping, scoped stores and API keys, returns, order edits, drafts, workflow state and staff credentials. The SQL also rejects warehouse backorder balances, unreconciled reserves, warehouse IDs that collide with checkout locations, non-USD orders, channel-scoped carts and invalid or incomplete historical allocations. Resolve these cases or extend their mappings before cutover.

## Verify on disposable PostgreSQL

From the repository root run `sh examples/commerce/native/migration/verify.sh`. It provisions legacy and native databases in a local socket-only cluster. Set `COMMERCE_IMPORT_PGPORT` to choose a socket port other than 5432. The verifier checks repeatable rehearsals, a successful import, duplicate apply, unsupported data and identity conflicts. It injects a late refund-write error to check rollback across catalog, inventory, orders, payment and the display sequence. It verifies a delivered variant's original split allocations after removal of its catalog inventory link, a placed order's cancellation against the original warehouse, historical discounts, missing or mismatched evidence, and native component allocation. It also requotes an imported cart against the sale tier through the native dispatcher.
