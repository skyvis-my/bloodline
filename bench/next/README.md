# Bloodline integration benchmarks

Run these experiments from the repository root on macOS with Blood 0.0.25. Use loopback only. Reserve ports 18090 and 18481 through 18496 and 18501 through 18510. Do not run suites in parallel. Read the linked guides for fixture installation and the exact parity checks.

- [Guarded endpoint](../dx/README.md) compares the same authorized response across eleven implementations. The micro run includes a bounded worker with 1% OTLP sampling and an access event attempted for every request. The null device consumes output. Throughput alone cannot establish delivery under load.
- [Development loop](../dx/features/README.md) changes a quantity limit five times on each stack and checks the live API after each restart. The policy-only fixture uses the standard health handler and `serve_pair`. It does not require member data in the handler.
- [Middleware](../dx/chains/README.md) varies route check count and includes rejected requests.
- [Multipart](../dx/uploads/README.md) measures buffered, streaming and private storage separately. The storage fixture runs an additional router admission step.
- [Public routes](../comparison/README.md) uses the same pinned upstream Blust checkout and built peers. Set `BLUST_DIR` to that disposable checkout. The Bloodline fixture now uses chained response writers. This suite checks payloads before load.
- [Core](../README.md) covers Bloodline, plain Blood and Elysia across four routes.

After building dependencies in those guides, run the following with a fresh output directory. The build phase also verifies live observability output independently of timing.

```sh
out=$(mktemp -d)
sh bench/next/run.sh "$out" build edit feedback comparison guarded chains upload concurrent core scale payload
```

The recorded concurrent command used the original harness name `concurrent.py`. It is now `pool_load.py` so that Python servers can import the standard library’s concurrent package. No measurement logic changed.

The concurrent test samples server RSS and verifies exact byte counts. It records overlapping client intervals, which include time queued at the listener. A separate integration test holds back the end of a request until a second transfer finishes, to distinguish concurrent service from a serial queue.

The benchmark uses simulated identities and no external storage service. Results describe these fixtures and this host. They do not establish safe production capacity or compare authenticated production deployments.

Read the [integrated results](RESULTS.md). Run `python3 bench/next/verify.py` to recompute summaries and check the recorded trial grids offline. The evidence contains raw client output and JSON records. Checkout prefixes in command arguments are represented by `.`. The initial core and public runs are retained separately because the framework was still being integrated. The repeat used the completed route implementation.
