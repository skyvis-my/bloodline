# Bloodline vs .NET 11 Minimal API

The suite recorded 87 measurements and 65,595,057 responses. Compare the short JSON trials with the 60-second run separately. Host load can vary between trials.

The [connection checks](#connection-bursts-and-staged-connections) distinguish socket errors during sudden bursts from responses on gradually established connections.

[Method and reproduction](README.md) · [Interactive comparison](chart.html)

blood is Bloodline 842b244, jit is framework-dependent .NET 11, and aot is .NET 11 Native AOT. JIT publish bytes exclude the shared runtime. Source counts cover one application file each.

## Two-route application

| Release | Source lines | Bytes of source | Publish bytes | Clean s | Edit s |
|---|---:|---:|---:|---:|---:|
| blood | 21 | 903 | 1,100,336 | 1.635 | 0.479 |
| jit | 21 | 856 | 93,325 | 1.193 | 0.324 |
| aot | 21 | 856 | 9,641,181 | 8.432 | 5.904 |

Project generation for blood took 0.087 s (median of three warmed launches, 102 files).

Project generation for dotnet took 0.269 s (median of three warmed launches, 5 files).

## HTTP measurements

CPU s/M measures server CPU seconds per million responses. Ready includes the first probe. RSS is sampled after load. The dx rows use a guarded order lookup, logged adds JSON access logs, and traced adds a span per request. Payloads and SQLite use eight connections. Other tests default to 32 unless labeled.

Entries with a wrk error in warmup or measurement are flagged. Public 32-connection and telemetry rows use three runs. Other rows use one.

| Workload | Engine | Req/s | Min–max | p99 ms | CPU s/M | Ready ms | End RSS MiB |
|---|---|---:|---:|---:|---:|---:|---:|
| Plaintext | blood | 183,915 | 91,714–193,285 | 1.110 | 5.16 | 8.1 | 1.69 |
| Plaintext | jit | 150,541 | 105,790–151,279 | 0.512 | 50.12 | 187.6 | 89.72 |
| Plaintext | aot | 65,416 | 62,258–150,327 | 48.600 | 34.15 | 21.0 | 15.22 |
| JSON c=1 | blood | 23,263 | — | 15.070 | 7.87 | 4.2 | 1.50 |
| JSON c=1 | jit | 15,578 | — | 10.850 | 105.06 | 132.1 | 86.78 |
| JSON c=1 | aot | 19,423 | — | 8.920 | 99.92 | 56.1 | 23.66 |
| JSON c=8 | blood | 211,267 | — | 0.078 | 4.57 | 4.2 | 2.34 |
| JSON c=8 | jit | 108,072 | — | 1.280 | 53.56 | 108.8 | 94.56 |
| JSON c=8 | aot | 117,497 | — | 0.174 | 56.74 | 22.2 | 23.75 |
| JSON c=32 | blood | 132,878 | 89,212–197,318 | 7.860 | 5.63 | 4.8 | 2.38 |
| JSON c=32 | jit | 140,125 | 76,924–145,250 | 1.860 | 50.50 | 134.6 | 95.91 |
| JSON c=32 | aot | 150,211 | 143,524–153,589 | 0.611 | 48.18 | 29.5 | 24.77 |
| JSON c=128 | blood | 213,866 | — | 1.230 | 4.58 | 4.5 | 2.52 |
| JSON c=128 | jit | 162,197 | — | 1.340 | 50.53 | 97.9 | 97.14 |
| JSON c=128 | aot | 161,038 | — | 1.640 | 46.12 | 22.4 | 25.91 |
| JSON c=512 | blood | 224,185 | — | 3.230 | 4.43 | 4.3 | 2.86 |
| JSON c=512 | jit ⚠ | 166,812 | — | 4.150 | 46.00 | 98.9 | 111.80 |
| JSON c=512 | aot ⚠ | 164,158 | — | 4.700 | 42.55 | 23.0 | 73.42 |
| JSON c=1024 | blood | 160,981 | — | 52.550 | 5.48 | 4.3 | 3.14 |
| JSON c=1024 | jit ⚠ | 165,349 | — | 9.620 | 43.52 | 106.0 | 173.31 |
| JSON c=1024 | aot ⚠ | 160,835 | — | 11.170 | 38.64 | 24.9 | 89.58 |
| 10 routes | blood | 160,406 | — | 3.570 | 5.47 | 7.6 | 2.44 |
| 10 routes | jit | 123,732 | — | 21.750 | 45.74 | 136.6 | 90.56 |
| 10 routes | aot | 154,308 | — | 0.380 | 47.77 | 404.1 | 23.19 |
| 100 routes | blood | 160,596 | — | 2.210 | 5.47 | 6.4 | 1.91 |
| 100 routes | jit | 134,303 | — | 11.620 | 45.21 | 170.2 | 91.66 |
| 100 routes | aot | 142,852 | — | 2.280 | 47.41 | 23.6 | 23.50 |
| 1000 routes | blood | 199,486 | — | 0.363 | 4.90 | 4.8 | 4.12 |
| 1000 routes | jit | 119,922 | — | 13.190 | 44.30 | 882.3 | 106.23 |
| 1000 routes | aot | 141,045 | — | 1.750 | 43.65 | 36.6 | 29.28 |
| 1 KiB | blood | 195,389 | — | 0.099 | 4.97 | 4.3 | 2.38 |
| 1 KiB | jit | 93,788 | — | 3.010 | 60.06 | 144.9 | 89.19 |
| 1 KiB | aot | 63,012 | — | 11.780 | 48.58 | 61.9 | 19.77 |
| 64 KiB | blood | 62,665 | — | 0.259 | 15.80 | 4.4 | 3.06 |
| 64 KiB | jit | 29,507 | — | 9.270 | 223.58 | 107.7 | 208.08 |
| 64 KiB | aot | 24,402 | — | 14.030 | 194.70 | 39.2 | 49.58 |
| 1024 KiB | blood | 5,354 | — | 3.240 | 184.44 | 5.3 | 23.72 |
| 1024 KiB | jit | 3,742 | — | 24.750 | 1304.38 | 118.6 | 697.95 |
| 1024 KiB | aot | 3,521 | — | 35.290 | 1093.03 | 25.1 | 429.20 |
| Replay | blood | 149,640 | — | 0.506 | 6.58 | 299.1 | 2.59 |
| Replay | jit | 109,814 | — | 6.360 | 54.80 | 157.9 | 106.97 |
| Replay | aot | 140,007 | — | 1.310 | 46.76 | 28.1 | 30.86 |
| SQLite | blood | 46,168 | — | 53.550 | 16.57 | 312.3 | 3.06 |
| SQLite | jit | 12,384 | — | 25.480 | 123.65 | 542.4 | 68.22 |
| SQLite | aot | 29,203 | — | 4.400 | 115.28 | 310.7 | 25.08 |
| dx | blood | 167,526 | 62,690–169,394 | 2.940 | 5.51 | 7.5 | 2.36 |
| dx | jit | 128,701 | 75,068–143,970 | 4.300 | 45.50 | 105.8 | 95.03 |
| dx | aot | 120,543 | 68,443–150,155 | 8.100 | 40.68 | 23.0 | 24.78 |
| logged | blood | 141,686 | 134,283–157,080 | 0.890 | 6.85 | 5.0 | 2.44 |
| logged | jit | 125,810 | 104,078–126,926 | 1.100 | 63.15 | 111.5 | 98.70 |
| logged | aot | 116,460 | 109,305–133,136 | 6.160 | 52.69 | 24.6 | 25.58 |
| traced | blood | 110,963 | 98,751–114,017 | 0.880 | 8.79 | 5.1 | 2.42 |
| traced | jit | 100,193 | 75,767–100,281 | 1.830 | 47.55 | 107.1 | 103.50 |
| traced | aot | 105,077 | 104,685–107,385 | 2.200 | 41.72 | 22.6 | 28.91 |
| 60 s JSON | blood | 183,101 | — | 1.510 | 5.19 | 6.7 | 1.73 |
| 60 s JSON | jit | 148,194 | — | 1.230 | 48.72 | 126.2 | 100.34 |
| 60 s JSON | aot | 87,069 | — | 48.070 | 41.05 | 46.1 | 19.30 |

87 measurements, 65,595,057 measured responses.

## Fresh approvals and sustained memory

Fresh approvals on blood, 300 sequential operations including a new connection per request, took 0.104 ms at p50 and 0.218 ms at p99.

RSS on blood started at 2.38 MiB, peaked at 2.38 MiB and ended at 1.73 MiB.

Fresh approvals on jit, 300 sequential operations including a new connection per request, took 0.185 ms at p50 and 1.872 ms at p99.

RSS on jit started at 91.27 MiB, peaked at 100.34 MiB and ended at 100.34 MiB.

Fresh approvals on aot, 300 sequential operations including a new connection per request, took 0.119 ms at p50 and 0.318 ms at p99.

RSS on aot started at 23.98 MiB, peaked at 24.39 MiB and ended at 19.30 MiB.

## Connection bursts and staged connections

- aot, /users/42, c=1024, warmup — Socket errors: connect 0, read 13, write 260, timeout 0
- aot, /users/42, c=1024, timed — Socket errors: connect 0, read 95, write 0, timeout 0
- jit, /users/42, c=1024, warmup — Socket errors: connect 0, read 249, write 0, timeout 0
- jit, /users/42, c=1024, timed — Socket errors: connect 0, read 135, write 0, timeout 0
- aot, /users/42, c=512, warmup — Socket errors: connect 0, read 9, write 0, timeout 0
- jit, /users/42, c=512, warmup — Socket errors: connect 0, read 74, write 0, timeout 0

- blood validated 11,264 responses across 1,024 connections opened in batches of 32.
- jit validated 11,264 responses across 1,024 connections opened in batches of 32.
- aot validated 11,264 responses across 1,024 connections opened in batches of 32.

## Database checks

Expected counts include warmup, timed responses and probes. Each of the two wrk shutdowns can leave eight additional commits in flight. All three final counts were within that allowance.

- blood — expected 275309 committed 275323 probes [1, 275323]
- jit — expected 66894 committed 66908 probes [1, 66908]
- aot — expected 186486 committed 186495 probes [1, 186495]
