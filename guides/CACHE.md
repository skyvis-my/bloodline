# Two-tier application cache

Enable `redis-cache` in your application and run `blood pkg fetch`. HTTP conditional reads are available in core. Use `response-cache` for automatic response tagging.

Choose [Redis L2](#shared-redis-l2) for cross-worker invalidation and single-flight loading. Choose the local cache below for isolated workers with no network dependency.

## Cache a business function

Define one typed lookup per function and reuse it after a successful mutation. Keep connection setup in the worker. The store prefix separates applications and schema versions. The function prefix separates operations within that store.

```blood
@derive(std.Json)
priv struct ProductLookup { tenant: str, sku: str }

priv fn product_name() -> bloodline.CacheFunction<ProductLookup> {
    bloodline.CacheFunction<ProductLookup> { prefix: "catalog.name.v1" }
}
```

After authorization, pass the same input to the cache and the business lookup. The closure runs only for the worker that owns the miss.

```blood
let input = ProductLookup { tenant: "shop7", sku: "42" }
let name = product_name().cached(mut names, input) { read_product_name(input) }?
```

Here `read_product_name` is your application function returning `Result<str, bloodline.RedisCacheError>`. Map failed reads to `.Err(.Load)`. After committing a rename, call `product_name().invalidate(mut names, input)?` from any worker. No key string needs to be repeated. Use `product_name().key(input)` with either store for explicit get, put or removal.

Keys use a length-framed function prefix and JSON arguments. Prefer a small fixed-field struct containing the tenant, identity and other inputs that affect the answer. Avoid unordered maps, secrets and entire request objects. Keys are visible in Redis and invalidation messages. Use the same prefix and key shape on all workers.

## Local L2

Keep one cache per owning service or worker. Bloodline uses Blood's native cache package for both tiers. Each instance lives in memory and starts empty after a restart. The optional HTTP cache extension controls response headers independently.

Run `blood pkg fetch` after updating the workspace. Inside a function with `needs { std.sys.Clock }` and `fails { bloodline.TieredCacheError }`, create the cache once and reuse it across calls.

```blood
let names = bloodline.TieredCache.new<str, str>(bloodline.TieredCacheConfig {
    l1_entries: 64, l2_entries: 1024,
    l1_ttl_ms: 2000, l2_ttl_ms: 30000,
})?
let name = names.get_or_load("tenant7:item42") { "Coffee" }
names.put("tenant7:item42", "Tea")
assert names.get("tenant7:item42") == .Some("Tea")
names.invalidate("tenant7:item42")
names.clear()
```

Use `bloodline.TieredCacheConfig {}` for 128 hot entries lasting 5 seconds and 4,096 warm entries lasting 60 seconds. Each limit must be positive and L1 must fit within L2 in both count and lifetime. Invalid sizes or time conversion overflow fail construction with `InvalidConfig`.

- Writes replace both copies. The two LRUs evict independently. An L1 hit skips L2, so a hot copy can survive L2 capacity eviction until the hot copy expires.
- An L2 hit repopulates L1 for the shorter of its configured lifetime and the remaining L2 lifetime. Reads never extend the original write deadline.
- A double miss invokes the loader. Errors propagate and the next call retries. There is no cross-worker invalidation, distributed storage or concurrent load coalescing.
- Inspect `names.stats().l1.hits`, `names.stats().l2.hits` and `names.stats().l2.misses` for hot hits, promotions and double misses. Expired entries are reclaimed lazily.
- Keys and values are cloned. Bound payload sizes separately and include tenant and authorization scope in keys. Authorize before reading. Invalidate after successful mutations.

## Choose the Redis read policy once

| Constructor | Hot read | Use when |
| --- | --- | --- |
| `RedisCache.connect` | Validates the version in Redis | A completed remote change must be visible on the next read |
| `RedisCache.connect_background` | Uses local memory while the subscription is acknowledged | A short delay after a remote change is acceptable |

For catalog data, construct a long-lived cache at worker startup. Provide `std.sys.Threads.Live` alongside `std.sys.Host` in the program root. Closing the cache stops and joins the listener. Function definitions, loaders and mutation calls stay the same in either mode.

```blood
let names = bloodline.RedisCache.connect_background<str>(
    bloodline.RedisCacheConfig { url: url.clone(), prefix: "catalog-v1" }
)?
defer names.close()
```

Each background cache owns a dedicated OS thread and a second RESP3 connection. The listener blocks on native Redis Pub/Sub frames with `next_push()`. There are no periodic Redis PINGs. The transport checks for local shutdown during timed OS waits. A 24-hour idle read timeout triggers a fresh subscription. Reuse the cache across lookups. The listener queues keys and the owner applies them before a read. A full queue discards the local cache. `local_hits()` counts reads served without a command. `local_entries()` reports resident entries before pending notifications are applied.

**Consistency.** Remote writes become visible after notification delivery. A detected disconnect disables local hits. Background reads trust a subscription for at most `listener_trust_ms` (default 1,000 ms) from the start of its last acknowledged marker. Once that interval elapses, the next read publishes a numbered marker. Until the matching acknowledgement arrives, reads validate with Redis. A delayed acknowledgement cannot extend the deadline or satisfy a newer request. An idle worker sends nothing. A busy worker normally sends one renewal per second. If the command connection also stalls, background mode defaults to two-second read and write timeouts unless the URL specifies nonzero timeouts. Command errors discard L1 and propagate a backend error. The worker flushes on the next read and uses Redis until the listener resubscribes. A reconnect flushes again. `sync_invalidations()?` publishes an ordered marker and waits for its acknowledgement during startup or an explicit synchronization request. Connection failures on the separate command client still require closing and reopening the cache.

All writers must publish on the same channel. A raw Redis change, eviction or a writer with `subscribe: false` can leave a cached value until its local deadline. Promotions cap their lifetime at the remaining Redis TTL. Use validated reads for immediate cross-worker visibility. Keep authorization independent of cached data.

### Design references for local reads

- [Redis client-side caching](https://redis.io/docs/latest/develop/reference/client-side-caching/) describes invalidation channels, server-side tracking and races between connections. Bloodline keeps application events because its namespace clear rotates one generation key.
- [Redis Pub/Sub](https://redis.io/docs/latest/develop/pubsub/) documents at-most-once delivery. [redis-py](https://redis.io/docs/latest/develop/clients/redis-py/connect/) flushes on connection loss and [Redisson](https://redisson.pro/docs/data-and-services/collections/) offers clear and replay policies. Bloodline clears on recovery.
- [HybridCache](https://learn.microsoft.com/en-us/aspnet/core/performance/caching/hybrid) documents the limits of cross-server memory invalidation. [Node Redis](https://redis.io/docs/latest/develop/clients/nodejs/connect/) configures client-side caching at connection setup. Bloodline keeps the read policy at that boundary.

## Shared Redis L2

Choose `RedisCache<V>` for shared data and coordinated loads across workers. Each worker owns one connection and a bounded local LRU. Use the same Redis database, prefix and JSON schema across workers. Keys are strings and values implement `std.Json + Clone`. Change the prefix when changing incompatible schemas.

For Redis alone, set `redis_only: true` with `connect`. This skips local storage and subscription while still publishing invalidations for peers. Background mode requires a subscription and an L1.

For a side-effect-free getter, optionally enable `adaptive: true` and check `should_bypass(key)` before calling `get_or_load`. When true, read the source directly without filling the cache. Always invalidate after a committed write, even during bypass. The policy tracks at most `l1_entries` keys. In a 250 ms window, at least four observed invalidations and at least as many invalidations as local reads trigger bypass for the next window. Tracking expires after 500 ms of inactivity. This is a per-worker heuristic. It adds bookkeeping and can reduce throughput on read-heavy keys. Generic loaders retain single-flight semantics.

`profile()` returns per-instance cumulative counts and elapsed nanoseconds. Subtract two snapshots to measure an interval. Script timings include argument construction and Redis round trips, local timings cover successful trusted L1 lookups, and renewal measures marker publication. Loader time excludes direct bypass reads. These are operation timings and exclude time waiting to acquire the application's cache mutex.

Run `blood pkg fetch`. In a function providing `std.sys.Host` and propagating `bloodline.RedisCacheError`, pass the Redis URL from application configuration. Keep credentials out of source and logs.

```blood
let names = bloodline.RedisCache.connect<str>(bloodline.RedisCacheConfig {
    url: url.clone(), prefix: "catalog-v1",
    l1_entries: 128, l1_ttl_ms: 5000, l2_ttl_ms: 60000,
    lease_ms: 10000, wait_ms: 12000, poll_ms: 25,
})?
defer names.close()
let name = names.get_or_load("tenant7:item42") { .Ok("Coffee") }?
names.put("tenant7:item42", "Tea")?
names.invalidate("tenant7:item42")?
```

Only `url` and `prefix` are required. By default `subscribe: true` uses RESP3 and requires permission to SUBSCRIBE and PUBLISH. Set `subscribe: false` for version checks alone on a restricted server or RESP2. This disables both publication and subscription for that worker. The example shows the defaults. All limits must be positive, L1 lifetime cannot exceed L2 lifetime, and the polling interval cannot exceed the wait budget. Configure Redis memory limits separately. Use a stable prefix per cache because each prefix keeps one generation key.

- **Cross-worker invalidation.** Successful writes, fills, deletes and clears publish within the Redis script. In validated mode each worker subscribes on its existing connection to a channel scoped by database and store prefix. It drains queued notifications on Redis operations, ignores its own writes and evicts affected L1 keys. A clear or push queue overflow flushes L1. Idle workers can call `names.sync_invalidations()?` at a scheduled boundary to process messages without a lookup. `names.local_entries()` reports resident entries without polling.
- **Validated reads.** Each read validates the local version in Redis. An unchanged hit saves payload transfer and JSON decoding but still costs one round trip. A completed put, invalidate or clear takes effect on the next read across workers. Clear rotates the prefix generation in constant time. Old values and leases expire on their original deadlines.
- **Single-flight.** A miss atomically rechecks the value and claims a per-key lease. Other workers poll until a value appears, they acquire the lease, or the wait budget expires. Return `.Err(.Load)` on loader failure to release the lease immediately. The wait budget covers contention, excluding the loader and any blocking network overrun.
- **Recovery.** Set the lease above normal load duration. A crashed worker stops blocking others when the lease expires. Expiry, Redis eviction or invalidation can permit overlapping work, so use idempotent loaders. A displaced owner receives `Superseded` and cannot overwrite a newer result. On `Backend`, close and reconnect before retrying. Validated mode propagates Redis failures.
- **Deployment.** Use a standalone Redis primary with scripting enabled. Before upgrading, allow SCRIPT LOAD and EVALSHA, plus GET, SET, HGET, HSET, DEL, PEXPIRE and PUBLISH. Keep EVAL available to older workers during rollout. Each connection loads the script at startup. Only NOSCRIPT triggers one reload and one retry. Timeouts and ambiguous failures are never replayed. Cluster routing and replica reads are outside this implementation. Blood's TLS implementation is pre-alpha and unaudited.

Run `sh tests/runtime/redis_cache.sh` with Blood, redis-cli and redis-server installed. It starts an isolated loopback server without persistence, exercises multiple processes and removes the temporary instance on exit.

## Upstream regression cases

The [local tests](../extensions/redis-cache/tiered_cache_tests.blood) and [Redis worker](../extensions/redis-cache/example/main.in) exercise these scenarios using Bloodline's API. Links pin the upstream test revisions. Related behaviors share a fixture. Bloodline reports `Superseded` to a displaced loader even where an upstream library returns the old result to its original caller.

| Upstream test | Suite | Regression covered |
| --- | --- | --- |
| [Caffeine](https://github.com/ben-manes/caffeine/blob/07f8f46dc0eb3dcf05c90aec953bf006ae0bad04/caffeine/src/test/java/com/github/benmanes/caffeine/cache/CacheTest.java#L915) | Local | Invalidating an absent key leaves the live key and removal counts unchanged. |
| [Ehcache](https://github.com/ehcache/ehcache3/blob/030e0ead3965e7179755c7447c9a2096233dcdcb/ehcache-impl/src/test/java/org/ehcache/impl/internal/store/tiering/TieredStoreTest.java#L98) | Local | A hot hit skips L2. A double miss records exactly one miss per tier. |
| [cachetools](https://github.com/tkem/cachetools/blob/e1d6511a04d61a819c61691965b5bbdc7511418c/tests/test_lru.py#L40) | Local | An overwrite updates recency before the next capacity eviction. |
| [Moka](https://github.com/moka-rs/moka/blob/661777ee0d7aeffc8b05c019fa1c558457f01ef6/src/sync/cache.rs#L5340) | Local | Lazy expiry triggers a reload and the replacement expires too. |
| [Ristretto](https://github.com/dgraph-io/ristretto/blob/a56a38ebeec716a0da3d20a46b417ca2ab7c81f4/cache_test.go#L554) | Local | Reinsertion after expiry gets a fresh lifetime and a warm hit bypasses the loader. |
| [Cacheable](https://github.com/jaredwray/cacheable/blob/2b918700e951fbb4fe7539a42968c799dad69723/packages/cacheable/test/shared-secondary.test.ts#L154) | Redis · basic | The existing two-client TTL case covers a reader whose configured lifetime exceeds the writer’s. |
| [FusionCache](https://github.com/ZiggyCreatures/FusionCache/blob/76dff0e4b226091c2afca0567b4aa88fcce46284/tests/ZiggyCreatures.FusionCache.Tests/FusionHybridCacheTests/HybridL1L2Tests.cs#L331) | Redis · basic | A mismatched JSON type surfaces a codec failure and preserves the stored value. |
| [node-lru-cache](https://github.com/isaacs/node-lru-cache/blob/0bfa1566b2b6720b7e02049f1a8d7b56de849725/test/fetch-replacement.test.ts#L7) | Redis · put | A direct write supersedes an in-flight fill. |
| [HybridCache](https://github.com/dotnet/extensions/blob/69efda2f99b0b085b1c9581a638cf03d577bc386/test/Libraries/Microsoft.Extensions.Caching.Hybrid.Tests/StampedeTests.cs#L82) | Redis · replace | An obsolete owner finishing cannot remove the next owner’s lease. |
| [cache-manager](https://github.com/jaredwray/cacheable/blob/2b918700e951fbb4fe7539a42968c799dad69723/packages/cache-manager/test/wrap.test.ts#L454) | Redis · replace | After deletion, a replacement load supplies the new value to a follower while the old result is fenced. |

## Design references

These ten libraries were selected for relevant APIs across ecosystems. The list is qualitative and makes no popularity or throughput ranking.

| Library | Design lesson |
| --- | --- |
| [HybridCache](https://learn.microsoft.com/en-us/aspnet/core/performance/caching/hybrid) | Check both stores before invoking a factory. |
| [FusionCache](https://github.com/ZiggyCreatures/FusionCache) | Document where coordination and failure recovery stop. |
| [Cacheable](https://cacheable.org/docs/cacheable/) | Refill the primary from the secondary with bounded freshness. |
| [cache-manager](https://cacheable.org/docs/cache-manager/) | Offer a single loading operation over multiple stores. |
| [Ehcache](https://www.ehcache.org/documentation/3.11/tiering.html) | Make tier capacities explicit and validate their ordering. |
| [Caffeine](https://github.com/ben-manes/caffeine/wiki/Population) | Keep manual writes and lazy population available together. |
| [Moka](https://docs.rs/moka/latest/moka/sync/struct.Cache.html) | Distinguish write lifetime from idle expiry. |
| [cachetools](https://cachetools.readthedocs.io/en/latest/) | Test TTL boundaries with a controllable monotonic clock. |
| [node-lru-cache](https://github.com/isaacs/node-lru-cache) | Bound count even when entries expire. |
| [Ristretto](https://github.com/dgraph-io/ristretto) | Distinguish entry count from memory cost when sizing caches. |

Run `blood test bloodline/extension_redis_cache_tiered_cache_tests.blood` for deterministic examples.
