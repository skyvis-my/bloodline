# Managed API queue benchmark

The managed API now keeps a count of waiting requests. An admission can skip the scan of a preallocated queue when the count is zero. The default configuration allocates no slots, so there was little work to remove there.

## Results

Each row compares the same configuration before and after the change. The absolute columns show medians across eight trials per build. The last column shows the median of eight within-pair percentage changes, calculated from the unrounded trial data. This can differ from the percentage change between the two absolute medians.

| Configuration | Metric | Before | After | Paired change |
|---|---|---:|---:|---:|
| Default | p99 latency (µs) | 844.5 | 852.5 | +0.21% |
| Default | Requests/s | 98,078 | 98,468 | −0.02% |
| Default | CPU time per request (µs) | 7.534 | 7.546 | +0.17% |
| 4,096 empty slots | p99 latency (µs) | 718.0 | 681.5 | −27.13% |
| 4,096 empty slots | Requests/s | 90,795 | 112,510 | +23.33% |
| 4,096 empty slots | CPU time per request (µs) | 8.868 | 6.577 | −24.91% |

With the queue disabled, p99 fell in four pairs and rose in four. Changes ranged from −12.0% to +7.8%. With 4,096 slots, p99 fell in all eight pairs (−80.5% to −2.4%) and throughput rose in all eight (+21.8% to +32.3%). The synchronous greeting handler never parked work. These results do not establish performance with a backlog or a full queue.

## How we measured

On 28 December 2026, we ran the [managed sample](../../examples/sample/transport/managed.blood) in release mode with Blood 0.0.25 on a shared Apple M4 Pro running macOS. Both versions used the timed greeting route, adaptive connection and request limits, and latency telemetry. The second configuration set the optional queue capacity to 4,096. The comparison covers the changes to [admission](../../bloodline/runtime/limits/backpressure.blood) and [request monitoring](../../bloodline/runtime/control.blood).

Each pair started fresh servers and ran the two builds simultaneously on loopback. We alternated launch order and port assignments. Each wrk 4.2.0 client sent `GET /` with two threads and 16 keep-alive connections per build. A one-second warm-up preceded three measured seconds. We verified the greeting before and after load, checked status codes and transport errors during load, and divided process CPU time by completed requests.

The shared host also ran other builds. In a separate control, two copies of the baseline produced paired p99 differences from −13.9% to +98.3%. That variation makes the small default difference inconclusive. Compare builds within a pair, since the machine load varied between configurations. These short runs do not measure endurance.

## Raw trials

The [default trials](default.csv) completed 4,928,906 requests and the [empty-queue trials](queued.csv) completed 4,993,338. All 9,922,244 returned the expected status without transport errors. The [baseline control](control.csv) adds 2,321,668 requests excluded from that total. The control uses the same implementation for both version labels.

Match rows by `pair` and calculate `100 × (after / before − 1)` for each metric before taking the median. Latencies are in microseconds, CPU time is in microseconds per request, and RSS is a post-run snapshot in KiB.
