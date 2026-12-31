# Seven frameworks on two public routes

On 31 December 2026 (Malaysia time), [Bloodline 0.5.0 development build](https://github.com/skyvis-my/bloodline/commit/eeeb5157d72b618a962c216fec8890e9196c29b1) served **184,664 JSON requests/s** and **177,537 plaintext requests/s** on an Apple M4 Pro. The median JSON p99 was **0.71 ms**.

| Framework | Language | Plaintext req/s | JSON req/s | JSON p99 ms | RSS MiB | First response ms |
|---|---|---:|---:|---:|---:|---:|
| Blust | Blood | 190,955 | 187,292 | 0.67 | 2.2 | 5 |
| Bloodline | Blood | 177,537 | 184,664 | 0.71 | 2.4 | 5 |
| Axum | Rust | 174,459 | 161,556 | 0.64 | 3.9 | 5 |
| Gin | Go | 133,449 | 126,268 | 0.97 | 17.1 | 6 |
| Fastify | Node | 108,988 | 105,925 | 1.15 | 100.8 | 74 |
| Hono | Node | 108,300 | 102,429 | 1.20 | 97.2 | 47 |
| Express | Node | 82,139 | 74,651 | 1.63 | 100.2 | 60 |

All 14 million measured requests completed without reported transport failures or non-2xx responses. Each value is the median of five rounds. Bloodline’s JSON throughput ranged from 160,047 to 187,764 requests/s. Blust’s range was 166,124 to 191,646. The 1.4% gap between their medians was small relative to the variation across rounds.

[Trial ranges and latency](RESULTS.md) · [Raw measurements](runs.tsv) · [Environment](env.jsonl) · [Bloodline fixture](../../examples/sample/benchmarks/comparison.blood)

## How the runner checks machine load

Before each round the runner waits if the one-minute load average exceeds 0.60 times the online CPU count. It checks again every 10 seconds. On this 14-CPU host the limit was 8.40. The five readings were 4.65, 5.08, 5.76, 5.82 and 5.70. No round needed to wait. Other activity can still affect a round after it starts.

## What changed since the previous run?

The [30 December comparison](https://github.com/skyvis-my/bloodline/tree/e6acecc81c81b797c4176f0adc9a121b113ed002/bench/comparison) recorded 166,899 JSON requests/s and a 1.03 ms p99 for Bloodline. This run used Blood 0.0.28 and started each round under lower host load. The runs cannot isolate a framework speedup. Plaintext throughput was similar at 178,285 and 177,537 requests/s.

Bloodline’s first response took 301 ms on its first launch and 5–6 ms on the other four. The table includes every launch. Measure repeated cold starts separately when startup latency matters.

## How does Bloodline compare with Elysia?

The [application benchmark](../http/eeeb515/RESULTS.md) covers a greeting, user lookup, validated creation and a guarded order. It uses wrk and three trials per case. Compare frameworks within each workload.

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
