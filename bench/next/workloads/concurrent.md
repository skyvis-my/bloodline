# Concurrent upload trials

16 simultaneous uploads of 100 MiB over 3 trials on port 18495; server RSS sampled every 2.0 ms by proc_pidinfo
client peak RSS 21.3 MiB while streaming 1600 MiB in 64 KiB blocks
health probe answered [200, 'ready'] at 1.5 ms of a 80.0 ms upload parked from 0.2 ms for 50 ms in 1 attempt(s), so the listener serves more than one connection at a time

the reset upload sent 52428800 of 104857600 file bytes; the listener took a health answer and one exact 100 MiB upload again after 28 ms in 1 attempt(s), server RSS 3.0 MiB peak over that window

| Trial | Wave MiB | Exact | Span ms | MiB/s | Median ms | Range ms | Concurrency | Peak RSS MiB |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| 0 | 1600 | 16/16 | 125.6 | 12742 | 64.7 | 23–125 | 8.72x | 4.5 |
| 1 | 1600 | 16/16 | 125.6 | 12736 | 64.9 | 23–125 | 8.74x | 4.5 |
| 2 | 1600 | 16/16 | 125.2 | 12775 | 65.2 | 22–124 | 8.75x | 4.6 |

Wave span median 125.6 ms, range 125.2–125.6 ms.
Median throughput 12742 MiB/s at a median concurrency factor of 8.74x, that is the summed client times divided by the wave span.
Reported time includes this Python client and loopback work. RSS spikes shorter than the sample interval can be missed, and the sampled process excludes this client.
Records: binary.log, checks.jsonl, clients.jsonl, env.jsonl, waves.jsonl
