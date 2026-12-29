# Developer experience and earlier benchmarks

[Development iteration results](ITERATION.md) cover source size and edit latency.

The [feature and edit-loop benchmark](FEATURES.md) compares Bloodline with ten API frameworks on a three-route application. It includes validation, guard composition, generated OpenAPI checks, source size and time from an edit to a passing HTTP contract.

The [eleven-server comparison](DX.md) covers a guarded endpoint, code size, startup, throughput and observability overhead. The [reproduction guide](../dx/README.md) includes the raw logs and commands.

See the [Blood 0.0.25 rerun](../next/workloads/core.md) for the current core results, including plain Blood and Elysia.

## Earlier four-route loopback benchmarks

Median requests per second on one Apple M4 Pro, with Blood 0.0.23 and Elysia 2.0.0-rc.13 on Bun 1.5.0.

| Workload | Bloodline | Plain Blood | Elysia 2 RC |
|---|---:|---:|---:|
| GET / | 205,116 | 202,964 | 192,333 |
| GET /users/42 | 186,180 | 205,168 | 171,072 |
| POST /users with JSON validation | 192,448 | 185,993 | 156,038 |
| GET /orders/42 with a role guard | 202,670 | 195,391 | 170,712 |

The four-route rerun used three 3-second trials per cell, 64 connections and a 1-second warmup. Bloodline led Elysia by 23.3% on validated POST and trailed plain Blood by 9.3% on ID lookup. These short, synthetic tests measure this host and workload. See the [rerun report](RERUN.md) for latency, memory, allocations and the larger routing table. The [original report](REPORT.md) preserves the v0.1.0 measurements and ten proposed improvements.
