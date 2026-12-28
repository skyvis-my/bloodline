# Reproduce the API edit benchmark

Run from the checkout root with Blood 0.0.25, Clang and curl. The peer runs also use Node and Bun with the packages pinned under `bench/dx`. All fixtures listen at `127.0.0.1:18487`. Keep that port free and choose a new output directory for each run.

```sh
(cd bench/dx && npm ci --ignore-scripts)
blood run bench/dx/features/edits.blood -- /tmp/bloodline-edits
blood run bench/dx/features/edits.blood -- --report /tmp/bloodline-edits
blood run bench/dx/features/edits.blood -- --report bench/dx/features/results
```

The suite measures Bloodline, Elysia, Express, Fastify, Hono, Koa, Polka, tinyhttp, itty-router, H3 and hapi. Each lane first uses the original bound of 10. Timed rounds then use 8, 12, 7, 11 and 9, rotating the first framework each round. Bloodline snapshots the starter and rebuilds its edited application. Elysia, Express, Fastify, Hono and Koa load edited fixture files. Polka, tinyhttp, itty-router, H3 and hapi share a fixture that accepts the bound at startup. The archived report uses the cohort recorded in the historical results.

Each trial captures preparation, readiness and the same 18 protected contract checks after public health. The suite checks response status, JSON, media type, `Cache-Control` and `X-Content-Type-Options`. It tests both the current maximum and the original boundary. Bloodline's OpenAPI schema is checked separately before the unchanged restart control. The report validates the complete trial matrix and reports median milliseconds and ranges. The raw results and per-process logs are kept in the output directory.

## Iteration modes

### Save to live response

Run `sh tests/hot_reload.sh /tmp/bloodline-hot` with a new output path. This tests literal handling, then runs the actual development watcher with `--hot` and requires five executable reuses. For separate HTTP connections, use `blood run bench/dx/features/edits.blood -- /tmp/bloodline-hot-fresh --hot --fresh`.

The initial build serves the original bound of 10 before timing. Each timer starts before writing the edited Blood source. It includes polling, settling, slot extraction, restart, waiting for the matching OpenAPI schema, health and all 18 protected checks. A previous worker cannot satisfy the new schema. The resulting `hot.jsonl` is separate from the full rebuild report. The watcher log records builds and reuse. The hot lane does not run the unchanged restart control.

On Darwin arm64 with Blood 0.0.25, the five edits took a median of **82.8 ms** (75.2–95.4 ms) with [connection reuse](hot-results/reuse/hot.jsonl) and **65.6 ms** (56.6–67.1 ms) with [fresh connections](hot-results/fresh/hot.jsonl). The [ordinary rebuild lane](hot-results/rebuild/runs.jsonl) recorded **864.2 ms** (829.0–1194.0 ms) with schema verification outside its timer. Each run passed all 19 checks per edit. These samples describe warm numeric edits on one machine. They do not establish a latency guarantee or a preference between connection policies.

### Native handler changes and cold builds

Run these separately, each with a new output directory.

```sh
blood run bench/dx/features/edits.blood -- /tmp/bloodline-handlers --handlers
blood run bench/dx/features/edits.blood -- /tmp/bloodline-cold --cold
blood run bench/dx/features/edits.blood -- /tmp/bloodline-resident-edits --resident
blood run bench/dx/features/edits.blood -- /tmp/bloodline-logic-edits --logic
```

The macOS resident run uses the [resident demo](../../../guides/DX_WORKFLOWS.md#reload-a-handler-in-a-resident-process) and the same five GET computations. Each timed interval includes compiling, publishing and loading the library, waiting for the changed response and checking all 19 cases. Outside the timer, the harness uses `lsof` to verify the listener PID is unchanged and checks OpenAPI. Run `sh tests/resident_reload.sh` separately for failed builds, recovery and host invalidation.

The `--logic` lane uses the same timer, expressions, listener and checks with only the typed lookup in a separate Blood workspace. The host owns HTTP and serialization. Run `sh tests/resident_reload.sh --logic` for recovery and invalidation.

The handler and resident lanes poll the edited GET over a native loopback socket, requiring status 200, the expected content length and the exact body. A connection error during a swap triggers another poll. The timer still includes the save, this probe, curl health verification and the full protected cases. Initial watcher setup has a separate 90-second limit. The first host and library builds are untimed. Cold trials retain their original timer. Earlier handler results used a curl process per poll, so use [compare.sh](../toolchain/compare.sh) to compare two compiler builds with the same probe.

The handler run warms the real `dev --reload --hot` watcher at a fixed quantity limit. Each timed save changes the GET handler computation using arithmetic, branching, or parsing. The probe waits for the expected authenticated response before checking health and the protected cases. The expected IDs are 43, 44, 42, 46 and 47. The cold run starts the timer before each native development build with a new `--db` directory, a new output executable and `BLOOD_DAEMON=0`. Package fetch and workspace setup happen first. Installed dependencies, host object caches and OS caches remain available. Both timers end after all 19 HTTP checks. OpenAPI is verified separately.

| Darwin arm64, Blood 0.0.25 | Median | Range across five trials |
| --- | ---: | ---: |
| [Handler edits with a new workspace per build](native-results/before/handlers.jsonl) | 5,632 ms | 3,473–14,634 ms |
| [Handler edits with a persistent workspace](native-results/after/handlers.jsonl) | 725 ms | 610–1,162 ms |
| [Cold compiler store](native-results/cold/cold.jsonl) | 3,576 ms | 2,819–4,485 ms |

Every trial passed the HTTP checks and missed 200 ms. Machine load varied between runs. The samples cover five handler changes in one application. They cannot establish a general speedup. Separate compiler profiles show [3,547 ms checking a fresh store](native-results/cold/profile.txt) and [589 ms for an incremental native build](native-results/after/incremental-profile.txt), before HTTP startup. The latter profile used a direct arithmetic edit outside the watcher.

### Other modes

```sh
blood run bench/dx/features/edits.blood -- /tmp/bloodline-edit-check --bloodline-only --check
blood run bench/dx/features/edits.blood -- /tmp/bloodline-edit-rules --rules
blood run bench/dx/features/edits.blood -- /tmp/bloodline-edit-dev --interactive
blood run bench/dx/features/edits.blood -- /tmp/bloodline-edit-pairs --client-pairs
blood run bench/dx/features/edits.blood -- /tmp/bloodline-edit-fresh --bloodline-only --fresh
blood run bench/dx/features/edits.blood -- /tmp/bloodline-edit-feedback --feedback --rounds 1
```

- `--check` runs only the original bound and its restart. Use `--check --bloodline-only --scratch DIRECTORY` with an existing directory to keep the generated workspace.
- `--rules` builds Bloodline once. Each trial writes and reads a configuration file and passes the resulting bound as a startup argument. `--interactive` uses that same configuration path and accepts one integer from 1 to 999999999 per line. EOF completes the run.
- `--client-pairs` alternates fresh and reusable connections for twenty pairs on a single live Bloodline server. `--fresh` applies a fresh connection to each request in a normal run.
- `--feedback` edits the application and its focused test together. It runs `blood check api` before `blood test api` in one temporary workspace without opening a listener. `--rounds 1` measures one edit. `--source CHECKOUT` selects an alternate library snapshot. Trial JSON and medians go to `feedback.jsonl` and `summary.json`.
- `--contracts` runs the [untimed contract suite](CONTRACTS.md) through its own entry point.
