# Seven frameworks on two public routes

On 31 December 2026 (Malaysia time), [Bloodline 0.5.0 development build](https://github.com/skyvis-my/bloodline/commit/893035e0ac0d4f38766667cb0a174d5f2fcd1655) served **192,396 JSON requests/s** and **195,826 plaintext requests/s** on an Apple M4 Pro. The median JSON p99 was **0.64 ms**.

| Framework | Language | Plaintext req/s | JSON req/s | JSON p99 ms | RSS MiB | First response ms |
|---|---|---:|---:|---:|---:|---:|
| Blust | Blood | 199,010 | 195,010 | 0.62 | 2.2 | 5 |
| Bloodline | Blood | 195,826 | 192,396 | 0.64 | 2.5 | 6 |
| Axum | Rust | 177,870 | 168,603 | 0.63 | 3.9 | 5 |
| Gin | Go | 129,317 | 126,286 | 1.00 | 16.9 | 6 |
| Fastify | Node | 112,914 | 108,560 | 1.15 | 100.5 | 73 |
| Hono | Node | 110,184 | 107,299 | 1.15 | 97.3 | 47 |
| Express | Node | 84,680 | 77,765 | 1.55 | 100.3 | 58 |

All 14 million measured requests completed without reported transport failures or non-2xx responses. Each value is the median of five rounds. Bloodline’s JSON throughput ranged from 184,168 to 196,432 requests/s. Blust’s range was 188,882 to 196,571. The 1.4% gap between their medians was small relative to the variation across rounds.

[Trial ranges and latency](RESULTS.md) · [Raw measurements](runs.tsv) · [Environment](env.jsonl) · [Bloodline fixture](../../examples/sample/benchmarks/comparison.blood)

## How the runner checks machine load

Before each round the runner waits if the one-minute load average exceeds 0.60 times the online CPU count. It checks again every 10 seconds. On this 14-CPU host the limit was 8.40. The five readings were 3.02, 4.11, 6.12, 5.95 and 6.43. No round needed to wait. Other activity can still affect a round after it starts.

## What changed since the previous run?

The [earlier run on 31 December](https://github.com/skyvis-my/bloodline/tree/2338018edaca8461f20a4c5b5ffbe1662fc2f85c/bench/comparison) recorded 184,664 JSON and 177,537 plaintext requests/s for Bloodline. The new medians are 4.2% and 10.3% higher. Both runs used Blood 0.0.28. Dispatch, the comparison server’s event loop and host load changed, so these differences cannot be attributed to dispatch alone.

The [comparison server](../../examples/sample/benchmarks/comparison.blood) now uses `http.serve_on_signals` with default HTTP settings to drain on termination, as the Blust fixture does. The previous run used `http.serve`. Bloodline still sends `X-Content-Type-Options: nosniff` and `X-Frame-Options: SAMEORIGIN` on both responses.

Bloodline’s first response took 435 ms on its first launch and 5–6 ms on the other four. The table includes every launch. Measure repeated cold starts separately when startup latency matters.

## How does Bloodline compare with Elysia?

The [application benchmark](../http/893035e/RESULTS.md) covers a greeting, user lookup, validated creation and a guarded order. It uses wrk and three trials per case. Compare frameworks within each workload.

## Reproduce

Use the checkout containing this report. The run rebuilt Bloodline and the load generator and reused the existing Blust, Axum and Gin release binaries. Their exact source revisions were not independently verified. The [file checksums](peers.sha256) identify those binaries, the C client source and the three Node entry points. Run from the Bloodline repository root with clang, curl, Rust, Go, Node and port 18090 free. Build Bloodline with Blood 0.0.28 and use the upstream toolchain pin (0.0.25) for Blust. Upstream locks pin Axum 0.8.9, Gin 1.13.0, Fastify 5.12.10, Hono 5.0.6 and Express 5.3.0.

```sh
work=$(mktemp -d)
git clone https://github.com/amragaey/blust.git "$work/blust"
git -C "$work/blust" checkout --detach 18c4009b44c66e1880827f2dd3f7b24e55fa1c11
b=$work/blust/bench
mkdir -p "$b/.deps/bin"
blood pkg fetch
(cd "$work/blust" && blood pkg fetch && blood build --release benchblust.main -o "$b/.deps/bin/blust")
(cd "$b/rust" && cargo build --release --locked)
(cd "$b/go" && go build -trimpath -ldflags='-s -w' -o ../.deps/bin/go-gin ./gin)
(cd "$b/node" && npm ci --ignore-scripts --no-audit)
mkdir -p bench/local
out=$(mktemp -d "$PWD/bench/local/comparison.XXXXXXXX")
BLUST_DIR="$work/blust" sh bench/comparison/run.sh "$out/results"
```

The Blood runner uses the C load generator from the pinned Blust checkout.

The wrapper builds a fresh Bloodline release binary outside the peer checkout. It writes `runs.tsv` and `env.jsonl` to a new directory and generates `summary.md` and `RESULTS.md` only after the matrix passes validation. For parity alone, run `BLUST_DIR="$work/blust" sh bench/comparison/run.sh bench/local/check --check`.

The five measured rounds rotate server order and launch one process at a time. No CPU affinity is imposed. Gin uses GOMAXPROCS=1 and Axum uses a single-thread runtime.

Each server returns `Hello, World!` at GET / and parses ID 42 for GET /users/42 before serializing Ada's record. The harness checks bodies before and after load and counts transport failures and non-2xx statuses during load. Each route gets 5,000 warmup requests followed by 200,000 measured requests per round. The closed-loop client uses 64 keep-alive connections over IPv4 loopback. These are public routes with logging off. Bloodline retains its normal response protections. Headers and runtime versions differ.

Use `sh bench/report.sh comparison bench/comparison` to regenerate medians from the saved TSV. JSON p99 is the median of five per-round p99s. Memory is process RSS sampled after JSON load, not peak usage. First response includes server startup, a readiness probe at roughly 5 ms intervals and curl process startup in the current driver. This cannot resolve small startup differences reliably. No TLS, database, authentication or large bodies are involved.

## Isolate dispatch and serialization

The [in-process benchmark](../../examples/sample/benchmarks/comparison_micro.blood) runs the same Bloodline routes and handlers as the socket comparison. It checks both response bodies, `nosniff` and `SAMEORIGIN` before timing. Each request has a single Host field, matching the loopback client.

```sh
mkdir -p bench/local
run=$(mktemp -d "$PWD/bench/local/dispatch.XXXXXXXX")
blood build sample.comparison_micro.main --release -o "$run/dispatch"
"$run/dispatch" > "$run/dispatch.tsv"
```

The `dispatch` cases start with a parsed request and include route matching, handler execution and response policy. The `wire` cases also serialize each HTTP response into a reused buffer. Neither includes network I/O. Divide each batch’s nanoseconds, allocations and bytes by its request count. Use the median of five measured batches after warmup. Alternate the release builds with the same fixture when comparing revisions.
