# Two-route comparison with Blust

See [per-route ranges and percentiles](RESULTS.md) and [all five rounds](runs.tsv). The [published table](https://github.com/amragaey/blust/tree/18c4009b44c66e1880827f2dd3f7b24e55fa1c11/bench/results) was measured on an M4 Max. These local results use an M4 Pro. Compare frameworks within each run.

| Framework | Language | Plaintext req/s | JSON req/s | JSON p99 ms | RSS MiB | First response ms |
|---|---|---:|---:|---:|---:|---:|
| Blust | Blood | 215,538 | 214,417 | 0.50 | 2.3 | 9 |
| Bloodline | Blood | 212,428 | 206,694 | 0.47 | 2.4 | 10 |
| Axum | Rust | 173,136 | 179,248 | 0.45 | 3.9 | 8 |
| Gin | Go | 152,098 | 141,714 | 0.95 | 17.0 | 9 |
| Fastify | Node | 119,955 | 114,679 | 1.05 | 100.9 | 68 |
| Hono | Node | 118,693 | 111,379 | 1.08 | 97.6 | 47 |
| Express | Node | 84,834 | 78,778 | 1.55 | 100.5 | 58 |
| FastAPI | Python | 34,231 | 24,308 | 5.13 | 48.6 | 168 |

Bloodline served **0.96× Blust**, **1.15× Axum**, **1.80× Fastify** and **2.62× Express** JSON throughput on the same machine. Blust led both throughput medians. Bloodline’s JSON p99 was 0.47 ms versus 0.50 ms for Blust. Across 14.5 million measured requests the load generator recorded zero transport failures and zero non-2xx responses. The [Bloodline fixture](../../sample/comparison.blood) uses chained response writers and a positional ID capture.

See the [previous implementation](https://github.com/skyvis-my/bloodline/tree/49188dd/bench/comparison) and the [integration experiments](../next/RESULTS.md). Host load changed between runs. These measurements cannot isolate the contribution of any one optimization.

## Reproduce

Use a disposable checkout of the pinned source. Run from the Bloodline repository root with port 18090 free. Both Bloodline and Blust use Blood 0.0.25. The local toolchains were Rust 1.96.0, Go 1.27.5, Node 25.9.0 and Python 3.13.18. Upstream locks pin Axum 0.8.9, Gin 1.13.0, Fastify 5.12.10, Hono 5.0.6, Express 5.3.0 and FastAPI 0.128.8.

```sh
work=$(mktemp -d)
git clone https://github.com/amragaey/blust.git "$work/blust"
git -C "$work/blust" checkout --detach 18c4009b44c66e1880827f2dd3f7b24e55fa1c11
b=$work/blust/bench
mkdir -p "$b/.deps/bin"
blood pkg fetch
blood build --release sample.comparison.main -o "$b/.deps/bin/bloodline"
(cd "$work/blust" && blood pkg fetch && blood build --release benchblust.main -o "$b/.deps/bin/blust")
(cd "$b/rust" && cargo build --release --locked)
(cd "$b/go" && go build -trimpath -ldflags='-s -w' -o ../.deps/bin/go-gin ./gin)
(cd "$b/node" && npm ci --ignore-scripts --no-audit)
(cd "$b/python" && uv venv -p 3.13 .venv && uv pip sync requirements.txt)
python3 -I bench/comparison/prepare.py "$work/blust"
python3 -I "$b/compare.py" 1 1024 64
python3 -I "$b/compare.py"
cat "$b/results/RESULTS.md"
```

[The adapter](prepare.py) checks the upstream harness hash, selects the seven frameworks, adds [Bloodline](../../sample/comparison.blood) and prints progress. The upstream C load generator and request loop are unchanged. The preliminary smoke run checks all servers and primes executable caches. The five measured rounds rotate server order, launching one process at a time. No CPU affinity is imposed. Gin uses GOMAXPROCS=1 and Axum uses a single-thread runtime.

Each server returns `Hello, World!` at GET / and parses ID 42 for GET /users/42 before serializing Ada's record. The harness checks bodies before load and counts transport failures and non-2xx statuses during load. Each route gets 5,000 warmup requests followed by 200,000 measured requests per round, or 50,000 for FastAPI. The closed-loop client uses 64 keep-alive connections over IPv4 loopback. These are public routes with logging off. Bloodline retains its normal response protections. Headers and runtime versions differ.

Use `python3 bench/comparison/summary.py` to regenerate medians from the saved TSV. JSON p99 is the median of five per-round p99s. Memory is process RSS sampled after JSON load, not peak usage. First response includes process startup and a readiness probe at roughly 5 ms intervals. This cannot resolve small startup differences reliably. No TLS, database, authentication or large bodies are involved.
