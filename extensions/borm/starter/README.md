# Bloodline with Borm

Use Blood 0.0.27 and Borm. Fetch packages with `blood pkg fetch`, then run `blood test hp` and `blood build hp.main --release -o server`. Bloodline is included locally. Blood fetches the Borm v0.3.0 packages from GitHub using `package.lock`. Use the matching migration CLI built by `sh extensions/borm/fetch-cli.sh /tmp/borm-cli` from the Bloodline checkout. Add `/tmp/borm-cli/bin` to PATH. No credentials or database are needed for these steps.

Run `bloodline-cli routes`, `bloodline-cli openapi` and `bloodline-cli policy check` from this directory to inspect the registered application. Only health is public.

Startup settings in `hp/settings.blood` use Bloodline `EnvConfig`. Set `HP_DATABASE_URL` to a `postgres://` or `postgresql://` URL with a host. The server validates settings before opening the pool. Redis settings apply only to a cached starter with HP_REDIS_URL set. An empty value does not select the default.

The generated `hp/main.blood` supplies `tls.Disabled` and `crypto.Unaudited` for local development. The crypto layer supports PostgreSQL SCRAM authentication. For production, supply vetted providers and configure PostgreSQL and Redis to require and verify TLS.

## Extending the application

Use Borm for all persistence. Create typed queries with `bf_select` or `bf_mutations`, then pass them to `bloodline_borm.read` or `bloodline_borm.insert`. Execute the resulting statement through the scope supplied by `bf_transactions.transaction`. For reviewed database routines, bind values with `bf_expressions.bind` and use `bloodline_borm.routine`. The runtime owns the driver and pool. Reuse the supplied scope when composing operations in one transaction.

In the project example, implement `verify` to authenticate the caller, check
membership, and construct `bloodline_borm.VerifiedIdentity.from_verified` from
the verified actor, workspace, and tenant IDs. Return that identity in
`Member`. The guarded backend creates a local span and sets `X-Request-Id`.
It derives the tenant passed to `ProjectStore.title` from the verified context.
Extend the typed projection and bound filters in `hp/project_store.blood`
when adding fields.

The optional `bloodline_borm.RequestContext` also carries a caller-supplied
local monotonic deadline in nanoseconds. Check it with `expired_at` before
starting work. Pass a deadline from the application's request budget when
one is configured. For jobs, receipts, or private caches, use the verified
identity's `job_key`, `idempotency_key`, or `cache_key` with a stable operation
name and local key. These keys include actor, workspace, and tenant. The
same intent can reuse its key across requests. Keep authorization ahead of
cache access and recheck it before executing work that needs current grants.

## Running locally

Review `borm migrate --directory sql --dry-run` before applying the project migration with the migration owner's `BORM_DB_URL`. Set `HP_DATABASE_URL` separately for an application login with schema usage and read access to `hp.projects`. Run `./server` with synthetic data. Health is public on loopback.

## Process limits

Each HTTP worker has its own Borm transaction state. All workers borrow the same PostgreSQL pool. Invalid settings fail startup.

| Variable | Default | Accepted values |
|---|---:|---|
| HP_HTTP_WORKERS | 4 | 1–63 |
| HP_POOL_SIZE | 10 | 1–1024 live PostgreSQL connections per process |
| HP_POOL_WAIT_MS | 250 | 0–60000 milliseconds per checkout. Zero refuses immediately when full |
| HP_PORT | 18526 | 1–65535 on loopback |

Size the connection budget across replicas, background workers and maintenance sessions. Leave headroom for administration. A checkout timeout bounds one pool wait. It does not limit SQL execution, row-lock waits or total request time. Configure those deadlines separately.

## Optional Redis caching

The Borm starter generated with `--with-cache` enables Redis caching when you set `HP_REDIS_URL`. Omit it to use the Borm store without caching. Set `HP_CACHE_PREFIX` to a unique application and environment name (default `hp.projects`). Plain Borm and Critical commands are unaffected.

```sh
export HP_REDIS_URL=redis://127.0.0.1:6379/0
export HP_CACHE_PREFIX=inventory.dev
```

A `rediss://` URL fails closed with the generated TLS layer.

With Redis configured, `HP_CACHE_MODE` accepts `tiered` (default), `redis` (Redis only), or `adaptive` (two tiers with direct PostgreSQL reads for frequently invalidated titles). Unknown modes fail startup. Adaptive mode still invalidates after every committed write. Benchmark your own read and write mix before enabling it.

Each HTTP worker owns a Redis command connection. Tiered and adaptive workers also own a RESP3 push subscription and one listener thread. Allow SCRIPT LOAD, EVALSHA, PUBLISH, SUBSCRIBE and the script's data commands. A configured cache must connect at startup. The listener uses no periodic Redis PINGs. Local hits are eventually consistent, with a five-second L1 TTL and a sixty-second Redis TTL. PostgreSQL remains the source of truth.

If invalidation supersedes a project title load, the worker retries once through single-flight. If that attempt is also superseded, it reads the store directly once and leaves the cache untouched. This bounds the operation to three store reads. Other errors propagate immediately. The policy applies only to the read-only project lookup. Writes and arbitrary cache loaders are never replayed automatically.

Only successful titles are cached. The key includes the verified tenant and project ID. After a committed change, use `project_title_key().invalidate(mut cache, Lookup { tenant, id })?` with the same database and prefix. Raw SQL writes cannot publish invalidations automatically. Keep authorization checks ahead of the cache.

## Generate typed queries and writes

The starter includes the Borm v0.3.0 facade. Put public `@derive(sql.Row)`
models in `hp/models.blood`. With the matching checkout launcher on PATH,
run `borm codegen hp/models.blood` and commit the generated file. Verify it
with `borm codegen hp/models.blood --check` and `blood check`. Reuse the
application's existing `bloodline_borm.Session(pool)`. Generated patch and
delete methods filter by key alone. Keep tenant restrictions explicit.
See the [model guide](https://github.com/skyvis-my/borm/blob/v0.3.0/apps/cli/README.md#generate-typed-table-handles).
