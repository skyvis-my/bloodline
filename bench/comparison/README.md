# Eight frameworks on two public routes

On 29 December 2026, Bloodline [774f749](https://github.com/skyvis-my/bloodline/commit/774f7491d03fc38b8712975b06243b01ec7eff0f) ranked second of eight for both JSON and plaintext throughput on an Apple M4 Pro. Blust led throughput. Axum had the lowest JSON p99 at 0.48 ms, followed by Bloodline at 0.50 ms and Blust at 0.59 ms.

| Framework | Language | Plaintext req/s | JSON req/s | JSON p99 ms | RSS MiB | First response ms |
|---|---|---:|---:|---:|---:|---:|
| Blust | Blood | 222,395 | 211,754 | 0.59 | 2.3 | 7 |
| Bloodline | Blood | 199,011 | 199,771 | 0.50 | 2.5 | 7 |
| Axum | Rust | 167,466 | 164,465 | 0.48 | 4.0 | 7 |
| Gin | Go | 134,368 | 128,681 | 1.06 | 16.9 | 7 |
| Fastify | Node | 128,552 | 124,019 | 0.88 | 100.8 | 84 |
| Hono | Node | 117,768 | 115,057 | 0.95 | 97.6 | 47 |
| Polka | Node | 123,324 | 100,513 | 1.14 | 86.1 | 35 |
| Express | Node | 85,891 | 78,156 | 1.42 | 100.6 | 60 |

Bloodline delivered 0.94× Blust, 1.21× Axum, 1.55× Gin, 1.61× Fastify, 1.74× Hono, 1.99× Polka and 2.56× Express JSON throughput. The five Bloodline rounds ranged from 156,118 to 229,333 JSON requests/s. Blust ranged from 173,296 to 250,996. These ranges overlap on a shared machine. All 16 million measured requests completed with zero reported transport failures or non-2xx responses.

[Trial ranges and latency](RESULTS.md) · [Raw measurements](runs.tsv) · [Environment](env.jsonl) · [Bloodline fixture](../../examples/sample/benchmarks/comparison.blood)

## How does Bloodline compare with Elysia?

The [four-route application test](../http/774f749/RESULTS.md) used a different client and three rounds. Bloodline led Elysia on the greeting, user lookup and creation routes. Elysia led on the guarded order. Compare rates within each experiment.

This run used the existing local Blust, Axum and Gin release binaries and rebuilt Bloodline. The current Node fixture set includes Polka. See the [earlier FastAPI run](https://github.com/skyvis-my/bloodline/tree/469ce8b3/bench/comparison) for the previous lineup.

## Reproduce

Use a disposable checkout of the pinned source. Run from the Bloodline repository root with clang, curl, Rust, Go, Node and port 18090 free. Both Bloodline and Blust use Blood 0.0.25. Upstream locks pin Axum 0.8.9, Gin 1.13.0, Fastify 5.12.10, Hono 5.0.6 and Express 5.3.0. The Bloodline DX lock pins Polka 0.5.2.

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
npm ci --prefix bench/dx --ignore-scripts --no-audit
out="$work/comparison"
BLUST_DIR="$work/blust" sh bench/run.sh "$out" --comparison
sh bench/report.sh comparison-detail "$out" > "$out/RESULTS.md"
```

The Blood runner uses the pinned upstream C load generator with eight fixtures. The current comparison adds Polka. The archived comparison includes FastAPI 0.128.8 on Python 3.13.18. Add `--check` and use a fresh output directory for parity only. The five measured rounds rotate server order and launch one process at a time. No CPU affinity is imposed. Gin uses GOMAXPROCS=1 and Axum uses a single-thread runtime.

Each server returns `Hello, World!` at GET / and parses ID 42 for GET /users/42 before serializing Ada's record. The harness checks bodies before load and counts transport failures and non-2xx statuses during load. Each route gets 5,000 warmup requests followed by 200,000 measured requests per round. The archived FastAPI fixture used 50,000 measured requests. The closed-loop client uses 64 keep-alive connections over IPv4 loopback. These are public routes with logging off. Bloodline retains its normal response protections. Headers and runtime versions differ.

Use `sh bench/report.sh comparison bench/comparison` to regenerate medians from the saved TSV. JSON p99 is the median of five per-round p99s. Memory is process RSS sampled after JSON load, not peak usage. First response includes server startup, a readiness probe at roughly 5 ms intervals and curl process startup in the current driver. This cannot resolve small startup differences reliably. No TLS, database, authentication or large bodies are involved.
