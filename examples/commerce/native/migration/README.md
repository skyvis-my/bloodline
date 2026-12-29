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
for ddl in native/sql/*.sql native/admin/*/*.sql native/grants.sql native/worker/*.sql native/payments/*.sql; do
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

Verify representative products, tenant visibility, customer addresses, carts, historical orders and related financial records against the frozen source through the native API before admitting new traffic. Reconcile warehouse inventory and any external provider ledger independently of the database totals. After acceptance, remove the restored staging schema from the **target** to restore the usual native schema footprint. Keep the secured backup and migration audit. On a freshly initialized, verified target, the only expected cascading dependents are the staging schema objects installed by `market.sql`.

```sh
psql -X "$TARGET_DSN" -v ON_ERROR_STOP=1 -c 'DROP SCHEMA market CASCADE'
psql -X "$TARGET_DSN" -v ON_ERROR_STOP=1 -f native/checks/storage.sql
```

Before new target writes, rollback is a return to the frozen legacy database and disposal of the isolated target. After writes on the target, a rollback needs a separate decision about reconciling those writes. Keep historical legacy requests and idempotency keys out of the new runtime. The migration does not import Critical replay state or replay historical notifications. Cutover must use fresh sessions and requests and keep legacy retries blocked.

## Data coverage

| Legacy data | Import behavior |
| --- | --- |
| Products | Copies base USD prices and default inventory balances into Medusa rows with tenant-specific stock locations and the native default variant convention. |
| Taxonomy | Copies category hierarchies, collections, tags, types and product links. Medusa's global unique indexes can reject duplicate handles or labels. |
| Customers | Preserves account and guest profiles, contact addresses, default flags, groups and memberships. A legacy address with inconsistent name fields uses the displayed legacy name. |
| Carts | Preserves IDs, tenant, owner, lines, contact details and completion. Open quotes are cleared and their versions advanced so checkout requires a fresh quote. |
| Orders | Uses historical item titles and unit prices, validates the quote, and creates order lines, summary, charge and cart links. Whole-order shipped, delivered and canceled states require matching outbox timestamps. Display numbers are assigned in historical order. If the placement date was never recorded, the import timestamp is used. |
| Payments | Copies USD offline/system collections, sessions, full captures and matched refunds. Payment metadata records cart versions and the ledger is reconciled in cents; provider data, partial captures, manually requested collections and unsupported states are rejected. |
| History | Source outbox, audit, event history and generated search change rows remain in the secured legacy archive. The import checks built-in legacy registry definitions and records all source table counts. |

Populated tables outside those mappings and archival classifications block the import. This includes configured variants, external providers, advanced pricing and shipping, scoped stores and API keys, custom inventory locations and holds, returns, order edits, drafts, workflow state and staff credentials. The SQL also rejects unsupported shapes within mapped tables, such as variant-based order lines, non-USD orders and channel-scoped carts. Resolve or explicitly extend the appropriate mapping before migrating such a source. This is a bounded migration for the commerce example.

## Verify on disposable PostgreSQL

From the repository root run `sh examples/commerce/native/migration/verify.sh`. It provisions legacy and native databases in a local socket-only cluster. It checks repeatable rehearsals, a successful import, rejection of a second apply, unsupported data and identity conflicts, then injects a late refund-write error to prove rollback of the order, payment and sequence writes. It checks the imported data and verifies reads through the native SQL request dispatcher under the runtime role.
