# Opt-in OTLP forwarding

`tools/operations/otlp_forward.blood` is the separate local reader that [SECURITY.md](../SECURITY.md#access-logs-and-traces)
refers to. It turns the newline OTLP/JSON that a Blood app already writes to stdout into
`POST /v1/traces` calls against a loopback OpenTelemetry Collector. Nothing in the framework sends
network traffic: the app keeps writing to stdout, and you decide whether to pipe it anywhere.

```
bloodline.Observe(Telemetry { otlp_stdout: true })  ->  stdout (1 ExportTraceServiceRequest / line)
                                                            |
                                            blood run tools/operations/otlp_forward.blood
                                                            |
                                            http://127.0.0.1:4318/v1/traces  (OTLP/JSON)
```

The forwarder uses Blood 0.0.25 and system `curl` for the HTTP transport. The tests start their own loopback Collector.

## Quick start

```sh
blood build sample.traced.main -o bin/traced
./bin/traced 2> access.jsonl | blood run tools/operations/otlp_forward.blood -- --endpoint http://127.0.0.1:4318
```

[`examples/sample/telemetry/traced.blood`](../examples/sample/telemetry/traced.blood) uses `service: "dx"`, `span_percent: 100` and
`trust_parent: true` on port 18485, so every request becomes a span. `trust_parent` belongs behind a
component that sanitizes inbound trace context. Reserve stdout for spans, as above: the JSON access
events go to stderr and are never read by the forwarder.

## Collector

Save this loopback collector configuration as `otel-collector.yaml` to keep the data on the machine.

```yaml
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
| `--grace` | `2.0` | seconds for the final flush after EOF or for all remaining work after `SIGTERM` |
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
| `start` | collector origin and active bounds |
| `drop` | aggregated losses, at most one line per second: `invalid`, `oversize`, `queue_full`, `cooldown`, `export_failed`, `shutdown` |
| `failed` | one attempt that did not succeed: `kind` (`timeout`, `unreachable`, `status404`, ...), `attempt`, `spans`, `detail`, collector origin |
| `cooldown` / `recovered` | the shedding window opened, or a send succeeded after one |
| `stats` | final totals, plus periodically with `--stats`: `lines`, `spans_read`, `sent_spans`, `requests`, `send_ms`, `timeouts`, every `dropped_*`, `dropped_spans`, `forwarded_spans`, `unusable_lines` |

For spans in successfully parsed lines, `forwarded_spans + dropped_spans + unusable_spans` equals
the number of spans received. Exit status is `0` with nothing lost, `1` for a configuration refusal, and `2`
when spans or lines were dropped, rejected, or the stream was cut short. `SIGTERM` and `Ctrl-C` take
the same bounded shutdown path as EOF, then exit `2`.

### Nothing sensitive is logged

- Span content, attribute values, route templates and IDs never reach the forwarder's stderr, even
  when a batch fails. `invalid` and `oversize` report counts, never the rejected bytes.
- The transport discards collector response bodies. Diagnostics record the status number for an
  HTTP failure, even if the Collector echoes the payload.
- Diagnostics show only the validated scheme, host and optional port. The transport receives the
  configured path. Queries and fragments are discarded. A rejected endpoint produces a fixed error
  without echoing the supplied URL. Keep credentials out of endpoint URLs and command arguments.
- A non-loopback endpoint is refused with exit `1` and the reader disables redirects and environment proxies. Only
  `127.0.0.0/8`, `::1` and `localhost` names count as loopback, and no DNS lookup is performed.
- Spans carry what [`bloodline/observability/observe.blood`](../bloodline/observability/observe.blood) put in them: method, matched
  route template, status, `url.scheme`, and `error.type` for 5xx. Keep secrets out of route and service
  names, and set `span_percent` to limit volume.

## Tests

```sh
blood build sample.traced.main -o bin/traced
blood run tests/contracts/otlp_test.blood
```

Run `blood run tests/contracts/otlp_test.blood -- --privacy` for the security gate's loopback checks of endpoint precedence, log redaction, refused destinations and redirects. This subset uses ephemeral ports and needs no sample binary.

The native harness uses a fake Collector bound to an ephemeral `127.0.0.1` port. It covers batch-size and
byte bounds, EOF flush latency, resource/scope coalescing, invalid and oversized framing, malformed
span IDs, timeout bounding, retry, cooldown with recovery, closed-port shedding, bounded queue overflow
with full accounting, the loopback guard with credential masking, silent collector error bodies,
`--quiet`, empty streams, OTel endpoint resolution and precedence, redirect refusal, bounded signal
shutdown, and a live `bin/traced` run. The suite requires the binary and a free loopback port 18485.

## Not included

Metrics and logs signals, protobuf, compression, on-disk buffering, cross-process
restart recovery, and context propagation into downstream calls. HTTPS uses the system transport's
certificate verification. The forwarder accepts loopback destinations only.
