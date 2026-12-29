# Bloodline and AdonisJS edit benchmark

Run from the repository root on a machine with Blood 0.0.25, Clang, Node, npm and curl. Keep port 18487 free. Each command that runs servers needs a new output directory.

```sh
(cd bench/dx/adonis && npm ci --ignore-scripts)
blood run bench/dx/features/edits.blood -- --contracts --adonis /tmp/orders-contracts
blood run bench/dx/features/edits.blood -- --adonis /tmp/orders-edits
blood run bench/dx/features/edits.blood -- --report /tmp/orders-edits
blood run bench/dx/features/edits.blood -- --report bench/dx/adonis/results
```

The [Bloodline fixture](../features/bloodline.blood) and [AdonisJS fixture](orders.mjs) implement a protected order lookup and a validated write. Both use a synthetic role header. AdonisJS uses its HTTP server factory, application container, router, body parser and VineJS. The fixture starts without database providers or a frontend. Bloodline uses its single unsigned field adapter. These results describe the two fixtures and exclude application scaffolding, installation, full TypeScript checking and SDK regeneration.

## Recorded run

On Darwin arm64 with Node 25.9.0, AdonisJS Core 7.7.2 and Blood 0.0.25, both fixtures passed all 17 baseline cases and the 27 shared required scenarios. The four comparison probes returned 422 for text and absent content types and 404 for unknown paths on both fixtures. DELETE on a GET path returned 405 on Bloodline and 404 on AdonisJS.

After a warmup the harness changed the maximum quantity five times, alternating which fixture went first. Times are medians in milliseconds. The full edit ends after live checks. Restart uses an unchanged build. Each column has its own median.

| Fixture | Nonempty lines | Write and build | First start | Checks | Full edit | Restart |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Bloodline | 20 | 460.9 | 323.9 | 8.6 | 792.8 | 6.0 |
| AdonisJS | 37 | 9.0 | 112.6 | 13.8 | 134.8 | 113.8 |

[Raw timings](results/runs.jsonl) · [Environment](results/env.jsonl) · [Baseline](results/baseline.jsonl) · [Scenarios](results/contracts.jsonl)

Run the same workload before attributing changes to a compiler or framework. The comparison measures a quantity edit. It does not time authorization design, replay-safe mutations, human debugging or client maintenance.
