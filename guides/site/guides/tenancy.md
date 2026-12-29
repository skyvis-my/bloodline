# Verify a tenant-scoped project lookup

The Borm starter reads one project title from PostgreSQL. Use two tenants with the same project ID so a missing tenant predicate or cache prefix becomes observable.

## Generate and inspect

Set `BORM_ROOT` to a local Bloodflow Git checkout that contains the pinned commit. From the Bloodline root run the following.

```sh
git -C "$BORM_ROOT" cat-file -e "$(cat extensions/borm/borm.rev)^{commit}"
cli="$PWD/bloodline-cli"
"$cli" new ../inventory --with borm --with-cache --db postgres
cd ../inventory
blood pkg fetch
blood test hp
"$cli" routes
blood build hp.main --release -o server
```

Use the CLI from the generated project to inspect the routes, OpenAPI and exposure policy with `routes`, `openapi` and `policy check`. Expect public `GET /health` and guarded `GET /projects/{id}`. The generated query test verifies parameter binding even for embedded quotes. It cannot demonstrate that database grants or cross-worker invalidation work.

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

The [schema](../../../extensions/borm/starter/projects.sql) uses a composite primary key. Give the server role schema usage and read access to projects. Run `./server` with HP_DATABASE_URL set to that role, without migration credentials or HP_REDIS_URL. Check `curl -i http://127.0.0.1:18526/health`.

## Connect the identity provider

The generated `verify` denies by default. Confirm a request without credentials gets 403. In `hp/main.blood` map authenticated membership to `Member.tenant`. Reject a missing or ambiguous membership. Use the provider’s test sign-in to obtain separate callers. The example defines no universal authentication header.

Follow `prepare` into `ProjectStore.title`. The [Borm query](../../../extensions/borm/starter/projects/project_store.in) binds tenant first and project ID second. Preserve both filters when adding fields.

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

## Verified results

On 29 December 2026 (Malaysia time), the generated Borm application served all four cases above against a disposable PostgreSQL database. The test used synthetic authenticated members and a restricted database login. It ran the matrix once without Redis, then twice with Redis enabled to exercise repeated reads.

| Request | PostgreSQL only | Redis enabled, both passes |
|---|---|---|
| harbour reads p1 | 200 · Pier repair | 200 · Pier repair |
| valley reads p1 | 200 · Bridge repair | 200 · Bridge repair |
| harbour reads p2 | 404 | 404 |
| valley reads p2 | 200 · Road survey | 200 · Road survey |

The shared ID returned each tenant’s own title. The missing row stayed hidden even after the other tenant fetched it. The default application also returned 403 before the test verifier was installed.

### What the cache tests covered

Seven tests passed in the generated package with the [Redis fixtures](../../../extensions/borm/starter/projects/project_cache_test.in) installed. Separate Redis clients exercised remote invalidation, one retry after a superseded read and a direct store read after a second invalidation. Those tests used a fixture store. The HTTP exercise above used PostgreSQL. Neither measured propagation time across deployed replicas.

From the framework checkout, run the suites separately with PostgreSQL tools, Redis, Blood 0.0.25 and the pinned Bloodflow checkout available.

```sh
sh extensions/borm/verify.sh --starters
sh extensions/borm/cache_bench/verify_cache.sh
```

The first command checks migrations, startup, health and default denial. The second exercises the Redis fixtures. To repeat the authenticated HTTP matrix, follow the setup and membership steps above.
