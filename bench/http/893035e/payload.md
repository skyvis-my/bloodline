# Response allocations and throughput

On 31 December 2026, the mutable response writer served 91,641 requests/s for a 64 KiB body. Cloning the response served 73,860 requests/s. The writer allocated half as many bytes per request at both payload sizes. For 1 KiB responses the throughput ranges overlapped.

| Path | Allocs | Bytes | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| /clone/1024 | 2 | 2,064 | 211,013 | 210,994–212,668 | 251 | 488 | 573 | 2.61 | 99.5 |
| /write/1024 | 1 | 1,032 | 211,649 | 210,779–212,028 | 247 | 473 | 581 | 2.59 | 99.6 |
| /clone/65536 | 2 | 131,088 | 73,860 | 73,770–74,783 | 834 | 880 | 1,680 | 2.92 | 99.8 |
| /write/65536 | 1 | 65,544 | 91,641 | 91,034–93,110 | 641 | 910 | 1,390 | 2.81 | 99.7 |

9,013,545 measured requests.

Each row summarizes three five-second trials with 64 connections on a shared Apple M4 Pro. The harness verified the response body before and after load. A separate instrumented build measured allocations outside the throughput test. The table reports ten allocation probes per case after discarding the first observation.

[Allocation probes](payload/allocations.jsonl) · [Raw measurements](payload/wrk.jsonl) · [Environment](payload/env.jsonl) · [Application results](RESULTS.md)
