# Critical extension pack

Create a standalone command service with `bloodline-cli new shop --with critical`.
Use `--with-archive` or `--crud` for the other command profiles. The default
profile supports state changes. See the [starter runbook](../borm/starter/README.md).

For an existing standard API starter, run `bloodline-cli extensions enable critical`,
then `blood pkg fetch` and `blood check`. This installs Borm, receipts and
weighted quota, adds the command package and stages [migrations](migrations/)
under `sql/`. It leaves routes, authorization, and database changes to the application.
Set `BORM_ROOT` to a local checkout containing the [pinned revision](../borm/borm.rev).

The [command coordinator](starter/commands/atomic.in) owns durable receipt claims
and settlement in the business transaction. Use the receipts module for separate
HTTP operations. Wrapping a Critical command with another receipt claim would
create two independent records of the same operation.

## Commerce runtime

The [runtime package](runtime/package.blood) provides PostgreSQL command receipts, tenant scoping,
retry decisions and recovery. The application owns authorization, migrations and
transaction boundaries. See the [commerce integration](../../examples/commerce/guides/CRITICAL.md)
for the required database behavior.

Stage the [runtime directory](runtime/) as the `critical` workspace member alongside the Borm
transaction, select and mutation packages. The [commerce runner](../../examples/commerce/run.sh)
shows the layout. Run `sh examples/commerce/run.sh blood test critical` from
the repository root to test the package.

The [Borm starter](../borm/new.sh) copies the portable core and key validation
into standalone projects. It renders [Decision](runtime/decision.blood) with the
`//%crud ` lines enabled only for CRUD projects, where `ProjectView` exists.
The starter uses its own Borm coordinator and excludes the direct PostgreSQL adapter.
