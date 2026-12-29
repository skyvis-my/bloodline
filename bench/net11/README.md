# Bloodline and ASP.NET Core 11 Minimal API

This comparison uses the public [two-route fixture](../../examples/sample/benchmarks/comparison.blood) and the [guarded order fixture](../../examples/sample/benchmarks/dx.blood). The [Minimal API](Program.cs) runs the corresponding routes in separate modes. Each server returns plaintext at `/`, parses an unsigned ID and serializes Ada at `/users/42`, and checks a demo member header before looking up the string ID at `/orders/42`. The role header is a test fixture only.

## Method

Apple M4 Pro, 14 CPU cores, 24 GiB, macOS 27.3.1 arm64. Blood 0.0.25, .NET SDK 11.0.101, ASP.NET Core 11.0.1 on Kestrel, framework-dependent Release with default JIT and GC. Logging off. No CPU affinity or thread limits on either server. This measures whole processes, not throughput per core.

One fresh server per route and round. After an untimed parity pass, four rounds alternate which server goes first. The driver checks status, body, media type, nosniff and guarded no-store before and after load, including missing users, missing orders and denied access. JSON comparisons ignore formatting. Other headers and framing can differ. Each launch gets 3 seconds of warmup and 5 seconds of measurement with wrk 4.2.0, two threads and 32 keep-alive connections over IPv4 loopback. Concurrent builds competed for CPU during testing. The driver records host load averages at each launch. Treat these as shared-host observations. No TLS, database, real authentication or remote network.

The table reports medians across four launches and the full throughput range. p99 is the median of per-run wrk p99s. Ready measures launch to the first verified response with 2 ms polling, after executable caches have been primed. RSS is sampled once after load, not peak memory. wrk checks socket errors and counts HTTP responses outside 200–399, without validating individual bodies during load.

## Reproduce

Run from the repository root with ports 18090 and 18485 free and .NET 11 on PATH. The archived source pins the Bloodline build independently of local edits. Use an unused output directory.

```sh
mkdir -p bin
src=$(mktemp -d)
git archive f8b977c5be35c5a0179ba8303552bfcf7c3cbdef | tar -x -C "$src"
root=$PWD
(
  set -e
  cd "$src"
  blood pkg fetch
  blood build --release sample.comparison.main -o "$root/bin/net11-bloodline"
  blood build --release sample.dx.main -o "$root/bin/net11-orders"
)
(cd bench/net11 && dotnet build -c Release)
sh bench/run.sh new-results --net11
sh bench/report.sh net11 new-results
```

## Results

[Raw warmup and measured runs](results/runs.jsonl) · [Summary source](../harness/reports/report_http.blood)

| GET | Server | Median req/s | Range | p99 ms | Ready ms | RSS MiB |
|---|---|---:|---:|---:|---:|---:|
| `/` | Bloodline | 124,319 | 52,580–164,861 | 20.445 | 9.1 | 1.6 |
| `/` | .NET 11 | 104,779 | 49,271–158,532 | 12.635 | 149.0 | 75.5 |
| `/users/42` | Bloodline | 154,939 | 99,531–201,798 | 5.193 | 4.7 | 1.7 |
| `/users/42` | .NET 11 | 117,675 | 69,963–139,711 | 6.460 | 155.8 | 95.6 |
| `/orders/42` | Bloodline | 153,357 | 132,789–195,586 | 6.303 | 7.1 | 2.3 |
| `/orders/42` | .NET 11 | 138,712 | 119,876–153,024 | 2.945 | 112.6 | 86.8 |

15,833,597 measured requests. No socket errors or non-2xx/3xx responses reported by wrk.

Bloodline led throughput in all four paired JSON and guarded rounds. Plaintext split two rounds each. The median guarded p99 was lower on .NET. The wide ranges, particularly for plaintext, make the exact margins uncertain. These results do not predict performance on a dedicated host.

For parity only, append `--check` to the run command. The current driver includes curl process startup in its readiness measurements.
