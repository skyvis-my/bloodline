# Framework checkout verification

Apply these paths only in the Bloodline repository that contains them. Use the consuming application's entry point and test scripts elsewhere.

| Change | Check |
|---|---|
| Route registration or exposure | Run `blood run sample.inventory.main`. Review method, path, owner, policy and hooks against tests/routes.txt. Keep the negative fixture under tests deliberately invalid. |
| Framework or sample | Run `sh tests/verify.sh` for the tests, check, lint, release build, inventory diff and negative compile test. |
| HTTP behavior | Build with `sh bench/build.sh`, then run `python3 bench/run.py <unused-output-dir> --check`. This compiles the synthetic parity fixture. Use sample.main to verify default denial. |
| Logging, spans or guard defaults | Follow bench/dx/README.md to install pinned dependencies. Run `sh bench/dx/check.sh` for loopback checks and OTLP decoding. |
| Performance | Use bench/README.md for core, scale and payload experiments, or bench/dx/README.md for peer, shortcut and telemetry experiments. Run serially, keep raw output in a new directory and recompute summaries from it. |

The core and peer suites differ in route work, connection count and runtime. Compare within the same matrix. Separate response allocation counters from load measurements. The telemetry microbenchmark uses a null sink, so label the cost accordingly. Report ranges and errors as well as medians. Retain historical evidence.

For the three-route contract use `python3 bench/dx/features/run.py <new-dir> --bloodline-only --check`. To explore quantity limits use `--interactive` and enter one positive integer per line. Restart the command after editing code. The live checks include a schema probe outside the timed interval. The full gate also exercises stalled telemetry pipes and listener failure. It uses loopback ports 18487 and 18488.

For route chain work run `sh bench/dx/chains/build.sh`, then from bench/dx/chains use `python3 run.py <new-directory> --check` after installing the pinned peers. For load and edit series follow that folder's README. Keep the explicit membership baseline separate from the number of extra checks.

Run the untimed API regression matrix from bench/dx/features with `../.venv/bin/python -O run.py <new-dir> --contracts` and `../.venv/bin/python -O contract_report.py <new-dir>`. The main gate runs the Bloodline cases automatically. See CONTRACTS.md for shared expectations and peer-specific observations.
