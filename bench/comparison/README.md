# Seven frameworks on two public routes

On 30 December 2026 (Malaysia time), [Bloodline 0.4.0](https://github.com/skyvis-my/bloodline/commit/0515354c046712d82924afd5dc1587690c729bd5) served **166,899 JSON requests/s** and **178,285 plaintext requests/s** on an Apple M4 Pro. The median JSON p99 was **1.03 ms**.

| Framework | Language | Plaintext req/s | JSON req/s | JSON p99 ms | RSS MiB | First response ms |
|---|---|---:|---:|---:|---:|---:|
| Blust | Blood | 167,776 | 171,269 | 1.02 | 2.2 | 7 |
| Bloodline | Blood | 178,285 | 166,899 | 1.03 | 2.5 | 8 |
| Axum | Rust | 156,204 | 146,403 | 1.30 | 4.1 | 9 |
| Gin | Go | 113,058 | 108,671 | 1.66 | 17.1 | 12 |
| Fastify | Node | 103,799 | 92,503 | 2.36 | 100.7 | 100 |
| Hono | Node | 97,589 | 82,771 | 3.38 | 97.8 | 63 |
| Express | Node | 72,695 | 71,833 | 2.21 | 100.5 | 85 |

All 14 million measured requests completed with zero reported transport failures or non-2xx responses. These are five-round medians on a shared machine.

[Trial ranges and latency](RESULTS.md) · [Raw measurements](runs.tsv) · [Environment](env.jsonl) · [Bloodline fixture](../../examples/sample/benchmarks/comparison.blood)

## How the runner checks machine load

The runner waits before starting and between rounds whenever the one-minute load average exceeds 0.60 times the online CPU count. It samples again every 10 seconds and resumes automatically. On this 14-CPU host the limit was 8.40. The five accepted readings were 5.23, 7.18, 7.45, 7.25, 8.16. The runner waited 90 seconds before round five. A separate uptime reading during that round reached 11.35. The checks control when each round starts, but contention can still affect measurements within a round.

## Why did JSON throughput change?

The [previous run](https://github.com/skyvis-my/bloodline/tree/25d92a2d2120a94841f596ce0052713cb74477c9/bench/comparison) started with a one-minute load average of 16.29 on 14 logical CPUs. In round one Bloodline served 192,502 JSON requests/s at 0.97 sampled server cores. By round five it served 79,577 at 0.48 cores. Plaintext fell to 79,214 requests/s, and both Blust and Axum fell below 100,000 JSON requests/s.

The [earlier seven-framework repeat](https://github.com/skyvis-my/bloodline/tree/b6b18e1936375f258edc45a138d21cc826bf5d8d/bench/comparison) started at a load average of 4.67 with unchanged Bloodline library and handler code. Bloodline’s median JSON rate rose from 134,905 to 205,196 requests/s. Median sampled server CPU rose from 0.75 to 0.96 cores and median p99 fell from 2.69 to 0.49 ms. The servers run one at a time, so removing one fixture changes the timing and rotation. The measurements are consistent with host contention, but cannot separate scheduling effects from other sources of variation. All five rounds count toward each median.

## How does Bloodline compare with Elysia?

The [four-route application test](../http/774f749/RESULTS.md) used a different client and three rounds. Bloodline led Elysia on the greeting, user lookup and creation routes. Elysia led on the guarded order. Compare rates within each experiment.

This run rebuilt Bloodline with Blood 0.0.26 and used the same Node fixtures as the prior run. It reused local Blust, Axum and Gin release binaries. Their exact build revisions were not independently verified. See the [previous five-round comparison](https://github.com/skyvis-my/bloodline/tree/e8c63b79c7c740726752a4a9a2070143c1cf53d9/bench/comparison) for the earlier measurements.

## Reproduce

Use the checkout containing this report. Run from the Bloodline repository root with clang, curl, Rust, Go, Node and port 18090 free. Build Bloodline with Blood 0.0.26 and use the upstream toolchain pin (0.0.25) for Blust. Upstream locks pin Axum 0.8.9, Gin 1.13.0, Fastify 5.12.10, Hono 5.0.6 and Express 5.3.0.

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
BLUST_DIR="$work/blust" sh bench/comparison/run.sh bench/local/comparison
```

The Blood runner uses the C load generator from the pinned Blust checkout.

The wrapper builds a fresh Bloodline release binary outside the peer checkout. It writes `runs.tsv` and `env.jsonl` to a new directory and generates `summary.md` and `RESULTS.md` only after the matrix passes validation. For parity alone, run `BLUST_DIR="$work/blust" sh bench/comparison/run.sh bench/local/check --check`.

The five measured rounds rotate server order and launch one process at a time. No CPU affinity is imposed. Gin uses GOMAXPROCS=1 and Axum uses a single-thread runtime.

Each server returns `Hello, World!` at GET / and parses ID 42 for GET /users/42 before serializing Ada's record. The harness checks bodies before and after load and counts transport failures and non-2xx statuses during load. Each route gets 5,000 warmup requests followed by 200,000 measured requests per round. The closed-loop client uses 64 keep-alive connections over IPv4 loopback. These are public routes with logging off. Bloodline retains its normal response protections. Headers and runtime versions differ.

Use `sh bench/report.sh comparison bench/comparison` to regenerate medians from the saved TSV. JSON p99 is the median of five per-round p99s. Memory is process RSS sampled after JSON load, not peak usage. First response includes server startup, a readiness probe at roughly 5 ms intervals and curl process startup in the current driver. This cannot resolve small startup differences reliably. No TLS, database, authentication or large bodies are involved.
