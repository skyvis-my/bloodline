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
