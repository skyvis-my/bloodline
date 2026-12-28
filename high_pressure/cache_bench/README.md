# High Pressure project lookup benchmark

From the repository root, run `python3 high_pressure/cache_bench/run.py bin/cache-trial-01` with a fresh output path. Requires the High Pressure starter prerequisites, Python 3, wrk, curl, redis-server, redis-cli and PostgreSQL tools. Set PG_BIN to override the default Homebrew PostgreSQL 18 directory.

The runner generates a disposable High Pressure app and changes the verifier only in that copy to use the starter's fixed harbour test member. It builds one release executable, creates an isolated PostgreSQL cluster and a SELECT-only runtime login, and starts a loopback Redis server without persistence. The same GET /projects/{id} endpoint runs with HP_REDIS_URL absent or configured. Each cached run has a fresh namespace. The server restarts between trials. The database and Redis process stay up across trials.

Four wrk threads maintain 128 connections to four HTTP workers with a PostgreSQL pool size of ten. Each load thread cycles through 64 or 1,024 identifiers with a staggered start. The smaller set fits the default 128-entry per-worker L1. The larger set exercises Redis L2. Each trial warms up for two seconds and measures for six seconds. Three trials per combination alternate the order of the modes. Each measured response must be HTTP 200 with the synthetic title. The runner rejects socket errors, timeouts and wrong responses.

The CSV includes response percentiles in microseconds and the change in Redis EVAL calls across the measurement. EVAL counts include cache fills and can include requests in flight at the measurement boundary. They are not exact miss counts. Raw wrk files include a final RESULT line containing requests, duration in microseconds, p50, p95, p99, invalid responses and socket errors.

This is a warm, read-only, closed-loop workload on one shared machine. It excludes real authentication, writes, cross-host networking, cold-start latency and sustained operation past the 60-second Redis TTL. The two-tier measurement includes both L1 and L2. The benchmark does not isolate Redis from local caching.

## Recorded run on 2026-12-29

Apple M4 Pro, PostgreSQL 18.7, Redis 8.12.2, wrk 4.2.0. See [trial data](results/results.csv) and the adjacent raw logs. Each metric below is the median of three trial values. All 4,940,783 measured responses passed the checks.

| Keys | Backend | Requests/s | p50 ms | p95 ms | p99 ms |
|---:|---|---:|---:|---:|---:|
| 64 | PostgreSQL | 17,102 | 6.938 | 25.813 | 60.985 |
| 64 | L1 + Redis | 163,456 | 0.626 | 2.983 | 24.884 |
| 1,024 | PostgreSQL | 22,384 | 4.956 | 12.771 | 20.996 |
| 1,024 | L1 + Redis | 63,303 | 1.590 | 5.176 | 14.873 |

Throughput increased 9.56× for the hot set and 2.83× for the larger set. Redis EVAL calls per 100 completed requests averaged 0.023 and 94.47 respectively. Tail latency varied widely on the shared host, especially the small cached workload (p99 from 1.75 to 29.71 ms). Use the figures for local comparison only.

## Sustained reads, writes and invalidations

Run `python3 -B high_pressure/cache_bench/run.py bin/mixed-trial-01 --mixed` from the checkout. Use a new output directory. The default is 75 measured seconds per combination after a three-second mixed warmup. Set MIX_SECONDS for shorter smoke tests. The runner applies [benchmark-only changes](mixed.py) to a temporary generated application. The starter and its default verifier remain unchanged.

The [load script](mixed.lua) draws uniformly from 64 project IDs with 10% or 30% POST requests and the remainder GET. Four threads maintain 128 connections. Each POST increments a PostgreSQL row's numeric title in a transaction, then calls the normal typed invalidation method when caching is enabled. The response acknowledges the version only after the operation completes. GET uses the generated project service. Both modes use the same binary, four HTTP workers and a pool of ten database connections. Run order is PostgreSQL then cached at 10% writes, reversed at 30%. Each run starts a fresh server and cache namespace against the same database.

Goodput counts successful numeric responses only. HTTP 503, other unexpected responses and socket errors are separate columns. Latencies combine both methods and include unsuccessful HTTP responses. Redis EVAL counts include fills, invalidations and probes. One EVAL is not necessarily one cache miss. The harness never retries a failed write because the transaction may already have committed.

A separate writer increments project 65 and immediately issues four sequential GETs on separate persistent connections after each acknowledgement. The connections can land on the same worker. A version mismatch is a stale sample. Per-probe times run from write acknowledgement to read completion, including prior reads in that group. They do not measure Redis delivery time directly. Probes pause 150 ms between groups. After load stops and a 300 ms grace period, the runner compares every key over all four connections with PostgreSQL. These probes are outside measured HTTP throughput. They sample visibility and cannot prove that every load-generator read was fresh.

### Mixed run on 2026-12-29

[Measured data](mixed-results/mixed.csv) and adjacent wrk logs and probe traces cover one 75-second trial per cell on the same Apple M4 Pro. Each run exceeds the default 60-second L2 TTL, but frequent updates invalidate hot keys much sooner. This measures write churn, not a synchronized expiry wave.

| Writes | Mode | Successful requests/s | p50 ms | p95 ms | p99 ms | HTTP 503 |
|---:|---|---:|---:|---:|---:|---:|
| 10% | PostgreSQL | 10,367 | 10.79 | 79.35 | 1,095.84 | 0 |
| 10% | L1 + Redis | 11,739 | 7.71 | 70.45 | 120.40 | 166 |
| 30% | PostgreSQL | 13,910 | 7.71 | 68.71 | 659.29 | 0 |
| 30% | L1 + Redis | 11,955 | 6.89 | 46.99 | 203.72 | 1,788 |

At 10% writes cached goodput rose 13.2%. At 30% it fell 14.1%. Redis script calls increased from 383,391 to 1,017,424. The shared host was busy and Redis logged CPU starvation. The uncached baseline itself varied substantially. These comparisons do not establish a general break-even write fraction or a dependable tail-latency improvement.

Of 3,603,348 measured requests, 2,851,412 reads and 749,982 writes succeeded. Both cached runs returned HTTP 503s (0.019% and 0.199%). No other unexpected responses or socket errors were recorded. All 5,492 immediate probe reads matched, including 2,980 with caching. All 1,040 final reads matched PostgreSQL.

A separate [15-second diagnostic per mix](mixed-results/diagnostic/mixed.csv) labeled superseded reads in the HTTP 503 body. All 96 and 233 errors respectively were superseded fills. A mutation revoked a loader's lease before it could commit. The cache rejected the obsolete result and the project adapter returned 503. The original runs did not label these errors individually. The pre-retry diagnostic used `MIX_DIAG=1 MIX_SECONDS=15 python3 -B high_pressure/cache_bench/run.py bin/mixed-diagnostic-01 --mixed`. The updated adapter handles superseded reads before the diagnostic HTTP mapping.

### Bounded retry rerun on 2026-12-29

[Raw results](retry-results/mixed.csv) use the same four 75-second configurations. A superseded project read retries once through single-flight. A second supersession triggers one uncached store read without publishing. No writes are retried.

| Writes | Mode | Successful requests/s | p50 ms | p95 ms | p99 ms | HTTP 503 before → after |
|---:|---|---:|---:|---:|---:|---:|
| 10% | PostgreSQL | 23,240 | 5.04 | 12.37 | 19.45 | 0 → 0 |
| 10% | L1 + Redis | 31,367 | 2.69 | 37.49 | 61.52 | 166 → 0 |
| 30% | PostgreSQL | 27,313 | 4.80 | 8.48 | 13.21 | 0 → 0 |
| 30% | L1 + Redis | 13,218 | 7.41 | 36.59 | 59.28 | 1,788 → 0 |

All 7,140,165 measured requests succeeded, including 1,322,599 writes. No socket errors, mismatches or probe failures were observed across 6,648 immediate reads and 1,040 final comparisons. The two cached trials account for 3,456 immediate reads. These checks sample freshness on a separate key during load.

Within the rerun, caching increased goodput 35.0% at 10% writes and reduced it 51.6% at 30% writes. Cached p99 was higher in both mixes. Prefer direct reads for this write-heavy workload. The host was shared and the PostgreSQL baselines changed substantially between runs. A single trial per cell cannot isolate the performance cost of retries. The generated starter test forces one and two revocations and checks that unrelated failures are not retried.

### Comparing cache modes

Run from a clean checkout with the same prerequisites as the mixed benchmark. Choose a new output directory.

```sh
MIX_SECONDS=25 MIX_ROUNDS=3 python3 -B high_pressure/cache_bench/run.py bin/cache-matrix --matrix
python3 -B high_pressure/cache_bench/summarize.py bin/cache-matrix
```

Each round exercises 10% and 30% writes with four HTTP workers and 128 connections. Mode order reverses between mixes and between rounds. Each trial starts a fresh server, warms it for three seconds and measures one continuous interval. The runner waits up to 60 seconds when the one-minute host load exceeds MIX_MAX_LOAD (default logical CPU count), then records load before and after. This does not isolate the machine. Use MIX_SECONDS=75 for uninterrupted trials longer than the L2 TTL.

- `pg` uses PostgreSQL directly.
- `local` shares a bounded L1 across all four workers in one process. A write invalidates its key and fences outstanding fills with a shared epoch. This benchmark fixture cannot invalidate other processes.
- `redis` uses Redis without L1 or a subscription.
- `tiered` and `adaptive` use per-worker L1 with Redis push invalidations. Adaptive reads may bypass the cache. Both modes invalidate on writes.

The matrix injects the local layer and a statistics route only into the disposable benchmark app. JSON snapshots bracket the load and include probe traffic. The CSV evals column counts EVALSHA calls in current runs and EVAL in historical runs. Worker snapshots are sequential, so boundaries can differ slightly. The summary reports the median of trial rates and percentiles, plus summed counts. Timings are weighted means over recorded calls. Local-only lookup timing includes mutex acquisition. Tiered L1 timing starts inside the mutex. Script timings include client work and network time. Loader timing excludes direct reads and bypasses. Concurrent elapsed times overlap and cannot be added to estimate request latency.

### Matrix results on 2026-12-29

[Trial medians and ranges](matrix-results/summary.csv), [operation timings](matrix-results/timings.csv) and [individual trials](matrix-results/mixed.csv) cover 30 trials on a shared Apple M4 Pro. Each cell has three separate 25-second measurements. No single measurement crossed the 60-second Redis TTL. Redis logged an off-CPU delay. The comparison does not isolate the change from EVAL to EVALSHA.

| Mode | 10% writes req/s | p99 ms | 30% writes req/s | p99 ms |
|---|---:|---:|---:|---:|
| PostgreSQL | 29,767 | 12.8 | 25,935 | 11.1 |
| Shared L1 | 73,706 | 5.5 | 33,008 | 12.9 |
| Redis only | 27,926 | 54.8 | 18,703 | 56.1 |
| L1 + Redis | 23,776 | 336.8 | 14,574 | 76.5 |
| Adaptive | 26,913 | 57.2 | 17,050 | 25.5 |

All 21,569,631 requests succeeded, including 3,769,138 writes. There were no socket errors, stale samples or probe errors in 14,936 immediate samples and no mismatches across 7,800 final comparisons. Individual 10% write trials reached p99 of 815 ms for shared L1 and 705 ms for two-tier caching. The cause of these spikes remains unresolved.

At 30% writes, a trusted two-tier hit averaged 0.33 µs inside the lock. A Redis get averaged 64.75 µs, a claim 45.84 µs, a database load 140.03 µs and a commit 51.84 µs. A cold fill can require all four operations. Adaptive mode reduced script calls from 1,209,347 to 468,655 and improved median throughput 17% over two-tier caching. It still invalidated on every write. Prefer direct PostgreSQL for this inexpensive query across multiple instances. Shared L1 is suitable only where all writers share the same process and invalidation mechanism.
