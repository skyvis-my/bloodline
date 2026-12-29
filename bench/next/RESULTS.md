# Bloodline integration results

These are loopback measurements from one Apple M4 Pro with 24 GiB of memory and macOS 27.3.1 on 28 December 2026. Bloodline and Blust used Blood 0.0.25. Elysia 2.0.0-rc.13 ran on Bun 1.5.0. The peer set covers ten selected API frameworks for the development and guarded tests. It is not a market-share ranking.

## Findings

In the [five-round public comparison](../comparison/README.md), Bloodline ranked second by throughput on both routes. It served **212,428 plaintext requests/s** and **206,694 JSON requests/s**. That is **0.99× and 0.96× Blust** respectively. Median JSON p99 was 0.47 ms for Bloodline and 0.50 ms for Blust. Their plaintext ranges overlap. Blust led in every JSON round. Across the eight implementations, all 14.5 million measured requests completed without reported transport or status errors.

In the [four-route comparison](workloads/core.md), all three servers passed 14 parity cases apiece before load. Across **22,666,231 measured requests**, wrk reported no socket or HTTP status errors. Median readiness was 4.20 ms for Bloodline, 2.99 ms for plain Blood and 32.63 ms for Elysia. Bloodline's first observed start took 311 ms, so the median should not be used as a cold-start guarantee.

| Operation | Bloodline req/s | vs plain Blood | vs Elysia | Bloodline p99 |
|---|---:|---:|---:|---:|
| Simple GET | 211,841 | 1.01× | 1.05× | 447 µs |
| Path ID | 207,026 | 0.98× | 1.05× | 465 µs |
| Validated JSON POST | 213,113 | 1.02× | 1.21× | 455 µs |
| Guarded order | 205,998 | 0.98× | 1.10× | 470 µs |

Ratios divide Bloodline throughput by peer throughput. Bloodline and plain Blood had overlapping ranges across all four routes. These measurements cannot resolve small overheads.

The [guarded GET](workloads/guarded.md) served 184,801 requests/s at 362 µs p99, **1.14× Elysia** and **1.71× Fastify**. Bloodline led the eleven medians on that fixture. The three Bloodline trials ranged from 143,200 to 204,680 requests/s and overlapped Elysia. This test uses a fixed role header and synthetic data. It does not include a real identity service.

## Ten changes and how they were checked

| Change | Evidence and limits |
|---|---|
| 1. Default denial | The [starter](../../tools/skills/bloodline/assets/starter/api/main.blood) permits anonymous health checks and otherwise denies until a verifier is supplied. CI compares both applications against separate public allowlists. The policy suite passed 40 tests. Presence of a verifier says nothing about its business rules. |
| 2. Request and reply contracts | Route declarations validate path, query, headers, nested objects and arrays. Tests cover success responses changed by hooks. OpenAPI uses the same declarations. Applications still provide their own domain types and validators. |
| 3. Feature composition | The [three-route app](../dx/features/bloodline.blood) fell from 26 to **20 nonblank lines**, tied with Elysia. It uses a policy-only identity. The ten-peer median was 25.5 lines. Larger heterogeneous apps still need a concrete HTTP layer. |
| 4. In-process tests | The client exercises dispatch, response headers, cookies and faults. The live fixture passed **27 generated cases**. Socket tests still cover transport behavior separately. |
| 5. Feedback time | [Five warm edits](feedback/summary.json) had a **116 ms** median check and a **949 ms** focused test. Only the check met 200 ms. The [complete edit-to-HTTP loop](workloads/edit.md) took **853 ms**, 8.69× the peer median of 98.2 ms. Restarting an unchanged binary and checking it took 9.8 ms. |
| 6. Observability | Bounded metrics, layer timing, downstream trust, queue losses and a local OTLP bridge are opt-in. The [micro run](workloads/guarded.md) recorded 192,141 req/s without instrumentation, 157,919 with access logs, 122,583 with synchronous 1% sampling and 133,013 buffered. Buffered throughput was **30.8% lower** than baseline, missing the 5% goal. |
| 7. Concurrent uploads | [All 48 uploads](workloads/concurrent.md) returned the correct 100 MiB byte count across three waves of 16 clients. Four workers handled each wave in a median 125.6 ms with at most 4.6 MiB sampled server RSS. A separate interrupted upload was followed by a successful transfer. This receiver discards data. Private storage uses a separate serial receiver. |
| 8. Request controls | Tests cover exact-origin CORS, bounded per-subject quotas, retry intervals and injected deadlines. Limits are process-local. A deadline check cannot cancel arbitrary running code. |
| 9. CLI and skill | A fresh generated workspace passed doctor, feature and route addition, inventory, offline OpenAPI, filtered tests and the one-shot development loop. The expanded starter passed 243 tests. The CLI and watch-mode suites passed 19 and 22 checks respectively. |
| 10. Routing costs | Precomputed access flags, simpler inherited scopes, positional captures, cached schema documents and chained writers landed. Public plaintext throughput was 13.1% above the previous 187,855 req/s median, clearing the 10% goal. JSON cleared 200,000 req/s. See [route scaling](workloads/scale.md) and [response allocations](workloads/payload.md) for distinct workloads. |

## Middleware and allocations

The [chain experiment](workloads/chains.md) varied extra checks from zero to ten and tested both authorization outcomes. Successful Bloodline requests measured 248,070 req/s at zero extra checks and 251,981 at ten. Ranges overlap. Ten checks gave 295 µs p99 versus 255 µs at zero. The 90 timed trials met expected success or denial counts. The calibrated heap probe reported zero allocations in 100 application calls. This excludes transport processing and does not generalize to arbitrary handlers.

The [256-route experiment](workloads/scale.md) repeatedly requested the final static path. At 64 connections, throughput reached 212,978 req/s against 212,496 for plain Blood and 195,474 for Elysia. Increasing to 256 connections produced 209,145 req/s and increased p99 from 451 µs to 1,560 µs. This tests a single hot route. It does not predict a mixed workload.

The [response writer](workloads/payload.md) reduced measured application allocations from two to one at both sizes. A 64 KiB response used 65,544 allocated bytes instead of 131,088. Median throughput was almost identical at 84,547 versus 84,622 req/s. For a 1 KiB response the writer measured 178,808 versus 186,896 req/s, with overlapping ranges. Choose it to reduce copying. These measurements do not demonstrate higher throughput.

## Uploads, cookies and nested routes

The [upload comparison](workloads/uploads.md) includes 210 transfers across fourteen configurations. A 100 MiB file took 28.70 ms buffered, 31.30 ms streamed and 145.22 ms written to private storage. Sampled server RSS for those transfers was 240.2, 2.5 and 2.5 MiB respectively. The Blust fixture took 39.89 ms with the same multipart parser, supplied by Bloodline. Elysia took 29.45 ms. The single-client streaming and buffered ranges overlap.

Bloodline handled 235,639 cookie reads and writes per second, **1.10× Blust**. This fixture does not measure signed session verification. With ten nested prefixes the protected GET served 226,668 requests/s, **1.07× Blust**. The trial ranges overlap. More prefixes did not produce a consistent slowdown in this run.

## Reading the results

The [reproduction guide](README.md) links each fixture. The core and guarded clients use one second of warmup before three-second trials. Core uses 64 connections and the guarded suite uses 32. The public comparison uses five fixed-request rounds per server, 64 connections and a different client. Compare peers within a table. The latency values summarize per-trial percentiles. The machines running the server and load generator were the same.

The micro runs send output to a null sink. They measure the cost of attempting an access event per request and sampling spans. They do not measure confirmed delivery or Collector cost. Separate loopback tests forwarded four live spans in one batch and checked request IDs. Prometheus collection and layer timing have correctness coverage only.

The [initial public run](initial/comparison/RESULTS.md) ended at a load average of 17.9. We retained it and the [initial core run](initial/core.md), then repeated both after integration. Other host work and compiler caches can affect these results. Changes since the [prior revision](https://github.com/skyvis-my/bloodline/tree/49188dd/bench/comparison) do not establish causal speedups.
