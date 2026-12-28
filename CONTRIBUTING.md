# Contributing to Bloodline

Use Blood 0.0.23. Run commands from the root. Keep the library independent of the fixtures and sample. Place a feature's schema, handlers and mount together. Keep policy explicit at registration. Add a failing in-memory `http.call_req` test before changing behavior. Include a rejected input and check that unrelated routes are unaffected.

```sh
blood pkg fetch
blood test
blood check
blood lint
mkdir -p bin
blood build sample.main --release -o bin/bloodline
blood build plain.main --release -o bin/plain
```

For wire changes, install the pinned comparison dependencies with `sh bench/build.sh` and run `python3 bench/run.py bench/my-check --check`. Use an unused output directory and free loopback ports 18481–18483. Keep benchmark contracts equivalent and report any intentional differences. For performance changes include fresh raw runs and variance following [REPORT.md](REPORT.md). Leave earlier evidence intact. Explain any added package capability and keep original contributions compatible with [MIT](LICENSE).
