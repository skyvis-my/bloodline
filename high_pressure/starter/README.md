# Bloodline with Borm

Use Blood 0.0.25 and Borm. Fetch packages with `blood pkg fetch`, then run `blood test hp` and `blood build hp.main --release -o server`. The project includes local snapshots of Bloodline and the Borm packages pinned in `borm.rev`. No credentials or database are needed for these steps.

Run `bloodline-cli routes`, `bloodline-cli openapi` and `bloodline-cli policy check` from this directory to inspect the registered application. Only health is public.

## Extending the application

Use Borm for all persistence. Create typed queries with `bf_select` or `bf_mutations`, then pass them to `bloodline_borm.read` or `bloodline_borm.insert`. Execute the resulting statement through the scope supplied by `bf_transactions.transaction`. For reviewed database routines, bind values with `bf_expressions.bind` and use `bloodline_borm.routine`. The runtime owns the driver and pool. Reuse the supplied scope when composing operations in one transaction.

In the project example, implement `verify` to return the authorized tenant. Use `ProjectStore.title` for reads. Extend the typed projection and filters in `hp/project_store.blood` when adding fields. Preserve the tenant predicate and use bound values for filters.

## Optional Redis cache for High Pressure

The High Pressure project starter enables caching when you set `HP_REDIS_URL`. Omit it to use the Borm store without caching. Set `HP_CACHE_PREFIX` to a unique application and environment name (default `hp.projects`). Plain Borm is unaffected.

```sh
export HP_REDIS_URL=redis://127.0.0.1:6379/0
export HP_CACHE_PREFIX=inventory.dev
```

With Redis configured, `HP_CACHE_MODE` accepts `tiered` (default), `redis` (Redis only), or `adaptive` (two tiers with direct PostgreSQL reads for frequently invalidated titles). Unknown modes fail startup. Adaptive mode still invalidates after every committed write. Benchmark your own read and write mix before enabling it.

Each HTTP worker owns a Redis command connection. Tiered and adaptive workers also own a RESP3 push subscription and one listener thread. Allow SCRIPT LOAD, EVALSHA, PUBLISH, SUBSCRIBE and the script's data commands. A configured cache must connect at startup. The listener uses no periodic Redis PINGs. Local hits are eventually consistent, with a five-second L1 TTL and a sixty-second Redis TTL. PostgreSQL remains the source of truth.

If invalidation supersedes a project title load, the worker retries once through single-flight. If that attempt is also superseded, it reads the store directly once and leaves the cache untouched. This bounds the operation to three store reads. Other errors propagate immediately. The policy applies only to the read-only project lookup. Writes and arbitrary cache loaders are never replayed automatically.

Only successful titles are cached. The key includes the verified tenant and project ID. After a committed change, use `project_title_key().invalidate(mut cache, Lookup { tenant, id })?` with the same database and prefix. Raw SQL writes cannot publish invalidations automatically. Keep authorization checks ahead of the cache.
