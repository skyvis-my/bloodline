# Borm for Core and Critical

[Headless commerce example](commerce/README.md) · [Medusa feature comparison and benchmark](commerce/compare.md)

[Enforcement criteria C7–C14](design/CRITICAL_NEXT.md) · [Ten-framework comparison](design/CRITICAL_RESEARCH.md)

[Baseline implementation C1–C6](design/CRITICAL_IMPLEMENTATION.md)

[PostgreSQL workload budgets](WORKLOADS.md) · [Implementation plan and release gates](design/PLAN.md) · [Generated project guide](starter/README.md) · [Transaction coordinator](../critical/service/commands/atomic.in)

Core starts with HTTP alone. The [store manifest](store/package.blood) pins the Borm libraries. [borm.rev](borm.rev) pins the migration CLI separately. This directory contains Bloodline’s adapter, starter templates and verification tools. Add Borm for a PostgreSQL project lookup and use `--with-cache` to include Redis support and database preflight. See the [Critical example](../../examples/critical/README.md) for guarded versioned commands with synthetic data.

## Build a stateful business API

```sh
bloodline-cli new office --with borm
cd office
blood pkg fetch --frozen
bloodline-cli add entity stock units:i64 frozen:bool label:str
bloodline-cli add slice warehouse/stock
bloodline-cli add command warehouse/stock reserve
bloodline-cli explain warehouse/stock
bloodline-cli verify warehouse/stock
```

Follow the [operation guide](../operations/README.md#make-a-decision-stateful) to connect the decision and provision the database. Use `Stock.bind(ctx, plan)` as the entry point for the generated model. The store owns query construction and transactions. The [driver](runtime/driver.blood) owns PostgreSQL connections. Use `--starter borm` specifically for the project lookup example.

[Multi-tenant extension](../multi-tenant/README.md) · [Request adapter](context/README.md)

The optional [Borm source checkout](../../borm) is a Git submodule. Run
`git submodule update --init borm` from the Bloodline root
to initialize it for repository generation. The HTTP library, store dependencies
and migration CLI do not require this checkout.

For a self-contained local Borm project lookup starter, run
`bloodline-cli new DEST --with-borm`. Use `bloodline-cli new DEST --with multi-tenant`
for tenant integration and isolation checks. The generated app includes its Borm sources, a default-
deny `Projects` service and its typed model and SQL migration. See the
[generated project guide](context/project.md) for `BORM_ROOT` discovery,
inspection commands and the opt-in `HP_TEST_DATABASE_URL` test.

## Generate an application

Run one of these commands from the Bloodline checkout. Each requires a fresh destination.

```sh
./bloodline-cli new hello --starter minimal
./bloodline-cli new inventory --starter borm --db postgres
./bloodline-cli new sky --starter borm --with-cache --db postgres
```

The PostgreSQL starters use Blood 0.0.29. Run `blood pkg fetch` in the generated project. The manifests use [Borm v0.3.0](https://github.com/skyvis-my/borm/releases/tag/v0.3.0) and the lockfile pins its package hashes. Only Bloodline and its runtime adapter are copied locally. No Borm checkout is required.

For migrations, run `sh extensions/borm/fetch-cli.sh /tmp/borm-cli` from the framework root with a fresh destination. The script checks the release against [borm.rev](borm.rev) and builds the CLI. Run `/tmp/borm-cli/bin/borm` from your generated project. To upgrade, change both manifests, refresh the plain and Redis lockfiles, update the CLI tag and revision together, and run `sh extensions/borm/verify.sh --starters`.

Follow the generated README to provision roles and review migrations. Keep BORM_DB_URL for migration ownership separate from HP_DATABASE_URL for the application. The generated server listens on 127.0.0.1:18526. Health is public and protected requests are denied until the application supplies a verifier.

## Persistence boundary

Application code uses Borm builders and transaction scopes. The local [bloodline_borm runtime](runtime/queries.blood) adapts the pinned Borm packages to Bloodline. Its [driver](runtime/driver.blood) owns URL parsing, pool configuration and the implementation of Borm’s underlying `sql.Db` interface. Each HTTP worker receives a Borm session and fresh transaction state over the shared pool.

The standalone Critical runtime, commerce, auth and banking use the [Borm transaction adapter](session/driver.blood) for Borm's PostgreSQL-specific operations. It keeps a linear lease for each attempt, takes bound statements and delegates transaction control, batches, versioned writes and retry classification to `bf_pg_tx`. The two driver modules own the driver imports. Application packages depend on Borm. See the [Critical migration notes](../critical/README.md#upgrade-an-existing-caller).

The current adapter targets PostgreSQL. Database grants and migrations remain specific to that backend. Adding another backend would require equivalent transaction and concurrency guarantees.

## Critical execution

Run `sh examples/critical/setup.sh ../commands` from the checkout for the [Critical example](../../examples/critical/README.md). It has a health route, a versioned state write and a receipt lookup. Add `archive` for the bodyless archive pair or `crud` for the guarded resource. Inside the example, `bloodline-cli critical check` prints the enforcement inventory without opening a database connection.

The [C15–C22 guide](design/CRITICAL_IMPLEMENTATION.md#c15c22-implementation) shows how to select complete command pairs. Archive preserves the original bodyless contract. The state pair accepts one boolean, projects successful results into closed JSON and checks stored permissions under a Borm transaction lock. Apply all generated migrations before starting a new Critical server.

The [command adapter](../critical/service/commands/command.in) verifies the request shape and accepts only a server-authorized actor. The [transaction coordinator](../critical/service/commands/atomic.in) reserves the scoped key, executes the scoped change and persists audit and outbox records through [Borm builders](../critical/service/commands/records.in). A conflicting reservation reads the receipt without repeating the change. Failed writes roll back and uncertain outcomes trigger a fresh read.

The [project archive example](../critical/service/commands/archive.in) uses Borm’s version increment and guards the update by tenant, resource and current state. The optional [registry](../critical/service/policy/registry.in) binds each action to its method and path. [Admission](../critical/service/admission.in) shares capacity and quota across workers. The opt-in [delivery worker](../critical/service/delivery/delivery.in) publishes a restricted event after commit. The [example guide](../../examples/critical/README.md#critical-commands) covers permissions, request examples and response semantics.

## Verification

Run `sh extensions/borm/verify.sh --borm` or `sh extensions/borm/verify.sh` with Blood, Git and the pinned Borm checkout. Both prepare the Borm starters and Critical example, check and lint them, run in-process tests, build release servers and compare OpenAPI, route inventories and authorization policies. The Critical tests use a recorder under Borm to check query order, rollback and recovery without a database.

Use `sh extensions/borm/verify.sh --starters` for optional database integration. The [financial reference application](finance/README.md) has its own schema and drills. Its historical qualification results do not apply to the command example.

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
