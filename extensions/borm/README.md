# Borm for Core and Critical

[Headless commerce example](../../high_pressure/commerce/README.md) · [Medusa feature comparison and benchmark](../../high_pressure/commerce/compare.md)

[Enforcement criteria C7–C14](design/CRITICAL_NEXT.md) · [Ten-framework comparison](design/CRITICAL_RESEARCH.md)

[Baseline implementation C1–C6](design/CRITICAL_IMPLEMENTATION.md)

[Implementation plan and release gates](design/PLAN.md) · [Generated project guide](starter/README.md) · [Transaction coordinator](../critical/starter/commands/atomic.in)

Core starts with HTTP alone. The Borm-backed starters use the external Borm packages pinned in [borm.rev](borm.rev). This directory contains Bloodline’s adapter, starter templates and verification tools. Add Borm for a PostgreSQL project lookup and use `--with-cache` to include Redis support and database preflight. Choose Critical for guarded versioned commands. These are experimental local starters for synthetic data.

## Borm repository starters

Run `./bloodline-cli new shop --with-borm` for PostgreSQL. Append `--tenant`
for tenant isolation. Both starters deny requests until you implement the
verifier. Git fetches Borm v0.3.0 and the generator checks the pinned commit.
See the [starter guide](context/project.md) for prerequisites and verification.

## Generate an application

Run one of these commands from the Bloodline checkout. Each requires a fresh destination.

```sh
./bloodline-cli new hello --template minimal
./bloodline-cli new inventory --with borm --db postgres
./bloodline-cli new sky --with borm --with-cache --db postgres
./bloodline-cli new commands --with critical --db postgres
./bloodline-cli --dry-run new preview --with critical
```

The PostgreSQL starters use Blood 0.0.26. Run `blood pkg fetch` in the generated project. The manifests use [Borm v0.3.0](https://github.com/skyvis-my/borm/releases/tag/v0.3.0) and the lockfile pins its package hashes. Only Bloodline and its runtime adapter are copied locally. No Borm checkout is required.

For migrations, run `sh extensions/borm/fetch-cli.sh /tmp/borm-cli` from the framework root with a fresh destination. The script checks the release against [borm.rev](borm.rev) and builds the CLI. Run `/tmp/borm-cli/bin/borm` from your generated project. To upgrade, change both manifests, refresh the plain and Redis lockfiles, update the CLI tag and revision together, and run `sh extensions/borm/verify.sh --starters`.

Follow the generated README to provision roles and review migrations. Keep BORM_DB_URL for migration ownership separate from HP_DATABASE_URL for the application. The generated server listens on 127.0.0.1:18526. Health is public and protected requests are denied until the application supplies a verifier.

## Persistence boundary

Application code uses Borm builders and transaction scopes. The local [bloodline_borm runtime](runtime/queries.blood) adapts the pinned Borm packages to Bloodline. Its [driver](runtime/driver.blood) owns URL parsing, pool configuration and the implementation of Borm’s underlying `sql.Db` interface. Only this adapter imports `pg` and `sql.pg`. Each HTTP worker receives a Borm session and fresh transaction state over the shared pool.

The current adapter targets PostgreSQL. Database grants and migrations remain specific to that backend. Adding another backend would require equivalent transaction and concurrency guarantees.

## Critical execution

Generate the [guarded project resource](design/CRITICAL_IMPLEMENTATION.md#c31c40-implementation) with `bloodline-cli new app --with critical --crud`. Inside the generated app, `bloodline-cli critical check` emits the enforcement inventory as JSON without opening a database connection.

By default, `--with critical` installs health, a versioned state write and its receipt lookup. Set `archived` to true or false to archive or restore a project. The generated Critical package omits the legacy archive handlers, CRUD mappings and their tests. Existing scripts can keep `--state-only`. To regenerate the previous route set, add `--with-archive`. The [C23–C30 guide](design/CRITICAL_IMPLEMENTATION.md#c23c30-implementation) covers optional fleet quotas, deadlines, worker lifecycle and CI.

The [C15–C22 guide](design/CRITICAL_IMPLEMENTATION.md#c15c22-implementation) shows how to select complete command pairs. Archive preserves the original bodyless contract. The state pair accepts one boolean, projects successful results into closed JSON and checks stored permissions under a Borm transaction lock. Apply all generated migrations before starting a new Critical server.

The [command adapter](../critical/starter/commands/command.in) verifies the request shape and accepts only a server-authorized actor. The [transaction coordinator](../critical/starter/commands/atomic.in) reserves the scoped key, executes the scoped change and persists audit and outbox records through [Borm builders](../critical/starter/commands/records.in). A conflicting reservation reads the receipt without repeating the change. Failed writes roll back and uncertain outcomes trigger a fresh read.

The [project archive example](../critical/starter/commands/archive.in) uses Borm’s version increment and guards the update by tenant, resource and current state. The optional [registry](../critical/starter/policy/registry.in) binds each action to its method and path. [Admission](../critical/starter/admission.in) shares capacity and quota across workers. The opt-in [delivery worker](../critical/starter/delivery/delivery.in) publishes a restricted event after commit. The [starter guide](starter/README.md#critical-commands) covers permissions, request examples and response semantics.

## Verification

Run `sh extensions/borm/verify.sh --borm` or `sh extensions/borm/verify.sh` with Blood, Git and the pinned Borm checkout. Both generate all optional starters, check and lint them, run in-process tests, build release servers and compare OpenAPI, route inventories and authorization policies. The Critical tests use a recorder under Borm to check query order, rollback and recovery without a database.

Use `sh extensions/borm/verify.sh --starters` for optional database integration. The [financial reference application](finance/README.md) has its own schema and drills. Its historical qualification results do not apply to the new command starter.

## Optional Redis caching

The Borm starter generated with `--with-cache` enables Redis caching when you set `HP_REDIS_URL`. Omit it to use the Borm store without caching. Set `HP_CACHE_PREFIX` to a unique application and environment name (default `hp.projects`). Plain Borm and Critical commands are unaffected.

```sh
export HP_REDIS_URL=redis://127.0.0.1:6379/0
export HP_CACHE_PREFIX=inventory.dev
```

With Redis configured, `HP_CACHE_MODE` accepts `tiered` (default), `redis` (Redis only), or `adaptive` (two tiers with direct PostgreSQL reads for frequently invalidated titles). Unknown modes fail startup. Adaptive mode still invalidates after every committed write. Benchmark your own read and write mix before enabling it.

Each HTTP worker owns a Redis command connection. Tiered and adaptive workers also own a RESP3 push subscription and one listener thread. Allow SCRIPT LOAD, EVALSHA, PUBLISH, SUBSCRIBE and the script's data commands. A configured cache must connect at startup. The listener uses no periodic Redis PINGs. Local hits are eventually consistent, with a five-second L1 TTL and a sixty-second Redis TTL. PostgreSQL remains the source of truth.

If invalidation supersedes a project title load, the worker retries once through single-flight. If that attempt is also superseded, it reads the store directly once and leaves the cache untouched. This bounds the operation to three store reads. Other errors propagate immediately. The policy applies only to the read-only project lookup. Writes and arbitrary cache loaders are never replayed automatically.

Only successful titles are cached. The key includes the verified tenant and project ID. After a committed change, use `project_title_key().invalidate(mut cache, Lookup { tenant, id })?` with the same database and prefix. Raw SQL writes cannot publish invalidations automatically. Keep authorization checks ahead of the cache.

Run `sh extensions/borm/cache_bench/verify_cache.sh` to generate the starter, exercise the cached service with a fixture store and disposable Redis, and build the release server.
