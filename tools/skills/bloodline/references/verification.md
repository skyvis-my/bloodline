# Framework checkout verification

Apply these paths only in the Bloodline repository that contains them. Use the consuming application's entry point and test scripts elsewhere.

| Change | Check |
|---|---|
| Route registration or exposure | Run `blood run sample.inventory.main`. Review method, path, owner, policy and hooks against tests/routes.txt. Keep the negative fixture under tests deliberately invalid. |
| Framework or sample | Run `sh tests/verify.sh` for the tests, check, lint, release build, inventory diff and negative compile test. |
| HTTP behavior | Build with `sh bench/build.sh`, then run `sh bench/run.sh <unused-output-dir> --check`. This compiles the synthetic parity fixture. Use sample.main to verify default denial. |
| Logging, spans or guard defaults | Follow bench/dx/README.md to install pinned dependencies. Run `sh bench/dx/check.sh` for loopback checks and OTLP decoding. |
| Performance | Use bench/README.md for core, scale and payload experiments, or bench/dx/README.md for peer, shortcut and telemetry experiments. Run serially, keep raw output in a new directory and recompute summaries from it. |

The core and peer suites differ in route work, connection count and runtime. Compare within the same matrix. Separate response allocation counters from load measurements. The telemetry microbenchmark uses a null sink, so label the cost accordingly. Report ranges and errors as well as medians. Retain historical evidence.

For the three-route API use `sh bench/dx/features/run.sh <unused-output-dir> --bloodline-only`. For the full comparison install the pinned peers with `npm ci --ignore-scripts --prefix bench/dx` and omit `--bloodline-only`. The driver compares the [common scenarios](../../../../bench/dx/features/CONTRACTS.md) and replays generated contract cases. See [benchmark setup](../../../../bench/dx/README.md) for route chains and upload checks.
