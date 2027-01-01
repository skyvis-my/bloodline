# Contributing to Bloodline

Write developer tools, test clients and benchmark drivers in Blood. Keep shell wrappers thin and comparison dependencies separate from the library. Run `sh tests/native_only.sh` to catch accidental Python dependencies.

Use Blood 0.0.29 from the repository root. Keep the library independent of the fixtures. Put a feature's schema, guard, handlers and registration together. Cover accepted and rejected requests in an in-memory `http.call_req` test. Check that unrelated routes are unaffected.

Keep a test when a plausible mistake would fail it and no other test would. Name the mistake before adding a case. When consolidating tests, move any unique assertions into the retained scenario. Keep distinct execution contexts when they exercise different behavior.

Use `blood test` during development. For the full check run `sh tests/verify.sh`. It runs shared library tests once in the root workspace, then targets the generated API and installed extensions in their own workspaces, and finishes with the bounded security gate.

The verification script fetches dependencies, runs tests, checks and lints the workspace, builds the sample, compares its route inventory and checks that a public group rejects a member-only handler. It also generates a standalone app from tools/skills/bloodline and tests and builds it. CI invokes the same script. Review the guard and hook columns before deliberately changing [the snapshot](tests/routes.txt). Keep the invalid fixture's extension so it only participates in the isolated negative build.

For wire changes run `sh bench/build.sh` followed by `sh bench/run.sh bench/local/check --check`. Use a new output directory and free loopback ports 18481–18483. Keep benchmark contracts equivalent and report any intentional differences. Follow the [benchmark guide](bench/README.md) for performance changes. Include raw runs and ranges and preserve prior evidence. Explain any new package capability. Keep original contributions compatible with [MIT](LICENSE).

For changes to defaults or telemetry, install the [comparison environment](bench/dx/README.md), then run `sh bench/dx/check.sh` at the root with ports 18481 and 18485 free. This verifies the live default sample, captured log and OTLP records, the single-GET shortcut and peer fixtures. Reproduce the full measurements separately on an idle machine.

Run `sh tests/tools.sh` for CLI, starter generation, watch mode, policy review, generated contract vectors and the loopback OTLP forwarder. It builds the traced fixture for end-to-end correlation. Keep ports 18481 and 18485 free and run this suite separately from load tests. See the [benchmark guide](bench/next/README.md) for matched reruns.
