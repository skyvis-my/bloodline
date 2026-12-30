# Multi-tenant PostgreSQL projects

Create a new service with Blood 0.0.26 and a matching Borm checkout that
includes `bin/repository`. Run these commands from the Bloodline checkout.

```sh
export BORM_ROOT=/path/to/borm
./bloodline-cli new projects --with multi-tenant
cd projects
blood pkg fetch --frozen
../bloodline-cli extensions list
../bloodline-cli policy check
blood test hp
```

The extension includes Borm. The older `--with-borm --tenant` command creates
the same workspace. Core and ordinary Borm apps keep their existing behavior.

## Follow a project lookup

1. **API** · `GET /projects/1` returns 403 until you implement `verify` in
   `hp/main.blood`. Authenticate the caller, verify workspace membership and
   permission to read projects, then construct the identity from trusted
   records. Only the project ID comes from the route.
2. **Borm** · The adapter pins one transaction, installs the tenant and actor
   for that transaction and limits the repository to the projects table.
   `hp/handler.blood` calls `Projects.find(id)`. A project belonging only to
   another tenant returns 404.
3. **PostgreSQL** · The generated migration keys projects by tenant and ID,
   forces row security and checks row ownership on reads and writes. Apply
   it as a migration owner. Give the API a separate non-owner role with schema
   usage and SELECT on projects, without superuser or BYPASSRLS privileges.
   See the [connection and model guide](../borm/context/project.md).

## Verify isolation

From the Bloodline checkout, `sh extensions/borm/verify.sh --multi-tenant`
creates a temporary PostgreSQL cluster and tests a fresh workspace. Set
`PG_BIN` to the PostgreSQL binary directory if needed.

For your generated service, set `HP_TEST_DATABASE_URL` to a disposable TCP
PostgreSQL admin URI and run `bloodline-cli test isolation` in the service
directory. The runner creates and removes a database and role. It verifies
write policies with temporary grants, rolls them back, then exercises guarded
requests with fixture identities on a single pooled connection. The fixture
identities are confined to tests. `blood test hp` alone skips the live checks.

## Existing services

Enabling or disabling this extension changes the schema and authorization
boundary. The CLI refuses an in-place toggle. Generate a separate reference
workspace and review a migration for your application. Establish verified
ownership for existing rows, update keys and references, and apply policies
before serving traffic. Review each new table and test with the restricted
runtime role. Keep admin credentials separate from `HP_DATABASE_URL`.
