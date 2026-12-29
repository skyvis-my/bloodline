# Bloodline rerun · 28 December 2026

The [original report](REPORT.md) proposed ten changes. This run keeps its four core workloads, then measures response ownership and larger route tables separately. All servers ran on IPv4 loopback on the same Apple M4 Pro, macOS 27.3.1, with Blood 0.0.23, Bun 1.5.0, Elysia **2.0.0-rc.13** and wrk 4.2.0. See the [environment](../rerun/core/env.jsonl) and [reproduction guide](../README.md).

## Core workloads

Bloodline recorded 6.6%, 8.8%, 23.3% and 18.7% higher median throughput than Elysia on hello, ID, create and order respectively. Against plain Blood the differences were +1.1%, −9.3%, +3.5% and +3.7%. The ID route had a 620 µs median trial p99 against 465 µs for plain Blood. Named capture scanning is one candidate for profiling. These trials do not isolate its cost.

| Route | Server | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB |
|---|---|---:|---:|---:|---:|---:|---:|
| Hello | bloodline | 205,116 | 196,013–206,943 | 330 | 383 | 467 | 2.31 |
| Hello | plain | 202,964 | 188,566–205,476 | 334 | 384 | 472 | 2.31 |
| Hello | elysia | 192,333 | 191,411–194,326 | 296 | 432 | 634 | 65.30 |
| ID | bloodline | 186,180 | 178,375–199,697 | 363 | 397 | 620 | 2.33 |
| ID | plain | 205,168 | 188,526–207,391 | 328 | 385 | 465 | 2.33 |
| ID | elysia | 171,072 | 159,490–189,643 | 406 | 446 | 809 | 69.94 |
| Create | bloodline | 192,448 | 182,707–210,139 | 354 | 394 | 535 | 2.33 |
| Create | plain | 185,993 | 180,130–204,026 | 363 | 398 | 628 | 2.33 |
| Create | elysia | 156,038 | 152,103–164,213 | 368 | 494 | 802 | 75.69 |
| Order | bloodline | 202,670 | 188,676–205,049 | 324 | 395 | 506 | 2.31 |
| Order | plain | 195,391 | 183,587–201,033 | 337 | 399 | 507 | 2.33 |
| Order | elysia | 170,712 | 160,469–184,174 | 328 | 468 | 801 | 72.02 |

21,042,778 measured requests.

bloodline readiness median 4.13 ms, range 2.72–4.50 ms.
plain readiness median 4.27 ms, range 2.76–33.27 ms.
elysia readiness median 33.64 ms, range 31.01–93.45 ms.

All [42 parity checks](../rerun/core/parity.jsonl) passed before load. Each server ran alone in a new process per trial. Three rounds rotated the server order per route. Each trial used a 1-second warmup followed by 3 seconds with 64 persistent connections across four client threads. Startup includes process launch, polling and the first correct GET / response across 13 launches per server. The JSON workload uses a valid media type on every request. Bloodline now explicitly checks it and validates a typed draft. The plain baseline directly decodes that draft. The guards use a demo header and synthetic data.

Median throughput fell on every core workload for all three servers versus v0.1.0. The new run also samples CPU and checks the target before warmup. Different desktop load, runtime conditions and trial variance confound attribution. A matched comparison within this run is more informative than treating the historical difference as a code regression. The raw core run preceded a lint cleanup on the separate writer path, copy annotations and moving benchmark-only payload routes out of the expanded fixture. The core routes and their response code were unchanged.

[Raw core trials](../rerun/core/wrk.jsonl) · [Readiness samples](../rerun/core/startup.jsonl)

## Response ownership

| Path | Allocs | Bytes | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| /clone/1024 | 2 | 2,064 | 191,721 | 188,822–191,799 | 352 | 400 | 582 | 2.38 | 98.1 |
| /write/1024 | 1 | 1,032 | 192,844 | 191,795–195,458 | 351 | 397 | 513 | 2.38 | 98.3 |
| /clone/65536 | 2 | 131,088 | 86,169 | 84,517–89,092 | 662 | 900 | 1,410 | 2.77 | 99.3 |
| /write/65536 | 1 | 65,544 | 85,895 | 83,630–87,521 | 528 | 796 | 1,230 | 2.77 | 92.0 |

8,513,316 measured requests.

The mutable writer halved application allocations and allocated bytes at both sizes. The 64 KiB median trial p99 fell from 1.41 ms to 1.23 ms, while throughput differed by −0.3%. The 1 KiB throughput difference was +0.6%. Both pairs had overlapping throughput ranges and equal sampled RSS at the displayed precision. Use the writer to avoid a known copy. This run does not establish a throughput gain.

The [allocation probe](../../examples/sample/benchmarks/allocations.blood) counts per-thread heap allocations and allocated bytes around the application handler, excluding HTTP parsing, routing, probe headers and serialization. Each path had one discarded sample followed by ten observations. A separate uninstrumented process handled the timed requests with 64 connections. The harness compared exact payloads against 1,024 or 65,536 copies of the ASCII byte x, including checks before and after each trial.

[Probe observations](../rerun/payload/allocations.jsonl) · [Raw payload trials](../rerun/payload/wrk.jsonl)

## 260-route concurrency sweep

| Connections | Server | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |
|---:|---|---:|---:|---:|---:|---:|---:|---:|
| 1 | bloodline | 59,063 | 58,620–59,536 | 16 | 18 | 33 | 2.88 | 34.5 |
| 1 | plain | 59,427 | 58,562–60,593 | 16 | 18 | 30 | 2.78 | 34.5 |
| 1 | elysia | 54,843 | 53,134–55,324 | 17 | 20 | 33 | 66.00 | 42.5 |
| 16 | bloodline | 197,151 | 182,584–199,634 | 79 | 97 | 169 | 2.89 | 97.7 |
| 16 | plain | 191,853 | 184,980–192,472 | 80 | 100 | 171 | 2.80 | 97.7 |
| 16 | elysia | 175,644 | 173,802–183,617 | 88 | 116 | 206 | 67.23 | 101.5 |
| 64 | bloodline | 187,326 | 185,946–205,603 | 361 | 386 | 599 | 2.94 | 98.8 |
| 64 | plain | 198,820 | 196,982–210,149 | 338 | 385 | 509 | 2.83 | 98.5 |
| 64 | elysia | 183,402 | 176,716–193,739 | 351 | 435 | 740 | 67.50 | 101.7 |
| 256 | bloodline | 193,732 | 193,075–206,963 | 1,370 | 1,530 | 1,580 | 3.00 | 98.7 |
| 256 | plain | 198,240 | 193,540–199,157 | 1,330 | 1,510 | 1,580 | 2.92 | 98.7 |
| 256 | elysia | 175,637 | 173,118–183,304 | 1,400 | 1,720 | 2,490 | 67.52 | 101.5 |

28,848,923 measured requests.

Bloodline reached its highest median throughput at 16 connections, where its process was already using approximately one CPU core. Increasing concurrency to 256 raised p99 from 169 µs to 1,580 µs without increasing median throughput. Plain Blood led at 1, 64 and 256 connections. Bloodline exceeded Elysia's median at every tested concurrency, with overlapping ranges at 16 and 64.

Across 84 measured trials, wrk recorded **58,405,017 requests** with no reported socket errors, timeouts or unexpected status counts. The 84 warmups were excluded from that total.

The [scale fixture](../../examples/sample/benchmarks/scale.blood) adds 256 fixed GET paths to the original four. The load hits `/catalog/255`, a hot static lookup with a two-byte response. All three servers passed 15 cases each, including the catalog entry. This exercise varies concurrency within a larger table. It cannot isolate route-count overhead because the core workload is different. There is no database, TLS, real identity lookup or external network.

[Raw scale trials](../rerun/scale/wrk.jsonl) · [Scale parity](../rerun/scale/parity.jsonl)

## Reading the results

Both additional experiments used a fixed pseudorandom shuffle (seed 20261228) per run, three rounds, a 1-second warmup and 5-second measurements. One connection used one wrk thread, otherwise four. All tables show medians of the individual trial statistics. Min–max covers the three throughput observations. Percentiles come from wrk, not a pooled latency histogram. RSS is the median of sampled trial maxima. CPU is the median of trial medians from server process ps samples roughly every 250 ms, with 100% approximately one core. These short process-lifetime samples include scheduler and smoothing effects. The client shares the host. No conclusion here assumes statistical significance.

The harness checks actual response bodies outside the timed loop. During load it checks wrk's reported errors and unexpected status counts. An incorrect successful response during a timed request could escape detection.

## Implementation checklist

| Original priority | Implementation and verification |
|---:|---|
| 1 | [Feature registration](../../bloodline/main.blood) binds prefix, guard and hooks once. Two protected siblings and an unguarded sibling exercise isolation. |
| 2 | [Member](../../examples/sample/features/orders.blood) replaces a default actor. The [negative build](../../tests/invalid/no_guard.blood.invalid) rejects registering its handler on a public group. |
| 3 | [JSON helper](../../bloodline/validation/input.blood) checks media type, decodes a typed body and applies a domain validator. Tests cover malformed JSON, bounds, extra keys and Unicode. |
| 4 | [Inventory](../../examples/sample/inventory.blood) prints actual registrations. [CI](../../.github/workflows/verify.yml) runs the snapshot, duplicate registration and negative type checks. |
| 5 | [Named captures](../../bloodline/validation/input.blood) support string and unsigned integer extraction. Tests reverse two captures and reject missing and overflowing values. |
| 6 | [Mapper tests](../../examples/sample/tests.blood) check field details, generic codes and 405 Allow. The default code hides submitted data. |
| 7 | Ordered hooks and a header helper handle success, guard denial and handler errors in the same tests. |
| 8 | [Service adapter tests](../../bloodline/tests.blood) inject state and a failing implementation into the same handler. |
| 9 | [Payload fixture](../../examples/sample/payload.blood) compares the return and direct-write APIs with identical bytes. |
| 10 | [Driver](../harness/run_http.blood) records seeded sweeps and resource samples. [Analysis](../harness/reports/report_http.blood) checks completeness before summarizing. |
