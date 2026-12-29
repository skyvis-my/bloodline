# Multipart, cookies and nested routing

See the [latest rerun](../../next/workloads/uploads.md) and the [concurrent streaming test](../../next/workloads/concurrent.md). The following measurements describe the earlier implementation.

[All measurements](RESULTS.md) · [Upload samples](results/uploads.jsonl) · [Cookie output](results/cookies.jsonl) · [Route output](nesting-results/wrk.jsonl) · [Environment](results/env.jsonl)

On 28 December 2026, three shuffled loopback rounds ran on an Apple M4 Pro with 24 GiB of memory and macOS 27.3.1. Use the results to choose a local implementation. The ten existing comparison apps are a fixed sample of frameworks, without a market-share ranking.

- For a 100 MiB file, buffered Bloodline took **24.93 ms** versus **36.48 ms** for Blust using the same parser. That is 32% less median elapsed time. Elysia took 19.19 ms.
- Bloodline's dedicated streaming counter took **25.12 ms** with **2.4 MiB** sampled process RSS. Buffered Bloodline used 240.2 MiB. The separate private file sink took 52.05 ms at 2.3 MiB including file sync, publication, a size and mode check, and removal. Only this last row commits an application object.
- Unsigned cookie throughput reached **268,746 requests/s** for Bloodline and **215,642** for Blust. At ten prefixes Bloodline recorded 190,207 requests/s and Blust 210,309. Trial ranges overlap for both comparisons, and Bloodline's cookie rate varied from 176,274 to 289,989 requests/s.
- All 210 measured transfers passed the response checks. There were no reported socket or non-success HTTP errors in 60 measured wrk windows or their warmups. No application error rates under overload were measured.

## What ran

Bloodline and [Blust 0.3.1](https://github.com/amragaey/blust/tree/18c4009b44c66e1880827f2dd3f7b24e55fa1c11) use Blood 0.0.25. The [lockfile](blust/package.lock) pins the source. Both used release builds. The Blust fixture imports Bloodline's multipart and header parser into an isolated namespace at build time because this revision has no equivalent multipart helper. Routing and response differences remain. The upload comparison cannot isolate framework overhead.

The other apps are Elysia 2.0.0-rc.13 on Bun 1.5.0, Express, Fastify, Hono and Koa on Node 25.9.0, and Django, FastAPI, Flask, Litestar and Starlette on Python 3.13.18 with Uvicorn. See the [parent JS versions](../package.json) and [upload adapters](package.json).

**Upload** — Each round starts a fresh process per configuration, verifies readiness, performs a 1 KiB warmup, then sends five ascending sizes over separate connections. One local Python client sends fixed-length multipart bodies in 64 KiB blocks with a repeated binary pattern. Except for the storage fixture, every transfer must return HTTP 200 and the exact decimal file length. The storage fixture checks a generated object key and its file. The [integration test](../../../tests/integration/store.blood) additionally checks exact bytes and cleanup on malformed data and disconnect. Reported time includes client and loopback work. MiB/s is payload divided by total time. Three samples per size support a median and range, not a tail latency estimate.

**Memory** — RSS is the median of each trial's highest observed process RSS during the last upload. Sampling starts before the request, repeats approximately every 2 ms and ends after completion. Earlier requests in the same process affect it. Short spikes can be missed. It excludes the load generator, separate processes and filesystem cache outside the server process. This is neither an allocation count nor a per-file memory delta.

**Different implementations** — Bloodline and Blust buffer and inspect offsets. Express uses Multer memory storage. Hono and Elysia read file size from form objects. Fastify and Koa consume chunks. Flask uses a counting sink through a WSGI adapter. Django uses its upload handlers. FastAPI, Litestar and Starlette read back parsed files and may spool to disk. Only successful inputs were matched. Type restrictions, limits and malformed-input handling vary. The two dedicated Bloodline receivers serve one connection at a time with no ordinary router or cookie middleware. Their results do not establish concurrency capacity.

**Cookies and depth** — Each run uses wrk 4.2.0 with two threads, 16 connections, one second of warmup and one second of measured traffic. The cookie test runs after uploads. It verifies missing-cookie denial and a successful theme read with Secure, HttpOnly, SameSite=Lax and Path=/. Some peers emit a static header, including Blust. Bloodline formats it through the cookie helper. There is no signing, CSRF or login in this test. Readiness measures launch through the first successful health request with 5 ms polling.

The depth test alternates binary order by round and shuffles depths identically within each pair. Both check a simulated member header and parameter 42. The [preflight records](nesting-results/checks.jsonl) require 200 with body `ok` or 403 without a role. Bloodline composes nested features with one inherited guard. Blust mounts a reusable router at each full prefix and checks the role inside its handler. This measures matched path depth with one authorization decision. It does not time ten independent middleware calls. The [chain experiment](../chains/README.md) covers those. Reported p50 and p99 are medians of the three wrk percentiles. Short trials, shared-host load, runtime warmup and differences in HTTP headers limit precision.

## Run the current suite

Use Blood 0.0.25, wrk, npm, Node and Bun. Run from the repository root with unused loopback ports 18490–18494 and 18501–18510. Polka, tinyhttp, itty-router, h3 and Hapi replace the five Python applications in the historical measurements. The Blood client sends the same fixed-length multipart fixture and samples process RSS with `ps` at the beginning and end of each request and at 50 ms intervals during longer transfers.

```sh
(cd bench/dx && npm ci --ignore-scripts)
(cd bench/dx/uploads && npm ci --ignore-scripts)
sh bench/dx/uploads/build.sh
dest=$(mktemp -d)
sh bench/dx/bench.sh uploads "$dest/check" --check
sh bench/dx/bench.sh nesting "$dest/nesting"
sh bench/dx/bench.sh uploads "$dest/results"
sh bench/dx/bench.sh report uploads "$dest/results" "$dest/nesting"
```

The harness requires new output directories. Validate and regenerate the historical tables with `sh bench/dx/bench.sh report uploads bench/dx/uploads/results bench/dx/uploads/nesting-results`.

For concurrent streaming, build `sample.concurrent.main` and run `sh bench/dx/bench.sh pool new-pool bin/concurrent --clients 16 --mib 100 --trials 3`. The native client records half-closed uploads, readiness and recovery, an overlap probe, per-client outcomes and sampled process RSS.
