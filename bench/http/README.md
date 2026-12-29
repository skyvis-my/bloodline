# HTTP execution, scale and telemetry

See the [774f749 rerun](774f749/RESULTS.md) and the [earlier results](RESULTS.md). These are single-machine loopback measurements. Run from a checkout with the history for `352f4ab`, Blood 0.0.25, Bun 1.5.0, curl and wrk 4.2.0. The comparison uses Elysia 2.0.0-rc.13, a release candidate. Check the pinned lockfile under `bench/elysia`.

## Reproduce

From the repository root, keep loopback ports 18481–18483 and 18641–18642 free. The build extracts the baseline into temporary storage. It uses the same baseline handlers on both versions and adds the same route-count fixture. Only the framework library changes between the two. The optional instrumentation is compiled in its own workspace.

```sh
sh bench/http/build.sh
out=$(mktemp -d)
sh bench/run.sh "$out/core" --http-suite
sh bench/run.sh "$out/counts" --route-counts
sh bench/run.sh "$out/telemetry" --telemetry
sh bench/report.sh http "$out" > "$out/RESULTS.md"
```

For parity only, append `--check` to a run command and choose an unused output directory. To verify the checked-in data, run `sh bench/report.sh http bench/http | diff - bench/http/RESULTS.md`.

## How to read the tables

Each server starts alone for each trial. The harness checks the responses before load, including successful and rejected requests. It repeats the target before and after each trial. The application matrix has 14 checks per implementation. Load uses four threads and 64 connections, a one-second warmup and three seconds of measurement. The application rotates the starting server by trial and route. The other matrices shuffle with a fixed seed. There are three measured trials per cell. Each raw wrk record includes the command, output and process RSS and CPU samples at roughly 250 ms intervals.

- **Application.** GET / returns hello. GET /users/42 returns JSON. POST /users validates a fixed JSON body and returns 201. GET /orders/42 performs a synthetic role check and returns an order. The demo header is a fixture. The POST comparison includes the new duplicate-key and duplicate-content-type checks. Passing the shared fixture does not establish identical validation for every possible input.
- **Scale.** The last of 10, 100, 1,000 or 10,000 static routes is always GET /hot. This measures a hot hit, with no randomized misses, patterns or middleware. First-response time includes building the route table.
- **Instrumentation.** Compare the same one-route module with no wrapper, automatic route counters and histograms, or structured access logging plus 1% sampled OTLP JSON spans. Logs and spans go to the null device after serialization. No collector or disk latency is included. These modes are independent.
- **Statistics.** Ratios divide median throughput by the named comparator. Values over 1 mean the numerator completed more requests per second. Latencies are medians of wrk trial percentiles. RSS is median sampled peak per trial of the server process only. First response is the median from launch to the first validated response on the readiness target across starts of that server, including the parity start. It is repeated across application rows. It includes process launch and compiler/runtime initialization where applicable.
- **Limits.** The load generator and servers share the same machine with other work. Frequency scaling, background jobs, startup caching and client saturation can change results. Three runs are descriptive. Inspect ranges before interpreting small differences. There is no TLS, external network, database, production authentication or sustained soak. Each matrix measures its stated workload only.

The `initial/` folder preserves the first application and route-count runs, which overlapped parallel development and showed substantial shared slowdown. The tables use the complete repeat in `core/` and `counts/` and the final instrumentation run in `telemetry/`. No individual trials were replaced within a matrix.

## Interpretation of the earlier 5b24d89 run

On the Apple M4 Pro repeat, the two read routes measured 1.16× and 1.09× the earlier Bloodline build. Validated POST measured 0.67× and the guarded order measured 0.62×. POST also ran slower in the initial matrix (0.94×). It now checks JSON key uniqueness before typed decoding. A dedicated parser profile would be needed to separate the cost of that check from scheduler noise. The guarded result changed direction between runs (1.15× initially). There is no evidence here for a general dispatch speedup.

The repeat began under a one-minute host load average of 36.03 on 14 logical CPUs. The previous build's guarded p99 was 3.58 ms and the new build's was 32.56 ms in this run. Treat the latency ranges and relative rates as shared-host observations. Use an idle dedicated host for release thresholds.

The final repeat covered 22,509,770 measured requests across 81 trials. Automatic metrics delivered 0.72× bare throughput and logging with sampled tracing delivered 0.89×. Neither was active in the application or route-count matrices. At 10,000 routes the repeat measured 0.61× the prior build, with a wide 31,523–116,263 req/s range. The initial run measured 1.04× at that size. This is insufficient evidence for a scaling claim.

The tested framework snapshot corresponds to `5b24d89`. Separate catalog and sample-handler changes landed in the shared checkout during this work. The harness pins the sample handlers to `352f4ab` for both builds so those edits do not change the measured comparison. To reproduce the exact framework snapshot in a checkout containing this report, extract the library from `5b24d89` into a disposable copy before running the build.

First-response measurements from the current driver include curl process startup.
