# Bloodline vs .NET 11 Minimal API

The suite recorded 87 measurements and 63,152,620 responses. Compare the short JSON trials with the 60-second run separately. Host load can vary between trials.

The [connection checks](#connection-bursts-and-staged-connections) distinguish socket errors during sudden bursts from responses on gradually established connections.

[Method and reproduction](README.md) · [Interactive comparison](chart.html)

blood is Bloodline 842b244, jit is framework-dependent .NET 11, and aot is .NET 11 Native AOT. JIT publish bytes exclude the shared runtime. Source counts cover one application file each.

## Two-route application

| Release | Source lines | Bytes of source | Publish bytes | Clean s | Edit s |
|---|---:|---:|---:|---:|---:|
| blood | 21 | 903 | 1,100,336 | 2.702 | 0.521 |
| jit | 21 | 856 | 93,325 | 1.985 | 0.502 |
| aot | 21 | 856 | 9,641,181 | 7.494 | 6.554 |

Project generation for blood took 0.093 s (median of three warmed launches, 132 files).

Project generation for dotnet took 0.334 s (median of three warmed launches, 5 files).

## HTTP measurements

CPU s/M measures server CPU seconds per million responses. Ready includes the first probe. RSS is sampled after load. The dx rows use a guarded order lookup, logged adds JSON access logs, and traced adds a span per request. Payloads and SQLite use eight connections. Other tests default to 32 unless labeled.

Entries with a wrk error in warmup or measurement are flagged. Public 32-connection and telemetry rows use three runs. Other rows use one.

| Workload | Engine | Req/s | Min–max | p99 ms | CPU s/M | Ready ms | End RSS MiB |
|---|---|---:|---:|---:|---:|---:|---:|
| Plaintext | blood | 69,287 | 48,041–176,593 | 24.400 | 9.24 | 8.7 | 2.39 |
| Plaintext | jit | 68,797 | 55,293–136,740 | 7.060 | 50.02 | 267.3 | 89.83 |
| Plaintext | aot | 66,212 | 55,006–67,082 | 17.400 | 49.15 | 26.9 | 23.31 |
| JSON c=1 | blood | 12,190 | — | 3.740 | 11.80 | 9.4 | 2.33 |
| JSON c=1 | jit | 9,272 | — | 1.510 | 126.00 | 117.8 | 94.30 |
| JSON c=1 | aot | 31,170 | — | 2.330 | 105.73 | 29.7 | 23.16 |
| JSON c=8 | blood | 190,020 | — | 4.910 | 5.05 | 6.3 | 2.34 |
| JSON c=8 | jit | 61,804 | — | 10.760 | 68.77 | 105.6 | 94.31 |
| JSON c=8 | aot | 107,153 | — | 1.490 | 58.07 | 29.5 | 23.88 |
| JSON c=32 | blood | 163,048 | 63,552–167,788 | 11.660 | 5.73 | 8.3 | 2.39 |
| JSON c=32 | jit | 66,801 | 54,046–72,290 | 9.210 | 58.82 | 115.4 | 95.83 |
| JSON c=32 | aot | 66,805 | 43,984–75,011 | 14.770 | 49.70 | 46.7 | 25.59 |
| JSON c=128 | blood | 171,891 | — | 1.690 | 5.60 | 7.0 | 2.50 |
| JSON c=128 | jit | 159,050 | — | 1.730 | 45.99 | 111.7 | 97.42 |
| JSON c=128 | aot | 161,014 | — | 1.500 | 42.54 | 18.8 | 27.53 |
| JSON c=512 | blood | 176,085 | — | 4.560 | 5.53 | 6.8 | 2.88 |
| JSON c=512 | jit ⚠ | 161,354 | — | 5.330 | 44.62 | 114.6 | 116.47 |
| JSON c=512 | aot ⚠ | 156,705 | — | 4.460 | 35.43 | 17.8 | 80.50 |
| JSON c=1024 | blood | 170,281 | — | 10.100 | 5.65 | 7.8 | 3.16 |
| JSON c=1024 | jit ⚠ | 150,993 | — | 18.110 | 43.92 | 119.3 | 177.66 |
| JSON c=1024 | aot ⚠ | 161,231 | — | 8.400 | 42.79 | 28.0 | 89.05 |
| 10 routes | blood | 162,737 | — | 2.520 | 5.65 | 7.3 | 2.42 |
| 10 routes | jit | 124,271 | — | 9.770 | 44.67 | 123.5 | 71.08 |
| 10 routes | aot | 149,171 | — | 0.369 | 46.19 | 48.0 | 23.33 |
| 100 routes | blood | 49,630 | — | 80.780 | 7.14 | 15.0 | 1.86 |
| 100 routes | jit | 68,822 | — | 74.100 | 38.04 | 422.1 | 65.20 |
| 100 routes | aot | 51,632 | — | 38.870 | 33.81 | 115.0 | 20.36 |
| 1000 routes | blood | 124,623 | — | 9.900 | 6.09 | 8.3 | 1.80 |
| 1000 routes | jit | 61,382 | — | 27.090 | 40.66 | 1750.6 | 68.36 |
| 1000 routes | aot | 91,183 | — | 20.810 | 37.99 | 57.4 | 29.78 |
| 1 KiB | blood | 102,693 | — | 4.340 | 6.76 | 13.2 | 1.56 |
| 1 KiB | jit | 71,542 | — | 5.540 | 60.87 | 464.7 | 66.28 |
| 1 KiB | aot | 72,436 | — | 4.870 | 56.34 | 54.8 | 21.36 |
| 64 KiB | blood | 46,370 | — | 1.120 | 19.59 | 8.2 | 2.36 |
| 64 KiB | jit | 17,521 | — | 17.930 | 278.03 | 141.9 | 147.33 |
| 64 KiB | aot | 14,143 | — | 25.220 | 222.02 | 86.6 | 75.80 |
| 1024 KiB | blood | 4,533 | — | 4.660 | 210.65 | 9.6 | 23.75 |
| 1024 KiB | jit | 3,274 | — | 23.410 | 1690.39 | 186.4 | 666.88 |
| 1024 KiB | aot | 3,121 | — | 28.900 | 1223.24 | 31.2 | 396.36 |
| Replay | blood | 51,140 | — | 67.290 | 9.43 | 25.8 | 1.92 |
| Replay | jit | 72,639 | — | 28.010 | 54.28 | 360.1 | 81.22 |
| Replay | aot | 72,425 | — | 23.860 | 37.58 | 34.7 | 24.17 |
| SQLite | blood | 49,408 | — | 8.050 | 16.93 | 31.9 | 2.42 |
| SQLite | jit | 25,631 | — | 6.200 | 131.36 | 113.0 | 96.16 |
| SQLite | aot | 27,917 | — | 11.320 | 117.03 | 119.0 | 25.16 |
| dx | blood | 159,375 | 96,623–169,426 | 1.770 | 5.91 | 9.6 | 2.41 |
| dx | jit | 106,436 | 91,745–111,902 | 21.430 | 43.71 | 128.4 | 95.69 |
| dx | aot | 107,592 | 90,450–126,259 | 13.550 | 39.53 | 69.6 | 25.47 |
| logged | blood | 125,247 | 31,542–130,440 | 1.600 | 7.61 | 7.6 | 2.39 |
| logged | jit | 114,490 | 90,841–117,966 | 3.170 | 57.77 | 115.2 | 98.58 |
| logged | aot | 113,464 | 72,175–115,382 | 5.000 | 52.22 | 29.7 | 25.55 |
| traced | blood | 82,823 | 59,422–89,786 | 11.720 | 10.00 | 9.5 | 2.44 |
| traced | jit | 71,768 | 54,895–81,954 | 8.070 | 53.88 | 134.6 | 102.25 |
| traced | aot | 96,852 | 37,097–108,476 | 4.990 | 40.97 | 40.5 | 28.69 |
| 60 s JSON | blood | 240,903 | — | 0.502 | 4.04 | 14.6 | 2.38 |
| 60 s JSON | jit | 144,004 | — | 4.810 | 46.87 | 113.4 | 97.81 |
| 60 s JSON | aot | 153,901 | — | 1.570 | 48.47 | 52.8 | 24.61 |

87 measurements, 63,152,620 measured responses.

## Fresh approvals and sustained memory

Fresh approvals on blood, 300 sequential operations including a new connection per request, took 9.674 ms at p50 and 36.049 ms at p99.

RSS on blood started at 2.38 MiB, peaked at 2.38 MiB and ended at 2.38 MiB.

Fresh approvals on jit, 300 sequential operations including a new connection per request, took 9.049 ms at p50 and 33.230 ms at p99.

RSS on jit started at 90.89 MiB, peaked at 97.81 MiB and ended at 97.81 MiB.

Fresh approvals on aot, 300 sequential operations including a new connection per request, took 15.478 ms at p50 and 70.876 ms at p99.

RSS on aot started at 24.11 MiB, peaked at 24.61 MiB and ended at 24.61 MiB.

## Connection bursts and staged connections

- aot, /users/42, c=1024, warmup — Socket errors: connect 0, read 158, write 44, timeout 0
- jit, /users/42, c=1024, warmup — Socket errors: connect 0, read 167, write 87, timeout 0
- aot, /users/42, c=512, warmup — Socket errors: connect 0, read 57, write 0, timeout 0
- aot, /users/42, c=512, timed — Socket errors: connect 0, read 8, write 0, timeout 0
- jit, /users/42, c=512, warmup — Socket errors: connect 0, read 38, write 0, timeout 0

- blood validated 11,264 responses across 1,024 connections opened in batches of 32.
- jit validated 11,264 responses across 1,024 connections opened in batches of 32.
- aot validated 11,264 responses across 1,024 connections opened in batches of 32.

## Database checks

Expected counts include warmup, timed responses and probes. Each of the two wrk shutdowns can leave eight additional commits in flight. All three final counts were within that allowance.

- blood — expected 289832 committed 289847 probes [1, 289847]
- jit — expected 143991 committed 144004 probes [1, 144004]
- aot — expected 161659 committed 161672 probes [1, 161672]
