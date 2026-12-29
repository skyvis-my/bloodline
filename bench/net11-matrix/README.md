# Bloodline vs .NET 11 Minimal API

[Native driver rerun](native/RESULTS.md) · [Rerun conditions](native/README.md)

[Measured results](RESULTS.md) · [Build records](results/builds.jsonl) · [Public endpoints](results/public) · [Additional workloads](results/extra)

## Reproduce on macOS arm64

Run from the repository root with Blood 0.0.25, .NET SDK 11.0.101 (ASP.NET Core 11.0.1), Xcode command line tools, wrk 4.2.0, curl and sqlite3. Allow more than 1,024 file descriptors and reserve loopback ports 18090, 18481, 18485 and 18520. The fixtures use synthetic records, a demo role header and temporary SQLite storage.

```sh
set -e
export B=$(mktemp -d)
export D=$(command -v dotnet)
output=$(mktemp -d)/matrix
(cd bench/net11-matrix && sh prepare.sh)
sh bench/run.sh "$output" --matrix
cp "$B/builds.jsonl" "$output/"
(cd bench/net11-matrix && blood run --release build.blood -- scaffold "$output")
sh bench/report.sh matrix "$output" > "$output/RESULTS.md"
sh bench/report.sh chart "$output" > "$output/chart.html"
echo "$output"
```

Append `--check` to the run command and use a fresh output directory for the untimed contracts, telemetry, approvals and staged connections. Use `--matrix-ramp` to run only the staged connections. Regenerate the archived report directly with `sh bench/report.sh matrix bench/net11-matrix/results | diff - bench/net11-matrix/RESULTS.md`.

## How to read the data

The machine was an Apple M4 Pro with 14 cores and 24 GiB RAM on macOS 27.3.1. Other work ran concurrently. Each measurement records host load, raw wrk text, cumulative server CPU time in seconds and RSS in KiB. Server processes run serially without affinity or thread limits. The load generator shares the host. No TLS or remote network. Do not combine these results with the earlier [two-server run](../net11/README.md).

- **blood** builds the release fixtures from commit `842b244d92d763271e2c8b209a661bb34dd1515a`. Extra Blood files and the SQLite binding are installed in an isolated copy.
- **jit** and **aot** publish the same C# source with the slim builder, explicit JSON source generation and default runtime thread settings. JIT requires the installed shared runtime. AOT is a native executable. Sizes count top-level publish files excluding debug symbols. Bloodline size counts the release executable. None count system libraries.
- **Builds** use fresh project directories after package restore. Compiler and OS caches are warm. The edit replaces Ada with Eve, then the original source is restored and rebuilt for testing. Each timing is a single observation. Lines count nonblank application code in the two-route source file, excluding manifests. Scaffold time measures the CLI creating a new workspace, excluding restore. The native Bloodline CLI scaffolds the current checkout and records its file count. The historical scaffold used the original CLI from the fixture commit. The .NET web template starts with a minimal app. Neither CLI timing nor source length measures human implementation time.
- **HTTP** uses one fresh server per cell, 2 s warmup and 4 s measurement, except the 60 s sustained run. wrk uses two threads, or one for a single connection. Unless labeled otherwise, concurrency is 32, except payloads and SQLite at 8. Successful public responses are checked before and after load. wrk reports socket errors and HTTP statuses outside 200–399. Individual bodies during load are not inspected.
- **Readiness** measures launch through the initial response, including curl process startup in the current driver. Compare within a workload. CPU s/M is the increase in the server process's cumulative CPU seconds per million completed responses, including all its threads and excluding wrk. RSS is a process snapshot. Sustained data includes approximately one sample per second, which cannot establish long-term leak behavior.
- **Route count** uses literal GET routes and requests the last one. The probe also checks the first and first absent route. **Payload** generates and serializes one new JSON string per response, verifying exact decoded content and wire body length. These are response tests, not upload parsing.
- **Approvals** exercise role and resource denial, a valid operation, alias replay, changed input, stale revision, and invalid input. The wrk load replays a seeded success. The separate sequential test advances 300 revisions and checks every result and ETag. The current sequential timing includes curl process startup for each revision. The .NET fixture implements the measured subset with a lock and saved strings. Bloodline additionally performs contract, fingerprint and workflow work. This measures the two implementations, not equivalent general-purpose stores.
- **SQLite** uses the same [C function](workloads/db.c) via static linkage in Blood and a shared library in C#. Each HTTP POST locks a single connection, begins an immediate transaction, increments and reads a counter, commits, then returns the value. The runner verifies the persisted count, allowing up to eight in-flight commits at each wrk shutdown. This measures a serialized local WAL workload, not a remote database or ORM.
- **Observability** compares the guarded order endpoint with instrumentation off (dx), JSON access events with generated IDs (logged), and those events plus a full OTLP/JSON span per request (traced). The runner verifies emitted JSON and matching trace IDs separately, then discards both output streams during load. The .NET example formats a fixed route and span directly. No collector or network export is measured.

## Interpreting variability

The starting order rotates across the three public rounds. Telemetry has three rounds because host load changed substantially in the first pass. The two follow-ups group modes by server and rotate their order. Compare their ranges before attributing a throughput change to instrumentation. Other sweeps are single measurements. This is a local exploratory suite, not a capacity estimate.

The burst test starts wrk afresh for each warmup and measurement. Nominal concurrency is a client setting. The separate ramp check opens 32 connections at a time, validates the first response on each, then checks ten additional GETs per connection with the entire pool open. It measures connection handling, not throughput. No OS settings were changed.

The summary requires all cells, including the staged checks, and reports socket errors separately for warmup and timed phases. The benchmark intentionally retains affected samples.
