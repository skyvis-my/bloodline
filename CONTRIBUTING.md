# Contributing to Bloodline

Use Blood 0.0.25 from the repository root. Keep the library independent of the fixtures. Put a feature's schema, guard, handlers and registration together. Cover accepted and rejected requests in an in-memory `http.call_req` test. Check that unrelated routes are unaffected.

```sh
blood test
sh tests/verify.sh
```

The verification script fetches dependencies, runs tests, checks and lints the workspace, builds the sample, compares its route inventory and checks that a public group rejects a member-only handler. It also generates a standalone app from skills/bloodline and tests and builds it. CI invokes the same script. Review the guard and hook columns before deliberately changing [the snapshot](tests/routes.txt). Keep the invalid fixture's extension so it only participates in the isolated negative build.

For wire changes run `sh bench/build.sh` followed by `python3 bench/run.py bench/local/check --check`. Use a new output directory and free loopback ports 18481–18483. Keep benchmark contracts equivalent and report any intentional differences. Follow the [benchmark guide](bench/README.md) for performance changes. Include raw runs and ranges and preserve prior evidence. Explain any new package capability. Keep original contributions compatible with [MIT](LICENSE).

For changes to defaults or telemetry, install the [comparison environment](bench/dx/README.md), then run `sh bench/dx/check.sh` at the root with ports 18481 and 18485 free. This verifies the live default sample, captured log and OTLP records, the single-GET shortcut and peer fixtures. Reproduce the full measurements separately on an idle machine.

Run `sh tests/tools.sh` for CLI, starter generation, watch mode, policy review, generated contract vectors and the loopback OTLP forwarder. It builds the traced fixture for end-to-end correlation. Keep ports 18481 and 18485 free and run this suite separately from load tests. See the [benchmark guide](bench/next/README.md) for matched reruns.
