# Bloodline, plain Blood and Elysia 2 RC on loopback

> Archived v0.1.0 results. See the [implementation and rerun](RERUN.md) for the updated API and measurements.

The framework was named Rill during measurement. The archived files retain the original `rill` identifier. The summary displays it as `bloodline`.

On 28 December 2026, Bloodline served **5.1% to 29.9% more requests per second** than Elysia 2.0.0-rc.13 on Bun 1.5.0 across four small workloads. The largest difference was validated POST, where Bloodline also recorded a median trial p99 of 435 µs against 706 µs. These results apply to this machine, configuration and corpus.

Against plain Blood, Bloodline's median throughput changed by **+2.5%** for hello, **−2.3%** for ID, **+1.4%** for create and **+0.6%** for order. Only the ID route had non-overlapping native ranges. Its 5,357 req/s gap merits investigation. There is insufficient evidence to assign a fixed framework cost or claim a native speedup. The plain order trial that fell to 204,443 req/s is retained.

The host was an Apple M4 Pro with 14 cores and 24 GiB on macOS 27.3.1 arm64. Both native programs used Blood 0.0.23. All 42 contract checks passed. wrk 4.2.0 reported zero socket errors, timeouts or non-2xx/3xx responses across 36 measured trials and 36 warmups.

## Results

| Route | Server | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB |
|---|---|---:|---:|---:|---:|---:|---:|
| Hello | bloodline | 237,438 | 236,683–237,829 | 230 | 363 | 418 | 2.27 |
| Hello | plain | 231,742 | 230,765–239,118 | 245 | 371 | 424 | 2.30 |
| Hello | elysia | 221,051 | 218,332–221,666 | 238 | 408 | 529 | 65.27 |
| ID | bloodline | 227,335 | 226,946–228,855 | 267 | 376 | 439 | 2.28 |
| ID | plain | 232,692 | 231,357–233,887 | 238 | 371 | 435 | 2.33 |
| ID | elysia | 216,308 | 215,051–218,021 | 248 | 428 | 618 | 69.59 |
| Create | bloodline | 235,035 | 231,493–237,030 | 229 | 372 | 435 | 2.28 |
| Create | plain | 231,745 | 230,970–234,053 | 241 | 372 | 434 | 2.33 |
| Create | elysia | 180,921 | 178,928–186,015 | 321 | 462 | 706 | 76.80 |
| Order | bloodline | 229,351 | 224,695–232,193 | 251 | 369 | 443 | 2.27 |
| Order | plain | 227,954 | 204,443–234,342 | 253 | 370 | 447 | 2.31 |
| Order | elysia | 206,107 | 205,769–209,853 | 276 | 440 | 635 | 72.28 |

24,881,354 measured requests.

bloodline readiness median 2.97 ms, range 2.46–3.18 ms.
plain readiness median 2.96 ms, range 2.85–3.21 ms.
elysia readiness median 31.63 ms, range 30.69–33.03 ms.

## Reproduce

Use the versions in [the environment record](bench/results/env.jsonl), including curl, wrk with Lua support, and a Unix ps reporting RSS in KiB. From the checkout root, with ports 18481–18483 free, run

```sh
sh bench/build.sh
sh bench/run.sh bench/new-run
sh bench/report.sh core bench/new-run
sh bench/report.sh core bench/results
```

The runner requires a new output directory. Append `--check` to the runner command for parity only. The build uses release mode for both native binaries and the frozen Bun lockfile for the isolated TypeScript server. Elysia runs from source on Bun with its defaults. No separate AOT build. The registry's next tag pointed to beta.32 and rc pointed to **2.0.0-rc.13** at setup. This run uses the latter prerelease. The earlier project's results are excluded.

[Live parity](bench/results/parity.jsonl) covers 14 cases per implementation. Each checks status, exact body, media type excluding charset, and presence or absence of no-store. The four successful cases double as workloads. The other ten cover invalid input, missing routes, order lookup misses, and guard rejection including a malformed ID. The order route reads a demo role, supplies actor Ada, parses an ID, checks for order 42, serializes a total and sets cache policy. It has no external identity service or database. Blood sets the header after mapping, Elysia sets it while deriving context. These checks establish equivalent outcomes for the corpus only. JavaScript Number and Blood u64 have different ranges. Parser coercion, extra fields, 405 semantics and other HTTP edge cases may differ.

[Driver](bench/harness/run_http.blood) runs one server at a time. Each of three rounds visits hello, ID, create and order in that order, rotating the first server by round and route. Every server occupies every position once per route. Each cell starts a new process, polls GET / until it reads the expected response, warms the target for one second and measures it for three seconds with a separate wrk invocation. A final request checks the target again. All traffic uses IPv4 loopback, HTTP/1.1 keep-alive, four wrk threads and 64 connections. POST uses [the same Lua body](bench/post.lua) on all servers. The driver stops on reported socket errors or unexpected HTTP status counts. wrk does not verify individual bodies during load.

[Raw output](bench/results/wrk.jsonl) includes exact commands, warmups, RSS samples and wrk text. Each table entry uses the median of three trial statistics, including the per-run latency percentiles. RSS is the median of per-trial maximum server RSS sampled about every 250 ms. It excludes the client and can miss transient peaks. [Readiness](bench/results/startup.jsonl) includes process launch through the first successful HTTP response, one parity launch and 12 load launches per server. Polling sleeps 1 ms between refusals. Filesystem caches were warm and the measurement includes Python client overhead.

This is a short, single-machine comparison on a shared desktop. The client competes with servers for CPU. Three trials cannot establish significance or sustained memory behavior. The small response sizes and similar native rates may reflect a client or transport ceiling. The plain fixture keeps the same first-party router, JSON types and response work, with direct dispatch. Its difference from Bloodline includes callback dispatch, context handling and ownership costs together. Cross-runtime differences cannot isolate the framework alone.

## Design references

[Hono's guide](https://hono.dev/docs/) places routing, request context and middleware together. Bloodline keeps the native request available alongside a typed context. [Elysia's guide](https://elysiajs.com/table-of-content.html) separates validation, lifecycle hooks and context extension. Bloodline makes those boundaries visible in each slice. [Elysia's 2.0 announcement](https://elysiajs.com/blog/elysia-20.html) discusses compilation and footprint, which motivated measuring process readiness and RSS separately from throughput. Its published numbers do not enter these results.

## Ten ranked improvements

Ranking favors clarity, safe composition and ease of change. Evidence comes from the implementation and test corpus unless a measurement is cited. Impact is expected, and effort is relative to this prototype. None of these changes has a measured speedup.

| Rank | Change and evidence | Expected impact | Effort | Verification |
|---:|---|---|---|---|
| 1 | Bind a scope once per feature. Users repeats the same scope and omitting it on orders would remove its guard. | High. Make routes inherit the intended policy by construction. | M | Mount two protected routes and a public sibling. Check denied and allowed requests on all three. |
| 2 | Parameterize context by feature. The current actor defaults to an empty string. | High. Require an authenticated context for protected handlers. | L | Compile a valid mount and a negative fixture that omits the required guard. |
| 3 | Add a validated JSON helper accepting a domain validator. Create currently splits decoding and checks. | High. Centralize media type, shape and business failures. | M | Test wrong content type, numeric bounds, unknown keys, Unicode and malformed bodies. |
| 4 | Generate a route inventory from registration metadata. Today a reader follows mount calls across files. | High. Let agents find method, path, policy and owning slice together. | M | Snapshot the four routes and flag omitted guards or duplicate paths in CI. |
| 5 | Add named typed parameters. The default slot zero hides binding mistakes on nested routes. | High. Prevent accidental swaps of two numeric IDs. | M | Reverse two captures and assert extraction by name, including overflow and missing values. |
| 6 | Allow a custom fault mapper with optional field details. All validation failures currently look identical. | Medium. Improve client diagnostics while keeping stable codes. | M | Snapshot every fault and verify 405 Allow and no raw body disclosure. |
| 7 | Provide composable response helpers. Setting one header currently requires replacing the response in the order hook. | Medium. Reduce boilerplate and define hook ordering. | S | Check two ordered hooks on success, denial and handler failure. |
| 8 | Support a service-backed handler adapter. Stored callbacks cannot capture repositories or declare application effects. | High. Enable realistic stateful slices without globals. | L | Run one handler against an in-memory service and a failing test double. |
| 9 | Investigate avoiding the successful-response clone in run. The small workloads cannot price this copy separately. | Potentially high for large bodies. | M | Compare allocation counts, RSS and p99 for 1 KiB and 64 KiB payloads with identical bytes. |
| 10 | Extend the benchmark to larger route tables and a concurrency sweep. This run fixes four routes and 64 connections. | Medium. Identify saturation and distinguish noise from dispatch overhead. | M | Repeat at 1, 16, 64 and 256 connections with CPU sampling and longer randomized trials. |
