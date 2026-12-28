# Two-route comparison with Blust

See [per-route ranges and percentiles](RESULTS.md) and [all five rounds](runs.tsv). The [published table](https://github.com/amragaey/blust/tree/18c4009b44c66e1880827f2dd3f7b24e55fa1c11/bench/results) was measured on an M4 Max. These local results use an M4 Pro. Compare frameworks within each run.

| Framework | Language | Plaintext req/s | JSON req/s | JSON p99 ms | RSS MiB | First response ms |
|---|---|---:|---:|---:|---:|---:|
| Blust | Blood | 198,440 | 201,395 | 0.61 | 2.3 | 9 |
| Bloodline | Blood | 188,566 | 192,496 | 0.62 | 2.4 | 9 |
| Axum | Rust | 165,852 | 166,758 | 0.47 | 4.0 | 9 |
| Gin | Go | 127,629 | 127,260 | 1.08 | 16.8 | 9 |
| Fastify | Node | 113,437 | 103,400 | 0.98 | 101.2 | 80 |
| Hono | Node | 110,957 | 101,646 | 0.97 | 98.0 | 51 |
| Express | Node | 78,218 | 74,049 | 1.40 | 100.6 | 63 |
| FastAPI | Python | 34,282 | 23,526 | 3.47 | 48.9 | 292 |

Bloodline ranked second for both throughput medians. Its JSON rate was 4.4% below Blust and 15.4% above Axum. Axum had the lowest JSON p99. Bloodline and Blust had overlapping trial ranges, and the machine had a load average of 10.8 at the end of the run. All 14.5 million measured requests completed without reported transport or status errors.

## Reproduce

Use a disposable checkout of the pinned source. Run from the Bloodline repository root with port 18090 free. This uses Blood 0.0.23 for Bloodline and 0.0.25 for Blust. The local toolchains were Rust 1.96.0, Go 1.27.5, Node 25.9.0 and Python 3.13.18. Upstream locks pin Axum 0.8.9, Gin 1.13.0, Fastify 5.12.10, Hono 5.0.6, Express 5.3.0 and FastAPI 0.128.8.

```sh
export BLOOD25=/absolute/path/to/blood-0.0.25/blood
work=$(mktemp -d)
git clone https://github.com/amragaey/blust.git "$work/blust"
git -C "$work/blust" checkout --detach 18c4009b44c66e1880827f2dd3f7b24e55fa1c11
b=$work/blust/bench
mkdir -p "$b/.deps/bin"
blood pkg fetch
blood build --release sample.comparison.main -o "$b/.deps/bin/bloodline"
(cd "$work/blust" && "$BLOOD25" pkg fetch && "$BLOOD25" build --release benchblust.main -o "$b/.deps/bin/blust")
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
