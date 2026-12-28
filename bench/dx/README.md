# Guarded endpoint comparison

The eleven fixtures are independent loopback applications. The ten peers cover common Node, Bun, ASGI and WSGI choices. The selection covers several runtime and middleware styles without ranking market share. Each fixture accepts a synthetic role for local testing only. Never use the demo header as an identity provider.

From the project root with ports 18481 and 18485 free, install the pinned dependencies, build and run the comparisons serially.

```sh
sh bench/dx/build.sh
blood build sample.main --release -o bin/sample
cd bench/dx
npm ci --ignore-scripts
uv venv -p 3.13
uv pip sync requirements.txt
.venv/bin/python verify.py
.venv/bin/python run.py new-results
.venv/bin/python run.py new-micro --micro
.venv/bin/python run.py new-quick --quick
.venv/bin/python report.py new-results new-micro new-quick
```

Run `.venv/bin/python report.py` to summarize the checked-in records. The driver refuses to reuse a directory. Use `--check` on any run to exercise parity only. Logging and OTLP output in the micro trials go to the null device. The functional verifier checks captured output separately. External delivery, buffering, rotation and storage are outside the measurement.

## Contract

GET /orders/42 with the member fixture returns a 200 JSON order. Without the fixture it returns 403. A member requesting order 43 receives 404. A guest requesting 43 receives 403. All four cases require application/json, nosniff and no-store. The driver compares decoded JSON values. Whitespace, incidental headers and transfer framing differ between servers.

## Measurement

One process at a time. One initial parity launch and three fresh launches per implementation. Each launch must serve a correct order before the timer stops, then pass all four cases. Random order within each round uses seed 20261228. Each timed launch warms for one second and runs wrk for three seconds with two threads and 32 keep-alive connections on the successful request. The harness checks another success afterwards. It rejects socket errors or unexpected status counts. It does not check every body during load.

Lines count nonblank application source lines. Bytes count UTF-8 source including whitespace. Both exclude dependency manifests, compilation, driver and command-line configuration. The Python apps use a shared Uvicorn command. Flask additionally uses a WSGI adapter. JavaScript includes the listener call. Readiness includes process and runtime startup, application initialization and HTTP polling, excluding installation and compilation. RSS is the median of per-run maxima sampled every 250 ms. Latency and throughput are medians of three per-run values. These proxies cannot measure onboarding time or establish an overall developer experience winner.

The micro control builds a temporary workspace from this source, removing only the empty-header shortcut. The second path uses the shortcut. The third adds access logging, local IDs and a response request ID. The sampled and traced variants also accept validated parent context and format OTLP/JSON spans at 1% and 100% respectively. The quick run measures the shorter entry point separately.
