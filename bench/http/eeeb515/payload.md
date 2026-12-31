# Response allocations and throughput

On 31 December 2026, the mutable response writer served 93,802 requests/s for a 64 KiB body. Cloning the response served 76,227 requests/s. The writer allocated half as many bytes per request at both payload sizes. For 1 KiB responses the throughput ranges overlapped.

| Path | Allocs | Bytes | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| /clone/1024 | 2 | 2,064 | 209,550 | 207,042–212,328 | 250 | 494 | 578 | 2.58 | 99.5 |
| /write/1024 | 1 | 1,032 | 212,041 | 211,881–213,461 | 243 | 475 | 545 | 2.58 | 99.3 |
| /clone/65536 | 2 | 131,088 | 76,227 | 73,030–80,844 | 820 | 860 | 1,670 | 2.95 | 99.5 |
| /write/65536 | 1 | 65,544 | 93,802 | 89,010–94,780 | 618 | 817 | 1,390 | 2.78 | 99.4 |

9,047,818 measured requests.

Each row summarizes three five-second trials with 64 connections on a shared Apple M4 Pro. The harness verified the response body before and after load. A separate instrumented build measured allocations outside the throughput test. The table reports ten allocation probes per case after discarding the first observation.

[Allocation probes](payload/allocations.jsonl) · [Raw measurements](payload/wrk.jsonl) · [Environment](payload/env.jsonl) · [Application results](RESULTS.md)
