# Bloodline 0.3 development results · 28 December 2026

The [three-route fixture](../dx/features/bloodline.blood) shrank from 47 to 26 nonblank lines and from 1,966 to 1,407 bytes. The largest remaining delay is the first launch after a source rebuild. **The 200 ms source-edit goal remains open.**

## Running the tests

| Work | Before | After | Change |
|---|---:|---:|---:|
| Full local verification, median of three warm runs | 13.55 s | 9.51 s | 30% less time |
| 18 protected checks, 20 alternating pairs | 1.618 ms | 0.991 ms | 39% less time |
| Source edit through final check, five edits | 675.4 ms | 756.1 ms | 12% more time |

The [gate](../../tests/verify.sh) runs isolated starter, root, negative compilation and live contract workspaces concurrently. Each workspace serializes compiler commands. The starter is regenerated every run. Both release builds, checks, lints, route snapshot and type rejection remain. The gate now includes 21 workspace and 12 generated-workspace tests, with library overlap, a live schema check, a bind failure and 2,048 requests with unread telemetry pipes. Blood reused three root verdicts in the warm runs. Parallelism can cost more CPU and memory. [Timing records](../dx/features/optimized/verification.jsonl) include real, user and system seconds from `/usr/bin/time -p sh tests/verify.sh`. Run once to warm up and repeat three times on each revision. Intermediate parallel and stable-path runs exclude the final stalled-pipe test.

The [paired client test](../dx/features/paired/pairs.jsonl) alternated order on one live server. It isolates connection reuse from build and launch variation. Both modes check every status, JSON value, media type and security header. The public health probe runs separately. The [old source control](../dx/features/control/runs.jsonl) ran alone at 895c2c2. The new source measurements were interleaved with peers. A [separate fresh-connection series](../dx/features/fresh/runs.jsonl) took 455.3 ms end to end. Launch variation is large enough that the source difference cannot be attributed to the framework alone.

## Source edits across eleven frameworks

Medians in milliseconds except lines and bytes. Each program first served limit 10, then 8, 12, 7, 11 and 9. All 66 runs and their unchanged restarts passed 19 checks each. The schema check follows timing for Bloodline, FastAPI and Litestar. Each column has its own median. See [method and commands](../dx/features/README.md), [raw runs](../dx/features/optimized/runs.jsonl) and [environment](../dx/features/optimized/env.jsonl). This is the earlier cohort, with Elysia 2.0.0-rc.13, on one Apple M4 Pro. These are workflow measurements with synthetic authorization.

| Stack | Lines | Bytes | Write + build | Start | Checks | Total | Range | Restart | Recheck |
|---|---:|---:|---:|---:|---:|---:|---:|
| Elysia RC | 20 | 905 | 0.1 | 32.8 | 7.0 | 39.7 | 38.7–63.8 | 32.6 | 39.0 |
| Hono | 22 | 841 | 0.1 | 52.5 | 6.4 | 59.1 | 49.8–74.7 | 43.8 | 49.2 |
| Koa | 35 | 1002 | 0.2 | 74.1 | 6.0 | 80.6 | 62.8–92.9 | 54.6 | 60.4 |
| Express | 25 | 934 | 0.2 | 74.4 | 8.0 | 83.8 | 58.6–89.0 | 56.2 | 63.7 |
| Fastify | 26 | 1078 | 0.1 | 80.3 | 6.4 | 86.6 | 83.6–116.4 | 78.5 | 84.9 |
| Flask | 24 | 894 | 0.1 | 105.3 | 6.2 | 111.8 | 106.6–146.1 | 134.9 | 141.4 |
| Starlette | 30 | 1358 | 0.2 | 131.6 | 5.4 | 137.2 | 112.7–146.1 | 134.2 | 138.9 |
| Django | 39 | 1527 | 0.3 | 149.5 | 6.7 | 156.7 | 149.4–162.2 | 153.3 | 159.9 |
| Litestar | 24 | 1202 | 0.2 | 194.3 | 4.5 | 199.0 | 177.0–220.2 | 205.1 | 209.7 |
| FastAPI | 32 | 1181 | 0.3 | 205.3 | 6.5 | 211.5 | 207.6–234.7 | 199.7 | 205.4 |
| Bloodline | 26 | 1407 | 388.3 | 359.2 | 4.1 | 756.1 | 730.7–778.4 | 6.7 | 9.8 |

Peer medians across ten stacks, excluding Bloodline, were 25.5 lines and 99.2 ms per edit.

**Configuration edits** took [6.74 ms median](../dx/features/rules/runs.jsonl) after a 1.73 s initial build and check. A 29-line variant loads the bound from an argument. The driver writes and reads the new configuration, launches the compiled app, runs health plus 18 protected requests and separately verifies the schema. It repeats the checks on a restart. The quoted time excludes schema inspection, teardown and the second launch. This workflow only works for the exposed setting. General source changes still require compilation.

## What changed in the framework

- A typed pair composes health and a second feature without manual mount dispatch. Larger apps still use explicit mounts. The starter denies unknown identities and keeps documentation private.
- A required unsigned JSON field carries its inclusive bounds through validation and OpenAPI. The handler runs after authorization and validation. Duplicate keys, malformed JSON and out-of-range numbers are rejected. This workload ignores extra properties. The current fixture sets `allow_unknown: true` explicitly to preserve that behavior.
- App.openapi groups registered methods and names path captures. Pair can expose it publicly by explicit opt-in. It omits CONNECT and cannot infer arbitrary callbacks, custom status mapping, identity schemes or response models. The tests inspect the generated contract and do not certify general OpenAPI conformance.
- [Buffered delivery](../../SECURITY.md#optional-buffered-delivery) moves serialization and normal writes onto one worker. The queue is bounded and lossy. The stalled-output experiment verifies responsiveness. No throughput improvement or durable delivery is claimed.
