# Guarded endpoint comparison

The eleven fixtures are independent loopback applications. The ten peers cover Node and Bun frameworks and routers. Each fixture accepts a synthetic role for local testing only.

From the project root with ports 18481, 18485 and 18488 free, install dependencies and run the comparisons serially.

```sh
(cd bench/dx && npm ci --ignore-scripts)
sh bench/dx/check.sh
sh bench/dx/bench.sh core new-results
sh bench/dx/bench.sh core new-micro --micro
sh bench/dx/bench.sh core new-quick --quick
sh bench/dx/bench.sh report core new-results new-micro new-quick
```

The Blood 0.0.25 driver refuses to reuse an output directory. Add `--check` for parity only. The micro trials discard logging and OTLP output. The functional verifier checks captured output and validates the OTLP JSON fields separately.

Summarize the checked-in records with `sh bench/dx/bench.sh report core bench/dx/results bench/dx/micro bench/dx/quick`. Those records came from the earlier driver and include five Python framework fixtures. The current suite replaces them with Polka, tinyhttp, itty-router, h3 and Hapi. Those five use a shared adapter with framework-specific routing. Its source size is reported in full for each peer.

## Contract

GET /orders/42 with the member fixture returns a 200 JSON order. Without the fixture it returns 403. A member requesting order 43 receives 404. A guest requesting 43 receives 403. All four cases require application/json, nosniff and no-store. The driver compares decoded JSON values. Whitespace, incidental headers and transfer framing differ between servers.

## Measurement

One process at a time. One initial parity launch and three fresh launches per implementation. Each launch must serve a correct order before the timer stops, then pass all four cases. The native driver shuffles the rounds with seed 20261228. Each timed launch warms for one second and runs wrk for three seconds with two threads and 32 keep-alive connections on the successful request. The harness checks another success afterwards. It rejects socket errors or unexpected status counts.

Lines count nonblank application source lines. Bytes count UTF-8 source including whitespace. Readiness includes process and runtime startup, application initialization and HTTP polling, excluding installation and compilation. RSS is the median of per-run maxima sampled every 250 ms. Latency and throughput are medians of three per-run values.

The micro control builds a temporary workspace from this source, removing only the empty-header shortcut. The second path uses the shortcut. The third adds access logging, local IDs and a response request ID. The sampled and traced variants also accept validated parent context and format OTLP/JSON spans at 1% and 100% respectively. The quick run measures the shorter entry point separately.
