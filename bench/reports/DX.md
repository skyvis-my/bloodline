# Developer experience and secure defaults · 28 December 2026

This is an archived measurement. The [current comparison](../dx/features/CONTRACTS.md) uses ten JavaScript peers and a native Blood client.

**A guarded endpoint took 14 nonblank Blood lines with the new shortcut, down from 19.** The median across ten peer implementations was 11. Bloodline had the highest measured median throughput in the main run. The strongest reason to use its guard API is that one policy covers the whole feature, including rejected requests.

## Task and scope

Implement GET /orders/42 with a synthetic role check, one known order, a JSON denial or miss, and no-store and nosniff on all three outcomes. The runner also checks that denial precedes lookup. Every server passed all four cases before measurement. The role is a fixture, never a verified identity. This task does not measure authentication, persistence, full security coverage or the time real developers need to learn each framework.

The cohort includes middleware, schema-oriented and full-stack frameworks across three runtimes. It is a representative selection without a market-share claim. The [source and commands](../dx/README.md) define the comparison. Versions come from the [JS lock](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/package-lock.json) and [Python pins](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/requirements.txt).

- Node 25.9.0 ran Express 5.3.0, Fastify 5.12.10, Hono 5.0.6 and Koa 3.3.1. Bun 1.5.0 ran Elysia 2.0.0-rc.13.
- Python 3.13.18 and Uvicorn 0.58.0 ran Django 6.1.4, FastAPI 0.169.1, Flask 3.1.3 via a2wsgi, Litestar 2.25.0 and Starlette 1.11.2.
- Blood 0.0.23 used a release binary. All apps used one server process. Readiness excludes compilation and installation. Differing runtime, adapter, serializer and thread behavior contribute to the results.

## Main comparison

| Fixture | Lines | Bytes | Ready ms | Median req/s | Min–max | p50 µs | p99 µs | RSS MiB |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| bloodline | 19 | 838 | 4.1 | 234,619 | 227,275–237,285 | 96 | 354 | 2.25 |
| django | 17 | 857 | 146.1 | 5,176 | 4,741–5,204 | 5,640 | 15,320 | 63.92 |
| elysia | 10 | 439 | 28.3 | 201,822 | 200,190–212,288 | 128 | 415 | 56.42 |
| express | 11 | 435 | 53.8 | 73,245 | 71,181–73,259 | 417 | 860 | 96.17 |
| fastapi | 11 | 545 | 180.0 | 24,170 | 23,867–24,427 | 1,250 | 2,650 | 52.36 |
| fastify | 10 | 448 | 71.4 | 113,095 | 109,379–116,816 | 267 | 555 | 101.28 |
| flask | 12 | 476 | 119.4 | 7,608 | 7,500–7,609 | 4,170 | 5,260 | 42.44 |
| hono | 11 | 470 | 58.4 | 94,315 | 90,749–97,844 | 323 | 664 | 99.58 |
| koa | 17 | 514 | 54.2 | 75,019 | 74,154–79,587 | 406 | 838 | 102.98 |
| litestar | 10 | 545 | 192.0 | 32,536 | 32,433–32,650 | 940 | 1,920 | 52.64 |
| starlette | 11 | 563 | 105.3 | 50,070 | 49,907–50,399 | 611 | 1,250 | 37.47 |

8,494,948 measured requests.

The [full feature](../../examples/sample/benchmarks/dx.blood) put the guard in its registration and inherited both response headers. The ten peer fixtures each set the two headers explicitly. They also colocate the role check with the handler to keep this small task simple. The counts describe these implementations. They do not establish which libraries offer equivalent plugins or how much code applications with many routes would need. The timed Bloodline file was 838 bytes before adding Copy to a one-field model for lint.

## Shorter guarded GET

| Fixture | Lines | Bytes | Ready ms | Median req/s | Min–max | p50 µs | p99 µs | RSS MiB |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| quick | 14 | 687 | 4.1 | 235,389 | 180,852–248,194 | 94 | 336 | 2.23 |

2,059,667 measured requests.

The [shortcut](../../examples/sample/benchmarks/quick.blood) removes the separate site factory. A guard is a required argument. The handler receives no identity data. For a verified principal, keep the typed feature approach in [orders](../../examples/sample/features/orders.blood). The standalone shortcut run had a wide range. Its result cannot demonstrate a performance advantage over the full feature.

## Microbenchmark and observability

| Fixture | Lines | Bytes | Ready ms | Median req/s | Min–max | p50 µs | p99 µs | RSS MiB |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| dx | — | — | 4.1 | 228,665 | 223,467–230,117 | 100 | 354 | 2.25 |
| logged | — | — | 4.3 | 170,956 | 155,693–182,310 | 161 | 437 | 2.31 |
| sampled | — | — | 4.3 | 167,478 | 148,095–179,392 | 164 | 442 | 2.34 |
| setters | — | — | 4.8 | 224,216 | 212,549–241,805 | 105 | 356 | 2.23 |
| traced | — | — | 4.2 | 127,036 | 124,980–129,410 | 230 | 508 | 2.30 |

8,512,509 measured requests.

- **dx** uses a combined header write when there are no existing headers. **setters** uses the replacing HTTP setter twice. The shortcut's +2.0% median difference sits inside overlapping trial ranges. The earlier [pilot](../dx/pilot/wrk.jsonl) had the opposite ordering. There is no reliable speedup here.
- **logged** adds local IDs, the request ID response header and a JSON event per request. Throughput was 25.2% below dx.
- **sampled** adds 1% OTLP span sampling. Its median was 2.0% below logging alone with overlapping ranges. **traced** formats every span and was 44.4% below dx. Local writes went to a null device. A collector, slow pipe or disk can add substantial cost. These results include ID generation and formatting, and cannot isolate a single instruction or allocation.
- Keep the [sample defaults](../../SECURITY.md) for diagnostics. Enable trace output only when a reader is configured. Start with low sampling and retain application server errors. The measured endpoint is a successful GET, so this experiment does not estimate error-heavy traffic.

## Evidence and limits

The [main run](../dx/results/wrk.jsonl), [shortcut run](../dx/quick/wrk.jsonl) and [five-way comparison](../dx/micro/wrk.jsonl) total 51 measured trials and 19,067,124 requests. No wrk socket or status errors were reported. Each cell used three 3-second measurements after 1-second warmups, with 32 keep-alive connections and two wrk threads sharing an Apple M4 Pro with the server. Counts exclude the pilot and warmups. The server passed contract checks before load and a success check after each trial. No response bodies were inspected inside wrk.

All values are per-trial medians except readiness, which includes the initial verification launch, and RSS, which uses the median of sampled trial maxima. This short, single-machine experiment supports decisions about these fixtures. The [previous core run](RERUN.md) used a different payload, concurrency and role handler. Its numbers are not directly comparable.

[Functional verification](https://github.com/skyvis-my/bloodline/blob/39a772da5721a04018b82cefc9db8a8acc3833db/bench/dx/verify.py) checks live log fields, omitted values, default denial, 413 handling, trusted and untrusted trace parents, ID linkage and protobuf decoding of the OTLP JSON after converting hexadecimal IDs to protobuf JSON's base64 representation. It does not connect to a production collector.
