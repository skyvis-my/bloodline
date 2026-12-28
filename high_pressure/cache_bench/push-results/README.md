# Subscription trust window benchmark · 2026-12-29

Both builds used archived commits, four HTTP workers, 128 connections, 64 active keys, PostgreSQL and Redis on the same Apple M4 Pro. Each trial had three seconds of warmup. See [methodology](../README.md) and [previous results](../retry-results/mixed.csv).

## Direct cached comparison

[Alternating trials](paired/mixed.csv) compare 50d8b39 with b999ab0. Each cell has two 20-second trials. Both builds were compiled before the run. The [harness diff](paired/harness.patch) shows how the same database and load script were reused with fresh namespaces. Order was old/new/new/old at 10% writes and new/old/old/new at 30%.

| Writes | Build | Successful requests/s in each trial | Mean | p99 ms in each trial |
|---|---|---|---:|---|
| 10% | Before | 25,175 / 12,356 | 18,765.5 | 66.0 / 97.5 |
| 10% | After | 16,663 / 13,987 | 15,325 | 763.4 / 95.2 |
| 30% | Before | 9,676 / 8,692 | 9,184 | 122.0 / 125.3 |
| 30% | After | 9,593 / 7,354 | 8,473.5 | 334.3 / 152.4 |

Mean throughput fell 18.3% and 7.7% respectively. All 2,078,003 completed requests succeeded with zero socket errors. The changes are directional. Shared CPU contention and large within-build variability prevent attribution to the fix alone.

## Sustained rerun

[75-second trials](mixed.csv) using b999ab0 with the default one-second listener trust window. Run the original harness with --mixed. Latencies combine both HTTP methods.

| Writes | Backend | Successful requests/s | p50 ms | p95 ms | p99 ms | Socket errors |
|---|---|---:|---:|---:|---:|---|
| 10% | PostgreSQL | 12,121 | 10.87 | 67.80 | 128.26 | 0 |
| 10% | Cached | 7,387 | 12.00 | 118.73 | 600.42 | 128 timeouts |
| 30% | PostgreSQL | 8,867 | 11.86 | 79.69 | 188.86 | 0 |
| 30% | Cached | 6,319 | 18.03 | 90.44 | 170.78 | 1 read error |

There were 2,604,950 successful responses. Both PostgreSQL controls were substantially slower than the historical 23,240 and 27,313 requests/s. Redis logged CPU starvation. The historical cached results of 31,367 and 13,218 requests/s are unsuitable for estimating the cost of the fix in isolation.

Across all 12 trials there were no HTTP 503s, unexpected response bodies, probe errors or stale values among 6,820 immediate probes and 3,120 final comparisons. Immediate probes used an independent key. They do not establish that every read was fresh or that the socket failures were harmless.
