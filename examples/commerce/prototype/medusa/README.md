# Medusa 2.25.6 database models

Run the live comparison from the repository root with Blood 0.0.27, PostgreSQL 18 or 19 (including `pg_trgm` and `unaccent`), Node 22 or 24 and npm. The [storefront prerequisites](../../README.md#run-the-storefront) also apply. Use a non-root account and two free local ports.

```sh
sh examples/commerce/run.sh models
```

The command creates a disposable PostgreSQL cluster and performs three checks.

1. It installs [schema.sql](schema.sql) into the storefront database and runs the real Medusa CLI's `db:migrate` in another database. [reference.sh](reference.sh) compares PostgreSQL's full public schema dumps, including columns, defaults, types, keys, constraints, indexes, sequences and text search configuration. Ownership and grants are local to each runtime. The comparison removes the random psql guard and normalizes the ULID default generated at migration time for `workflow_execution.run_id`. A difference fails the command.
2. The [Blood HTTP trial](../checks/study.blood) exercises the storefront. [Native SQL checks](../../native/checks/) and [schema checks](checks/) verify the public records, including their links, quantities, decimal amounts, rollback, tenant isolation and runtime privileges. The structural check expects 151 tables, 1,505 columns, 614 indexes and four enum types. Counts alone cannot establish equivalence.
3. [read.sh](read.sh) restores only `public` into a third database. [Medusa's own services](../../upstream/models.cjs) read those records and follow the order's cart and payment links. Medusa must compute the delivered order total as USD 25.68 from USD 24.00 merchandise, a USD 2.40 discount, USD 1.08 tax and USD 3.00 shipping. After the USD 5.68 refund the captured balance is USD 20.00.

## Scope

The [native adapter](../../native/storage.blood) writes to these public tables directly. The comparison runs before installing the private functions because dependencies on public row types change dump ordering. The HTTP suite checks the runtime schema again after checkout and removes the two fault injection triggers before checking for extra storage or triggers.

The schema snapshot supplies definitions for a fresh database. It contains no migration history or production data. Matching the public schema does not establish API compatibility across every Medusa module. The service check covers the records selected by the script, with the application and Critical schemas excluded from the restored database.
