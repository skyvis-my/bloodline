# Reproduce the API development benchmark

Use the Bloodline v0.2.0 tree or newer with Blood 0.0.23, Clang, Node, Bun, Python 3.13 and uv. Run from the repository root. The fixtures use simulated membership and synthetic data on loopback port 18487 only.

```sh
cd bench/dx
npm ci --ignore-scripts
uv venv -p 3.13
uv pip sync requirements.txt
cd features
../.venv/bin/python run.py new-run
../.venv/bin/python report.py new-run
../.venv/bin/python report.py results
```

Choose a new directory on each run. Add `--check` to run.py for the initial contract only. The driver creates temporary workspaces under bench/dx to resolve its pinned Node packages. The Bloodline workspace comes from the development skill. The driver replaces the starter's application and removes its unrelated examples before fetching its locked dependencies. Setup time and dependency installation are excluded.

## What changed

A code edit replaces the single maximum quantity literal in each source file. Every stack first serves a maximum of 10. Five timed rounds replace it with 8, 12, 7, 11 and 9, in that order. Each round shuffles framework order with a generator seeded once with 20261228. The driver waits for the previous process to exit before starting the next one. It refuses a busy port.

For each edit, time starts before the file write. Bloodline uses a fresh dev build with the existing Blood store. Node, Bun and Uvicorn load updated source in a new process. Python bytecode writes are disabled. The harness polls for a successful public health response every 2 ms after connection refusals. It then completes 18 protected requests sequentially, checking status, decoded JSON, media type, nosniff and no-store. Timing ends at the final check, before teardown and before the separate OpenAPI checks. The unchanged control repeats startup and the 19 checks using the same files and binary.

## Contract

- Public GET /health responds with ready without a role.
- GET /orders/42 returns a JSON ID. A different ID returns 404. Anonymous and guest requests return 403 before lookup.
- POST /orders accepts a positive integer quantity up to the current limit. Valid requests return 201 and echo only quantity. The original boundary of 10 must change behavior as the limit changes.
- Both a missing role with valid input and a guest role with malformed JSON return 403. Authorized malformed input, missing quantity, a numeric string, a boolean, a fractional value, zero, a negative number and one above the limit return a generic 422.
- For FastAPI and Litestar the runner separately checks the generated request schema after each edit. Schema checks use a member request. No other fixture installs a schema generator.

The corpus does not define all JSON number representations, media types, method behavior, body caps, authentication, global error handling or persistence. The fixtures are benchmark programs, not deployment templates.
