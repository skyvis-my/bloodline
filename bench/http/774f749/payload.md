# Response allocations and throughput

| Path | Allocs | Bytes | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| /clone/1024 | 2 | 2,064 | 135,168 | 88,934–138,136 | 391 | 1,110 | 16,660 | 2.61 | 85.5 |
| /write/1024 | 1 | 1,032 | 154,987 | 94,678–160,276 | 384 | 646 | 8,780 | 2.58 | 94.3 |
| /clone/65536 | 2 | 131,088 | 64,482 | 55,111–67,286 | 920 | 1,320 | 3,940 | 2.98 | 94.9 |
| /write/65536 | 1 | 65,544 | 67,481 | 65,625–69,126 | 783 | 1,680 | 7,360 | 2.98 | 90.7 |

5,880,446 measured requests.

At both sizes the mutable write callback used one allocation and half the allocated bytes of the clone callback. At 64 KiB its median throughput was higher, but p99 was also higher. Allocation probes ran separately from the load tests.

[Allocation probes](payload/allocations.jsonl) · [Raw measurements](payload/wrk.jsonl) · [Application results](RESULTS.md)
