---
name: bloodline-enterprise
description: Build and verify Bloodline Enterprise services using the High Pressure PostgreSQL profile, Borm tenant-scoped queries, pool sizing and optional Redis caching.
---

# Bloodline Enterprise

Use the High Pressure starter for a tenant-scoped project lookup with a shared PostgreSQL pool. Enterprise is the guide name. The CLI profile is `high-pressure`. Use synthetic data in this experimental starter.

## Generate and verify

Use Blood 0.0.25 from the Bloodline checkout. Set `BORM_ROOT` to a Git checkout of Bloodflow containing the pinned commit. For existing services compare the generated project's pin and schema before changing either.

```sh
git -C "$BORM_ROOT" cat-file -e "$(cat high_pressure/borm.rev)^{commit}"
./bloodline-cli new sky --profile high-pressure --db postgres
cd sky
blood pkg fetch
blood test hp
blood build hp.main --release -o server
../bloodline-cli routes
../bloodline-cli openapi
../bloodline-cli policy check
```

## Connect PostgreSQL

Follow the [starter runbook](https://skyvis-my.github.io/bloodline/starter.html) for migrations and grants. Keep migration ownership in BORM_DB_URL and use the restricted HP_DATABASE_URL at runtime. Start the server and check health on loopback port 18526. Only health should be public.

Implement `verify` using authenticated claims. In `hp/project_store.blood`, preserve both tenant and project predicates, bind inputs and reuse the Borm transaction scope. Test two tenants with the same project ID and different titles. Verify a denied request performs no lookup.

## Check capacity and consistency

Budget HP_POOL_SIZE across all replicas plus maintenance connections. Test pool exhaustion and recovery. HP_POOL_WAIT_MS bounds checkout alone. Set separate SQL and request deadlines.

Start without Redis. If enabling HP_REDIS_URL, isolate HP_CACHE_PREFIX by environment. Authorize before lookup, key by verified tenant and ID, and invalidate after commit. Repeat the tenant test with warm caches and check cross-worker invalidation. See the [cache guide](https://skyvis-my.github.io/bloodline/cache.html). Report which checks used live services.

Use [Critical](https://skyvis-my.github.io/bloodline/critical.html) when a retry must recover a committed command.
