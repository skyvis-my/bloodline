# Route middleware experiment

Run from the repository root with Blood 0.0.25, Clang, Node, Bun, npm and wrk. Use previously unused output directories. The sample roles and permission strings are synthetic loopback fixtures.

```sh
(cd bench/dx && npm ci --ignore-scripts)
sh bench/dx/chains/build.sh
sh bench/dx/bench.sh chains smoke --check
sh bench/dx/bench.sh chains measured
sh bench/dx/bench.sh chains changed --edits
sh bench/dx/bench.sh report chains measured changed
```

The committed series uses [results](results), [edits](edits) and a separate [probe calibration](checked). The report below runs with `sh bench/dx/bench.sh report chains bench/dx/chains/results bench/dx/chains/edits`. Sample binaries bind 127.0.0.1 port 18489. Do not run these commands concurrently.

## Contract

[Bloodline](../../../examples/sample/routing/chains.blood), [Elysia on Bun](elysia.mjs) and [Hono on Node](hono.mjs) each serve five GET routes with a member guard and 0, 1, 3, 5 or 10 additional checks. Every check requires its own position in a synthetic permission string to contain 1. The preflight varies each position separately with a missing order, verifying 403 before lookup. It also checks valid requests, minimal permission strings, missing permissions on protected routes, wrong roles, 404s, JSON, no-store and nosniff. The zero-check rejection fails membership. At positive depths a member fails the first route check. These checks perform no storage, external authentication or audit I/O.

## Method

Three rounds rotate the starting stack. Each fresh process passes the contract and warms up for two one-second runs. Ten randomly ordered one-second measurements use two wrk threads and 32 connections. Each trial checks socket error absence and expected non-2xx counts, followed by a status and payload probe. The timed client counts non-2xx responses together and cannot distinguish individual denial codes. The report shows medians of three rates, trial percentiles and resident memory readings immediately after load. RSS is process memory, not a peak measurement. See [raw output and commands](results/wrk.jsonl), [environment](results/env.jsonl) and [startup](results/startup.jsonl).

A separate [instrumented binary](../../../examples/sample/routing/chain_probe.blood) reads thread-local Blood heap counters around application dispatch only. Ten samples per depth and outcome exclude routing, wire encoding, instrumentation headers and runtime memory outside those counters. A [1 KiB control](checked/calibration.jsonl) registered one allocation of 1,032 bytes. Peer runtimes have no equivalent instrumentation in this experiment. The measured series preceded a lint-only Copy annotation on the order DTO, extra fallback hook handling on unmatched paths and the positive control. The [final smoke run](checked/heap.jsonl) repeated all 100 probe calls.

For the [edit experiment](edits/edits.jsonl), change the response ID from 42 to 43 through 47. The lookup key stays 42. Measure from source write through dev build where applicable, fresh startup and the last live contract check, including harness bookkeeping. The initial build and dependency setup are excluded. Five rounds shuffle server order. Each edit must return its new value. The benchmark measures a small handler change on one shared machine.

## Results

At depth ten Bloodline's median successful rate was 26% above Elysia and 3.43 times Hono's. Bloodline's zero and ten ranges overlap. These short runs cannot isolate small per-check costs. Elysia was quickest to verify a source edit. See [the developer guide](../../../guides/MIDDLEWARE.md) for ownership and scope.

### Success

| Server | Checks | Median req/s | Range | p50 µs | p99 µs | RSS MiB |
|---|---:|---:|---:|---:|---:|---:|
| bloodline | 0 | 237,725 | 227,996–246,007 | 91 | 247 | 2.3 |
| bloodline | 1 | 227,426 | 222,274–242,127 | 101 | 344 | 2.3 |
| bloodline | 3 | 235,112 | 199,453–240,176 | 97 | 335 | 2.3 |
| bloodline | 5 | 232,542 | 226,587–252,644 | 96 | 337 | 2.3 |
| bloodline | 10 | 239,211 | 209,475–248,325 | 97 | 271 | 2.3 |
| elysia | 0 | 178,739 | 161,947–213,048 | 147 | 444 | 80.2 |
| elysia | 1 | 200,006 | 180,451–201,925 | 132 | 430 | 72.3 |
| elysia | 3 | 204,530 | 166,265–206,633 | 131 | 417 | 70.9 |
| elysia | 5 | 206,669 | 200,410–213,861 | 130 | 411 | 77.9 |
| elysia | 10 | 190,225 | 174,669–196,228 | 138 | 433 | 80.2 |
| hono | 0 | 88,151 | 85,354–89,956 | 346 | 717 | 113.5 |
| hono | 1 | 87,112 | 83,769–88,653 | 354 | 731 | 114.2 |
| hono | 3 | 81,143 | 79,733–83,873 | 378 | 779 | 113.5 |
| hono | 5 | 76,096 | 75,266–80,460 | 397 | 825 | 113.5 |
| hono | 10 | 69,669 | 69,502–71,288 | 435 | 900 | 114.5 |

### Early denial

| Server | Checks | Median req/s | Range | p50 µs | p99 µs | RSS MiB |
|---|---:|---:|---:|---:|---:|---:|
| bloodline | 0 | 246,354 | 214,646–247,585 | 90 | 295 | 2.3 |
| bloodline | 1 | 225,589 | 216,191–236,882 | 102 | 346 | 2.3 |
| bloodline | 3 | 228,947 | 198,803–241,882 | 98 | 349 | 2.3 |
| bloodline | 5 | 240,268 | 212,240–247,472 | 92 | 257 | 2.3 |
| bloodline | 10 | 232,530 | 209,714–239,409 | 98 | 286 | 2.3 |
| elysia | 0 | 198,955 | 175,284–207,943 | 132 | 425 | 80.2 |
| elysia | 1 | 206,551 | 190,026–213,113 | 129 | 414 | 74.7 |
| elysia | 3 | 175,704 | 168,924–193,185 | 165 | 436 | 80.3 |
| elysia | 5 | 183,625 | 172,356–204,855 | 141 | 445 | 74.7 |
| elysia | 10 | 200,027 | 168,768–204,206 | 133 | 423 | 80.2 |
| hono | 0 | 90,918 | 88,885–92,993 | 333 | 699 | 113.5 |
| hono | 1 | 87,517 | 84,778–87,976 | 350 | 773 | 113.8 |
| hono | 3 | 86,179 | 86,069–89,272 | 352 | 723 | 113.5 |
| hono | 5 | 86,931 | 86,415–87,267 | 348 | 731 | 100.5 |
| hono | 10 | 86,914 | 86,819–87,015 | 348 | 727 | 100.0 |

Maximum Bloodline application heap counters across 100 calls were 0 allocations and 0 bytes.

### Editing a handler

| Server | Write + build ms | Through last check ms | Range ms |
|---|---:|---:|---:|
| bloodline | 335.8 | 708.2 | 697.2–894.1 |
| elysia | 0.1 | 34.6 | 32.7–45.2 |
| hono | 0.1 | 65.3 | 57.1–69.9 |
