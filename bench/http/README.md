# HTTP execution, scale and telemetry

[Current results](893035e/RESULTS.md) · [Catalog concurrency](893035e/scale.md) · [Response allocations](893035e/payload.md) · [Previous run on 31 December](eeeb515/RESULTS.md) · [29 December results](774f749/RESULTS.md) · [Earlier results](RESULTS.md)

## Reproduce

Use Blood 0.0.28, Bun 1.5.0, curl and wrk 4.2.0. The Elysia release candidate is pinned to 2.0.0-rc.13 in `bench/elysia/bun.lock`. Run serially on a quiet host from a checkout containing the [baseline](https://github.com/skyvis-my/bloodline/commit/5e1d55ecb416e9abcd139e6a662230817b50c345). Keep loopback ports 18481–18483 and 18641–18642 free.

The build extracts `5e1d55ec` into a temporary directory and copies in the current user feature. Both Bloodline versions validate the same create request, with a 120-character name limit and rejection of unknown fields. The optional instrumentation runs in its own workspace. The two builds use the same Blood toolchain and dependency lock.

```sh
set -e
mkdir -p bench/local
out=$(mktemp -d "$PWD/bench/local/http.XXXXXXXX")
sh bench/http/build.sh
sh bench/build.sh
sh bench/run.sh "$out/core" --http-suite
sh bench/run.sh "$out/counts" --route-counts
sh bench/run.sh "$out/telemetry" --telemetry
sh bench/report.sh http "$out" > "$out/RESULTS.md"
sh bench/run.sh "$out/scale" --scale
sh bench/report.sh experiments "$out/scale" > "$out/scale.md"
sh bench/run.sh "$out/payload" --payload
sh bench/report.sh experiments "$out/payload" > "$out/payload.md"
```

The separate [dispatch results](893035e/micro.md) use the [catalog](../PERF_CLI.md#isolating-routing-and-dispatch), [policy](../dx/README.md#bloodline-microbenchmarks) and [public writer](../comparison/README.md#isolate-dispatch-and-serialization) microbenchmarks. Run the three release binaries serially outside the load tests.

For parity only, append `--check` to a run command and choose an unused output directory. To regenerate the published tables without load, run the three report commands with `out=bench/http/893035e` and omit output redirection. The published pages add commentary and raw-data links.

## How to read the tables

Each server starts alone for each trial. The harness checks the responses before load, including successful and rejected requests. It repeats the target before and after each trial. The application matrix has 14 checks per implementation. Application, route-count and instrumentation trials use four threads and 64 connections, a one-second warmup and three seconds of measurement. Concurrency and payload trials measure five seconds after warmup. The application rotates the starting server by trial and route. The other matrices shuffle with a fixed seed. There are three measured trials per cell. Each raw wrk record includes the command, output and process RSS and CPU samples at roughly 250 ms intervals.

- **Application.** GET / returns hello. GET /users/42 returns JSON. POST /users validates a fixed JSON body and returns 201. GET /orders/42 performs a synthetic role check and returns an order. The demo header is a fixture. The timed POST uses a valid name and age. Passing the shared fixture does not establish identical validation for every possible input.
- **Scale.** The last of 10, 100, 1,000 or 10,000 static routes is always GET /hot. This measures a hot hit, with no randomized misses, patterns or middleware. First-response time includes building the route table.
- **Instrumentation.** Compare the same one-route module with no wrapper, automatic route counters and histograms, or structured access logging plus 1% sampled OTLP JSON spans. Logs and spans go to the null device after serialization. No collector or disk latency is included. These modes are independent.
- **Statistics.** Ratios divide median throughput by the named comparator. Values over 1 mean the numerator completed more requests per second. Latencies are medians of wrk trial percentiles. RSS is median sampled peak per trial of the server process only. First response is the median from launch to the first validated response on the readiness target across starts of that server, including the parity start. It is repeated across application rows. It includes process launch and compiler/runtime initialization where applicable.
- **Limits.** The load generator and servers share the same machine with other work. Frequency scaling, background jobs, startup caching and client saturation can change results. Three runs are descriptive. Inspect ranges before interpreting small differences. There is no TLS, external network, database, production authentication or sustained soak. Each matrix measures its stated workload only.

## Historical runs

The `initial/` folder preserves the first application and route-count runs, which overlapped parallel development and showed substantial shared slowdown. The [earlier tables](RESULTS.md) use the complete repeat in `core/` and `counts/` and the final instrumentation run in `telemetry/`. No individual trials were replaced within a matrix.

## Interpretation of the earlier 5b24d89 run

On the Apple M4 Pro repeat, the two read routes measured 1.16× and 1.09× the earlier Bloodline build. Validated POST measured 0.67× and the guarded order measured 0.62×. POST also ran slower in the initial matrix (0.94×). It now checks JSON key uniqueness before typed decoding. A dedicated parser profile would be needed to separate the cost of that check from scheduler noise. The guarded result changed direction between runs (1.15× initially). There is no evidence here for a general dispatch speedup.

The repeat began under a one-minute host load average of 36.03 on 14 logical CPUs. The previous build's guarded p99 was 3.58 ms and the new build's was 32.56 ms in this run. Treat the latency ranges and relative rates as shared-host observations. Use an idle dedicated host for release thresholds.

The final repeat covered 22,509,770 measured requests across 81 trials. Automatic metrics delivered 0.72× bare throughput and logging with sampled tracing delivered 0.89×. Neither was active in the application or route-count matrices. At 10,000 routes the repeat measured 0.61× the prior build, with a wide 31,523–116,263 req/s range. The initial run measured 1.04× at that size. This is insufficient evidence for a scaling claim.

The tested framework snapshot corresponds to `5b24d89`. Separate catalog and sample-handler changes landed in the shared checkout during this work. The harness pins the sample handlers to `352f4ab` for both builds so those edits do not change the measured comparison. To reproduce the exact framework snapshot in a checkout containing this report, extract the library from `5b24d89` into a disposable copy before running the build.

First-response measurements from the current driver include curl process startup.
