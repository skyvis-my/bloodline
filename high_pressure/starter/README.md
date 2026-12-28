# Bloodline with Borm

Use Blood 0.0.25 and Borm. Fetch packages with `blood pkg fetch`, then run `blood test hp` and `blood build hp.main --release -o server`. The project includes local snapshots of Bloodline and the Borm packages pinned in `borm.rev`. No credentials or database are needed for these steps.

Run `bloodline-cli routes`, `bloodline-cli openapi` and `bloodline-cli policy check` from this directory to inspect the registered application. Only health is public.

## Extending the application

Use Borm for all persistence. Create typed queries with `bf_select` or `bf_mutations`, then pass them to `bloodline_borm.read` or `bloodline_borm.insert`. Execute the resulting statement through the scope supplied by `bf_transactions.transaction`. For reviewed database routines, bind values with `bf_expressions.bind` and use `bloodline_borm.routine`. The runtime owns the driver and pool. Reuse the supplied scope when composing operations in one transaction.

In the project example, implement `verify` to return the authorized tenant. Use `ProjectStore.title` for reads. Extend the typed projection and filters in `hp/project_store.blood` when adding fields. Preserve the tenant predicate and use bound values for filters.

## Critical commands

Critical generates a separate package. Run `blood test critical` for its HTTP, admission, transaction and delivery tests. The `hp` consumer wires the server and owns two hooks in `hp/main.blood`.

1. Implement `identify` with authenticated claims. Return `.Denied` for missing or invalid credentials and `.Unavailable` for an identity provider outage. The default denies access. Never derive a tenant or principal from unverified headers. Cookie authentication is disabled.
2. Implement `permit` for the exact principal, action and project ID. Check both membership and resource access. Grant `.Submit` and `.Status` independently. Each retry checks the current policy. The default grants neither action. Keep the hooks free of network and database effects. The example supports decisions over verified claims, with no built-in directory or live ACL lookup.

A principal has a tenant of 1–96 bytes and a subject of 1–150 bytes. Use ASCII letters, digits or `.:_@~-`. The subject must be stable and unique within the tenant. For a federated tenant, return `critical.federated(tenant, issuerAlias, subject)` from `identify` for every principal. Map verified issuers to stable, distinct aliases. The encoded subject must fit 150 bytes. Never mix raw and federated subjects in one tenant. Preserve existing receipt identities or explicitly migrate them.

`critical/registry.blood` checks the complete locked mount. `critical/archive.blood` implements the approved versioned change. The application receives no transaction handle. For a new operation extend the reviewed registry, scoped Borm mapping, contract and independent tests together. The current mapping supports the bodyless project archive only.

The sample archives an existing unarchived project. With a verifier installed, send the following two requests as the same authorized caller. Both have empty bodies.

```http
POST /projects/p1/archive HTTP/1.1
Host: localhost
Idempotency-Key: example-001
If-Match: "1"

GET /projects/p1/status HTTP/1.1
Host: localhost
Idempotency-Key: example-001
If-Match: "1"
```

The key and project ID each allow 1–128 ASCII letters, digits, dots, hyphens or underscores. Supply one strong quoted decimal version from 1 through 9223372036854775806. Use opaque random keys without personal information. The receipt, audit record and outbox persist the identifiers and expected version. They omit credentials, raw headers and request bodies.

| Response | Meaning |
|---|---|
| 200 applied | The change and its evidence committed together. |
| 200 replayed | A matching receipt already exists or confirmed an ambiguous commit. |
| 200 confirmed | The status read found the matching receipt. |
| 403 | The caller lacks permission. |
| 409 | This key identifies a different resource or expected version in the same scope. |
| 412 | The project was missing, archived or at another version. The reservation rolls back. |
| 413 or 422 | Remove the body or correct the identifiers and headers. |
| 429 | The verified caller quota is exhausted. |
| 503 unavailable | The provider, capacity or execution budget prevented completion. |
| 500 | Internal failure. No driver details are returned. |
| 503 outcome_unknown | Read status with the original identity, resource, key and version. A missing receipt cannot prove rollback. |

### Capacity and recovery

The smaller of HTTP workers and pool size bounds concurrent admitted requests. Critical requires at least two of each, a pool size up to 64 and a pool wait of 1–500 ms. Submissions and anonymous probes together leave one admission slot for command status. This reservation applies after HTTP dispatch. It cannot reserve a network worker. The two-second cooperative budget cannot interrupt a blocked driver call. Configure external deadlines separately.

All workers in a process share bounded one-minute ledgers keyed by tenant and principal. Submissions cost three of 60 units and status checks cost one of 120. Each lane tracks at most 4,096 callers and 1,024 tenants per window. A tenant may spend five principal budgets per lane. Anonymous probes share a separate 600-request budget per minute. Replicas have independent limits.

The default `critical.Silent` observer discards telemetry. Replace it with a `critical.Observer` to count requests by registered operation ID and response status. Keep the observer nonblocking. It runs before admission permits are released.

### Optional delivery

Apply all three migrations through Borm. Only a separate worker should provide `critical.Destination`, a Borm session and transaction services, then call `critical.deliver_one(max_attempts)` with a limit of 1–100. Supply synchronized epoch milliseconds. Implement `publish(event, timeout_ms)` with the supplied deadline and return true only on destination acknowledgement. The dispatcher reserves one second of the remaining lease for acknowledgement and declines publication on clock regression or insufficient time. Poll with bounded idle backoff. The HTTP server never starts this worker.

A claim commits before publication. Generation counts attempts and fences late acknowledgements. After 30 seconds a failed or abandoned claim becomes eligible for recovery. Exhausted events are quarantined on the next eligible scan. Deduplicate by event ID even after successful publication. Keep the destination stable across retries. A worker losing a lease must not mark the event delivered. Monitor quarantine and reconcile older rows with null event IDs manually before allowing publication.

Retain receipts throughout the client retry window. Restrict access to audit and receipt identifiers. Do not log raw headers or publish the request key. A new command accepting additional inputs requires versioned comparison covering every semantic field.

## Running locally

Critical startup requires the migration owner’s version 3 record from `03_capabilities.sql`. Missing, unreadable or incompatible evidence prevents the listener from starting. The app does not run migrations. Apply the complete sequence in order and verify grants before switching traffic. Older deployments must review compatibility before rollout.

Use a fresh development database. Review `borm migrate --directory sql --dry-run` and apply with `borm migrate --directory sql` using the migration owner's `BORM_DB_URL`. Set `HP_DATABASE_URL` separately for a restricted application login. Grant schema usage and read access to hp.projects. Critical also needs SELECT on hp.capabilities, UPDATE on projects, SELECT and INSERT on receipts, and INSERT on audit and outbox. Reserve outbox delivery updates for the dispatcher. Project setup and identity provisioning belong to the application.

Run `./server` with synthetic data. Health is public on loopback. Critical probes readable project and receipt columns before serving. This does not validate write grants or a running dispatcher.

## Process limits

Each HTTP worker has its own Borm transaction state. All workers borrow the same PostgreSQL pool. Invalid settings fail startup.

| Variable | Default | Accepted values |
|---|---:|---|
| HP_HTTP_WORKERS | 4 | 1–63 |
| HP_POOL_SIZE | 10 | 1–1024 live PostgreSQL connections per process |
| HP_POOL_WAIT_MS | 250 | 0–60000 milliseconds per checkout. Zero refuses immediately when full |
| HP_PORT | 18526 | 1–65535 on loopback |

Size the connection budget across replicas, background workers and maintenance sessions. Leave headroom for administration. A checkout timeout bounds one pool wait. It does not limit SQL execution, row-lock waits or total request time. Configure those deadlines separately.

A Critical POST with an ambiguous database error makes one fresh receipt lookup. When the pool stays full, the two checkouts can each consume the configured wait. HTTP 503 with outcome_unknown requires a status check using the same actor, resource, If-Match and Idempotency-Key. Do not generate a new key or assume rollback.

## Optional Redis cache for High Pressure

The High Pressure project starter enables caching when you set `HP_REDIS_URL`. Omit it to use the Borm store without caching. Set `HP_CACHE_PREFIX` to a unique application and environment name (default `hp.projects`). Plain Borm and Critical commands are unaffected.

```sh
export HP_REDIS_URL=redis://127.0.0.1:6379/0
export HP_CACHE_PREFIX=inventory.dev
```

With Redis configured, `HP_CACHE_MODE` accepts `tiered` (default), `redis` (Redis only), or `adaptive` (two tiers with direct PostgreSQL reads for frequently invalidated titles). Unknown modes fail startup. Adaptive mode still invalidates after every committed write. Benchmark your own read and write mix before enabling it.

Each HTTP worker owns a Redis command connection. Tiered and adaptive workers also own a RESP3 push subscription and one listener thread. Allow SCRIPT LOAD, EVALSHA, PUBLISH, SUBSCRIBE and the script's data commands. A configured cache must connect at startup. The listener uses no periodic Redis PINGs. Local hits are eventually consistent, with a five-second L1 TTL and a sixty-second Redis TTL. PostgreSQL remains the source of truth.

If invalidation supersedes a project title load, the worker retries once through single-flight. If that attempt is also superseded, it reads the store directly once and leaves the cache untouched. This bounds the operation to three store reads. Other errors propagate immediately. The policy applies only to the read-only project lookup. Writes and arbitrary cache loaders are never replayed automatically.

Only successful titles are cached. The key includes the verified tenant and project ID. After a committed change, use `project_title_key().invalidate(mut cache, Lookup { tenant, id })?` with the same database and prefix. Raw SQL writes cannot publish invalidations automatically. Keep authorization checks ahead of the cache.
