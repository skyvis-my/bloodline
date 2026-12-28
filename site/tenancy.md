# Verify a tenant-scoped project lookup

The Enterprise starter reads one project title from PostgreSQL. Use two tenants with the same project ID so a missing tenant predicate or cache prefix becomes observable.

## Generate and inspect

Set `BORM_ROOT` to a local Bloodflow Git checkout that contains the pinned commit. From the Bloodline root run the following.

```sh
git -C "$BORM_ROOT" cat-file -e "$(cat high_pressure/borm.rev)^{commit}"
cli="$PWD/bloodline-cli"
"$cli" new ../inventory --profile high-pressure --db postgres
cd ../inventory
blood pkg fetch
blood test hp
"$cli" routes
blood build hp.main --release -o server
```

Expect public `GET /health` and guarded `GET /projects/{id}`. The generated query test verifies parameter binding even for embedded quotes. It cannot demonstrate that database grants or cross-worker invalidation work.

## Prepare two tenants

Use an empty disposable PostgreSQL database. Follow the [database runbook](https://skyvis-my.github.io/bloodline/starter.html) for the migration owner and restricted application role. This profile generates `sql/01_projects.sql`. Review and apply just this project’s migrations with the pinned Borm CLI and owner connection.

```sh
borm migrate --directory sql --dry-run
borm migrate --directory sql
```

As the fixture owner, load these synthetic rows once after migration.

```sql
INSERT INTO hp.projects (tenant, id, title) VALUES
  ('harbour', 'p1', 'Pier repair'),
  ('valley',  'p1', 'Bridge repair'),
  ('valley',  'p2', 'Road survey');
```

The [schema](../high_pressure/starter/projects.sql) uses a composite primary key. Give the server role schema usage and read access to projects. Run `./server` with HP_DATABASE_URL set to that role, without migration credentials or HP_REDIS_URL. Check `curl -i http://127.0.0.1:18526/health`.

## Connect the identity provider

The generated `verify` denies by default. Confirm a request without credentials gets 403. In `hp/main.blood` map authenticated membership to `Member.tenant`. Reject a missing or ambiguous membership. Use the provider’s test sign-in to obtain separate callers. The example defines no universal authentication header.

Follow `prepare` into `ProjectStore.title`. The [Borm query](../high_pressure/starter/project_store.in) binds tenant first and project ID second. Preserve both filters when adding fields.

| Verified membership | Request | Expected response |
|---|---|---|
| harbour | GET /projects/p1 | 200, Pier repair |
| valley | GET /projects/p1 | 200, Bridge repair |
| harbour | GET /projects/p2 | 404 |
| valley | GET /projects/p2 | 200, Road survey |

## Repeat with a warm cache

Set HP_REDIS_URL and a unique HP_CACHE_PREFIX for the test environment. Restart the server. Alternate callers for p1 across workers, then repeat the missing p2 case. A warm cache must preserve every result above.

Change the harbour title through a write path that invalidates the same tenant and project key after commit. Check another worker and confirm the valley title is unchanged. A direct SQL update cannot publish the invalidation. Allow for the [documented consistency window](https://skyvis-my.github.io/bloodline/cache.html) when measuring propagation.

## Budget connections

Three replicas with HP_POOL_SIZE set to 10 can consume 30 PostgreSQL connections before background workers and migrations. Reserve administrative headroom. Test checkout exhaustion separately from a slow query. A pool wait limit cannot interrupt SQL execution. See [troubleshooting](diagnose.md) for 503 responses.
