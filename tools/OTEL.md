# Opt-in OTLP forwarding

`tools/otlp_forward.py` is the separate local reader that [SECURITY.md](../SECURITY.md#access-logs-and-traces)
refers to. It turns the newline OTLP/JSON that a Blood app already writes to stdout into
`POST /v1/traces` calls against a loopback OpenTelemetry Collector. Nothing in the framework sends
network traffic: the app keeps writing to stdout, and you decide whether to pipe it anywhere.

```
bloodline.Observe(Telemetry { otlp_stdout: true })  ->  stdout (1 ExportTraceServiceRequest / line)
                                                            |
                                            python3 tools/otlp_forward.py
                                                            |
                                            http://127.0.0.1:4318/v1/traces  (OTLP/JSON)
```

Stdlib Python 3.9+, no packages, no collector installation needed to run the tests.

## Quick start

```sh
blood build sample.traced.main -o bin/traced
./bin/traced 2> access.jsonl | python3 tools/otlp_forward.py --endpoint http://127.0.0.1:4318
```

[`sample/traced.blood`](../sample/traced.blood) uses `service: "dx"`, `span_percent: 100` and
`trust_parent: true` on port 18485, so every request becomes a span. `trust_parent` belongs behind a
component that sanitizes inbound trace context. Reserve stdout for spans, as above: the JSON access
events go to stderr and are never read by the forwarder.

## Collector

Minimal loopback collector that keeps the data on the machine:

```yaml
# otel-collector.yaml
receivers:
  otlp:
    protocols:
      http:
        endpoint: 127.0.0.1:4318
exporters:
  file:
    path: /tmp/bloodline-traces.json
service:
  pipelines:
    traces:
      receivers: [otlp]
      exporters: [file]
```

```sh
otelcol-contrib --config otel-collector.yaml
```

Any OTLP/HTTP JSON receiver works, including a Docker port mapping of `-p 127.0.0.1:4318:4318`.

## Batching and bounds

Every input is capped; there is no unbounded queue anywhere in the process.

| Flag | Default | Bound |
| --- | --- | --- |
| `--batch-size` | `256` | spans per POST |
| `--batch-bytes` | `262144` | payload bytes per POST |
| `--flush` | `0.5` | seconds a non-empty batch may wait |
| `--queue` | `2048` | parsed lines buffered ahead of the sender |
| `--line-limit` | `262144` | bytes per input line, longer lines are skipped whole |
| `--timeout` | `3.0` | seconds per attempt |
| `--retries` | `1` | extra attempts, `--backoff` `0.2` doubling |
| `--max-failures` / `--cooldown` | `3` / `5.0` | consecutive failed batches before shedding for N seconds |
| `--grace` | `2.0` | seconds for the final flush after EOF or `SIGTERM` |
| `--stats` | `0` | periodic stats line every N seconds, `0` disables |
| `--error-events` | `20` | individual failure lines before suppression |

Batches merge spans that share a resource and scope, so a burst from one service leaves as one
`resourceSpans` entry instead of one request per line. Requests always go to `/v1/traces` unless the
endpoint already carries a path.

Backpressure is loss-only. When `--queue` is full the newest line is dropped rather than blocking the
reader, so a saturated collector cannot stall the emitting app's stdout. Losing telemetry is reported;
it is never retried from disk.

## Diagnostics

Single-line JSON on the forwarder's stderr. Fields are counts, limits and status classes.

| Event | Meaning |
| --- | --- |
| `start` | resolved endpoint and active bounds |
| `drop` | aggregated losses, at most one line per second: `invalid`, `oversize`, `queue_full`, `cooldown`, `export_failed`, `shutdown` |
| `failed` | one attempt that did not succeed: `kind` (`timeout`, `unreachable`, `status404`, ...), `attempt`, `spans`, `detail`, masked endpoint |
| `cooldown` / `recovered` | the shedding window opened, or a send succeeded after one |
| `stats` | final totals, plus periodically with `--stats`: `lines`, `spans_read`, `sent_spans`, `requests`, `send_ms`, `timeouts`, every `dropped_*`, `dropped_spans`, `forwarded_spans`, `unusable_lines` |

Accounting holds for every run: `forwarded_spans + dropped_spans + unusable_spans` equals the number
of spans the app wrote. Exit status is `0` with nothing lost, `1` for a configuration refusal, and `2`
when spans or lines were dropped, rejected, or the stream was cut short. `SIGTERM` and `Ctrl-C` take
the same bounded shutdown path as EOF, then exit `2`.

### Nothing sensitive is logged

- Span content, attribute values, route templates and IDs never reach the forwarder's stderr, even
  when a batch fails. `invalid` and `oversize` report counts, never the rejected bytes.
- Collector response bodies are read and discarded. A body that echoes your payload back — tested
  with a fake collector that does exactly that — is not logged; only the status number is.
- Endpoints are masked to scheme, host, port and path. `--endpoint http://user:pass@host/v1/traces?token=x`
  is reported as `http://host/v1/traces`.
- A non-loopback endpoint is refused with exit `1` and the reader disables redirects and environment proxies. Only
  `127.0.0.0/8`, `::1` and `localhost` names count as loopback, and no DNS lookup is performed.
- Spans carry what [`bloodline/observe.blood`](../bloodline/observe.blood) put in them: method, matched
  route template, status, `url.scheme`, and `error.type` for 5xx. Keep secrets out of route and service
  names, and set `span_percent` to limit volume.

## Tests

```sh
python3 -B tests/otlp_test.py
```

Fourteen cases run against a stdlib fake collector bound to an ephemeral `127.0.0.1` port, so they are
safe to run concurrently in a shared checkout and need no collector. They cover batch-size and
byte bounds, EOF flush latency, resource/scope coalescing, invalid and oversized framing, malformed
span IDs, timeout bounding, retry, cooldown with recovery, closed-port shedding, bounded queue overflow
with full accounting, the loopback guard with credential masking, silent collector error bodies,
`--quiet`, empty streams, OTel endpoint resolution and precedence, and a live `bin/traced` run when the
binary exists and port 18485 is free (it reports `skipped` otherwise).

## Not included

Metrics and logs signals, protobuf, compression, TLS configuration, on-disk buffering, cross-process
restart recovery, context propagation into downstream calls, and any non-loopback destination without
an explicit flag. Traces stop at whatever your collector does with them.
