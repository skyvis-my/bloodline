# Eight frameworks on two public routes

On 30 December 2026 (Malaysia time), [Bloodline 0.4.0 (58111662)](https://github.com/skyvis-my/bloodline/commit/58111662a3d38edfd770632f9c45967456eb1bb4) served **134,905 JSON requests/s** and **185,708 plaintext requests/s** on an Apple M4 Pro. The median JSON p99 was **2.69 ms**.

| Framework | Language | Plaintext req/s | JSON req/s | JSON p99 ms | RSS MiB | First response ms |
|---|---|---:|---:|---:|---:|---:|
| Blust | Blood | 183,286 | 181,683 | 1.43 | 2.2 | 8 |
| Bloodline | Blood | 185,708 | 134,905 | 2.69 | 2.5 | 7 |
| Axum | Rust | 162,900 | 134,684 | 1.94 | 4.0 | 7 |
| Gin | Go | 109,644 | 116,674 | 1.67 | 16.9 | 9 |
| Fastify | Node | 102,241 | 102,931 | 1.48 | 101.0 | 109 |
| Polka | Node | 95,515 | 85,853 | 2.82 | 86.3 | 39 |
| Hono | Node | 94,951 | 73,261 | 4.57 | 97.6 | 63 |
| Express | Node | 80,229 | 69,033 | 2.87 | 100.2 | 66 |

All 16 million measured requests completed with zero reported transport failures or non-2xx responses. These are five-round medians on a shared machine. Check the ranges before interpreting small differences.

[Trial ranges and latency](RESULTS.md) · [Raw measurements](runs.tsv) · [Environment](env.jsonl) · [Bloodline fixture](../../examples/sample/benchmarks/comparison.blood)

Two earlier runs used the previous revision, `e8c63b79`. The [first run](initial/runs.tsv) completed all measurements before a script edit interrupted report generation ([environment](initial/env.jsonl)). The [second run](pre-release/runs.tsv) completed the full workflow ([environment](pre-release/env.jsonl)). The table above uses only the fresh 0.4.0 run. Host load varied between runs, so these results cannot isolate the effect of the release.

## How does Bloodline compare with Elysia?

The [four-route application test](../http/774f749/RESULTS.md) used a different client and three rounds. Bloodline led Elysia on the greeting, user lookup and creation routes. Elysia led on the guarded order. Compare rates within each experiment.

This run rebuilt Bloodline with Blood 0.0.26 and installed the Node fixtures from their lockfiles. It reused local Blust, Axum and Gin release binaries. Their exact build revisions were not independently verified. See the [previous five-round comparison](https://github.com/skyvis-my/bloodline/tree/e8c63b79c7c740726752a4a9a2070143c1cf53d9/bench/comparison) for the earlier measurements.

## Reproduce

Use the checkout containing this report. Run from the Bloodline repository root with clang, curl, Rust, Go, Node and port 18090 free. Build Bloodline with Blood 0.0.26 and use the upstream toolchain pin (0.0.25) for Blust. Upstream locks pin Axum 0.8.9, Gin 1.13.0, Fastify 5.12.10, Hono 5.0.6 and Express 5.3.0. The Bloodline DX lock pins Polka 0.5.2.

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
npm ci --prefix bench/dx --ignore-scripts --no-audit
BLUST_DIR="$work/blust" sh bench/comparison/run.sh bench/local/comparison
```

The Blood runner uses the C load generator from the pinned Blust checkout. The [older FastAPI comparison](https://github.com/skyvis-my/bloodline/tree/469ce8b3/bench/comparison) used FastAPI instead of Polka.

The wrapper builds a fresh Bloodline release binary outside the peer checkout. It writes `runs.tsv` and `env.jsonl` to a new directory and generates `summary.md` and `RESULTS.md` only after the matrix passes validation. For parity alone, run `BLUST_DIR="$work/blust" sh bench/comparison/run.sh bench/local/check --check`.

The five measured rounds rotate server order and launch one process at a time. No CPU affinity is imposed. Gin uses GOMAXPROCS=1 and Axum uses a single-thread runtime.

Each server returns `Hello, World!` at GET / and parses ID 42 for GET /users/42 before serializing Ada's record. The harness checks bodies before and after load and counts transport failures and non-2xx statuses during load. Each route gets 5,000 warmup requests followed by 200,000 measured requests per round. The archived FastAPI fixture used 50,000 measured requests. The closed-loop client uses 64 keep-alive connections over IPv4 loopback. These are public routes with logging off. Bloodline retains its normal response protections. Headers and runtime versions differ.

Use `sh bench/report.sh comparison bench/comparison` to regenerate medians from the saved TSV. JSON p99 is the median of five per-round p99s. Memory is process RSS sampled after JSON load, not peak usage. First response includes server startup, a readiness probe at roughly 5 ms intervals and curl process startup in the current driver. This cannot resolve small startup differences reliably. No TLS, database, authentication or large bodies are involved.
