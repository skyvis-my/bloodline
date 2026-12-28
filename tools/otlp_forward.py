#!/usr/bin/env python3
"""Forward bloodline OTLP/JSON newline spans to a loopback OpenTelemetry Collector.

A Blood app wrapped in bloodline.Observe(Telemetry { otlp_stdout: true }) writes one
ExportTraceServiceRequest per line to stdout. This tool reads that stream on stdin, merges spans
into bounded batches and POSTs each batch to <endpoint>/v1/traces as OTLP/JSON.

Loss is always preferred over stalling the emitting app: queue overflow, collector timeouts and
unreachable collectors drop spans and are reported as counts. Diagnostics never carry span
content, attribute values, collector response bodies or endpoint credentials.
"""

import argparse
import collections
import ipaddress
import json
import os
import queue
import re
import signal
import socket
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

traces_path = '/v1/traces'
default_endpoint = 'http://127.0.0.1:4318'
named_loopback = ('localhost', 'ip6-localhost', 'ip6-loopback')
# OTLP/JSON ids are hex (bloodline) or base64 (spec default); either way they stay opaque here.
id_pattern = re.compile(r'\A[A-Za-z0-9+/=]{16,88}\Z')
poll = 0.05
end_of_stream = object()
reasons = {'invalid_lines': 'invalid', 'oversize_lines': 'oversize',
           'dropped_queue': 'queue_full', 'dropped_cooldown': 'cooldown',
           'dropped_export': 'export_failed', 'dropped_shutdown': 'shutdown'}


def stamp():
    return time.monotonic()


def host_of(url):
    """Scheme, host, port and path only: userinfo and query can carry credentials."""
    parts = urllib.parse.urlsplit(url)
    try:
        port = parts.port
    except ValueError:
        return parts.scheme + '://<invalid-port>'
    host = parts.hostname or ''
    if ':' in host:
        host = '[' + host + ']'
    return urllib.parse.urlunsplit((parts.scheme,
                                    host + ('' if port is None else ':' + str(port)),
                                    parts.path, '', ''))


def is_loopback(url):
    parts = urllib.parse.urlsplit(url)
    if parts.scheme not in ('http', 'https') or not parts.hostname:
        return False
    if parts.hostname in named_loopback:
        return True
    try:
        return ipaddress.ip_address(parts.hostname).is_loopback
    except ValueError:
        return False


def resolve_endpoint(given, environ):
    """--endpoint and OTEL_EXPORTER_OTLP_ENDPOINT name a base: a bare origin gets /v1/traces
    appended and any explicit path is honoured. OTEL_EXPORTER_OTLP_TRACES_ENDPOINT is a complete
    traces URL and is used verbatim."""
    if given:
        base = given.strip()
    elif environ.get('OTEL_EXPORTER_OTLP_TRACES_ENDPOINT', '').strip():
        return environ['OTEL_EXPORTER_OTLP_TRACES_ENDPOINT'].strip().split('?', 1)[0]
    else:
        base = environ.get('OTEL_EXPORTER_OTLP_ENDPOINT', '').strip() or default_endpoint
    base = base.split('?', 1)[0].rstrip('/')
    return base + traces_path if urllib.parse.urlsplit(base).path in ('', '/') else base


def drain(error):
    try:
        error.close()
    except (AttributeError, OSError):
        pass


class Report:
    """Content-free diagnostics: locked counters plus rate-limited aggregated loss lines."""

    def __init__(self, quiet=False):
        self.quiet = quiet
        self.lock = threading.Lock()
        self.counts = collections.Counter()
        self.shown = collections.Counter()
        self.next_line = 0.0

    def add(self, key, n=1):
        if n:
            with self.lock:
                self.counts[key] += n

    def snapshot(self):
        with self.lock:
            return dict(self.counts)

    def line(self, event, **fields):
        if self.quiet:
            return
        body = {'event': 'otlp_forward.' + event}
        body.update(fields)
        try:
            sys.stderr.write(json.dumps(body, separators=(',', ':'), sort_keys=True) + '\n')
            sys.stderr.flush()
        except (BrokenPipeError, OSError, ValueError):
            self.quiet = True

    def losses(self, force=False):
        """Fold bursty losses into one line per reason, at most once a second."""
        with self.lock:
            if stamp() < self.next_line and not force:
                return
            fresh = {}
            for key, label in reasons.items():
                delta = self.counts[key] - self.shown[key]
                if delta > 0:
                    fresh[label] = delta
                    self.shown[key] = self.counts[key]
            if not fresh:
                return
            self.next_line = stamp() + 1.0
        self.line('drop', **fresh)


class LineReader:
    """Newline framing with a hard per-line cap; unread bytes never exceed cap plus one block.

    Reads are raw os.read calls: a buffered read(n) would block until the whole block arrives and
    hold a lock a daemon thread still owns at interpreter shutdown, so spans would sit in the pipe.
    """

    block = 65536

    def __init__(self, stream, limit):
        self.fd = stream.fileno()
        self.limit = limit
        self.tail = b''

    def fill(self):
        try:
            return os.read(self.fd, self.block)
        except (OSError, ValueError):
            return b''

    def read(self):
        while True:
            index = self.tail.find(b'\n')
            if index >= 0:
                line, self.tail = self.tail[:index], self.tail[index + 1:]
                return ('oversize', b'') if len(line) > self.limit else ('line', line)
            if len(self.tail) > self.limit:
                self.tail = b''
                return self.skip_to_newline()
            block = self.fill()
            if not block:
                if not self.tail:
                    return 'eof', b''
                line, self.tail = self.tail, b''
                return ('oversize', b'') if len(line) > self.limit else ('line', line)
            self.tail += block

    def skip_to_newline(self):
        """Discard an oversized unterminated line, resyncing on the next newline."""
        while True:
            block = self.fill()
            if not block:
                return 'eof', b''
            index = block.find(b'\n')
            if index >= 0:
                self.tail = block[index + 1:]
                return 'oversize', b''


class Batch:
    """Merges spans by (resource, extras, scope) so one POST carries the whole batch."""

    def __init__(self, max_spans, max_bytes):
        self.max_spans = max_spans
        self.max_bytes = max_bytes
        self.opened = stamp()
        self.groups = {}
        self.spans = 0
        self.rejected = 0
        self.size = 0

    def add(self, entries):
        accepted = 0
        for entry in entries:
            if not isinstance(entry, dict):
                continue
            resource = entry.get('resource') or {}
            extras = {k: v for k, v in entry.items() if k not in ('resource', 'scopeSpans')}
            for scoped in entry.get('scopeSpans') or []:
                if not isinstance(scoped, dict):
                    continue
                scope = scoped.get('scope') or {}
                key = json.dumps((resource, extras, scope), sort_keys=True, separators=(',', ':'))
                group = self.groups.get(key)
                if group is None:
                    group = self.groups[key] = {'resource': resource, 'extras': extras,
                                                'scope': scope, 'spans': []}
                for span in scoped.get('spans') or []:
                    if not isinstance(span, dict):
                        self.rejected += 1
                        continue
                    if not all(isinstance(span.get(field), str) and id_pattern.match(span[field])
                               for field in ('traceId', 'spanId')):
                        self.rejected += 1
                        continue
                    group['spans'].append(span)
                    self.size += len(json.dumps(span, separators=(',', ':'))) + 1
                    self.spans += 1
                    accepted += 1
        return accepted

    def full(self):
        return self.spans >= self.max_spans or self.size >= self.max_bytes

    def payload(self):
        merged = []
        for group in self.groups.values():
            entry = dict(group['extras'])
            entry['resource'] = group['resource']
            entry['scopeSpans'] = [{'scope': group['scope'], 'spans': group['spans']}]
            merged.append(entry)
        return json.dumps({'resourceSpans': merged}, separators=(',', ':')).encode('utf-8')


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


class Exporter:
    """OTLP/JSON POSTs with bounded attempts, then a cooldown that sheds load on a dead collector."""

    def __init__(self, url, opts, report):
        self.url = url
        self.opts = opts
        self.report = report
        self.budget = (opts.timeout * (opts.retries + 1)
                       + opts.backoff * sum(2 ** n for n in range(opts.retries)) + poll)
        self.headers = {'Content-Type': 'application/json; charset=utf-8',
                        'Accept': 'application/json',
                        'User-Agent': 'bloodline-otlp-forward/1'}
        self.failed = 0
        self.transport = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
        self.cooldown_until = 0.0
        self.details = 0

    def cooling(self):
        return stamp() < self.cooldown_until

    def note(self, kind, attempt, spans, detail):
        if self.details >= self.opts.error_events:
            return
        self.details += 1
        self.report.line('failed', kind=kind, attempt=attempt, spans=spans, detail=detail,
                         endpoint=host_of(self.url))
        if self.details == self.opts.error_events:
            self.report.line('failed', kind='suppressing', endpoint=host_of(self.url))

    def post(self, payload, spans, deadline):
        """Send one batch within deadline. Returns (ok, kind); kind is a diagnostic label."""
        attempt = 0
        while True:
            remaining = deadline - stamp()
            if remaining <= 0:
                return False, 'deadline'
            started = stamp()
            outcome = None
            try:
                request = urllib.request.Request(self.url, data=payload, headers=self.headers,
                                                 method='POST')
                with self.transport.open(request,
                                           timeout=min(self.opts.timeout, remaining)) as reply:
                    reply.read(4096)
            except urllib.error.HTTPError as err:
                # A collector error body can echo span data: only the status number is reported.
                # A 3xx on POST is never followed with a body, so spans cannot be redirected out.
                code = err.code
                outcome = ('status' + str(code), str(code), code in (408, 429) or code >= 500)
                drain(err)
            except (TimeoutError, socket.timeout):
                self.report.add('timeouts')
                outcome = ('timeout', str(self.opts.timeout), True)
            except urllib.error.URLError as err:
                # err.reason is a locally produced OSError, never payload or server text.
                remote = isinstance(err.reason, OSError)
                timed = isinstance(err.reason, (TimeoutError, socket.timeout))
                if timed:
                    self.report.add('timeouts')
                outcome = ('timeout' if timed else 'unreachable' if remote else 'error',
                           str(self.opts.timeout) if timed else
                           type(err.reason).__name__ if remote else 'Unknown', remote or timed)
            except (OSError, ValueError) as err:
                outcome = ('error', type(err).__name__, False)
            if outcome is None:
                self.failed = 0
                if self.cooldown_until:
                    self.cooldown_until = 0.0
                    self.report.line('recovered', endpoint=host_of(self.url))
                self.report.add('requests')
                self.report.add('sent_spans', spans)
                self.report.add('send_ms', int((stamp() - started) * 1000))
                return True, 'ok'
            kind, detail, retryable = outcome
            attempt += 1
            self.note(kind, attempt - 1, spans, detail)
            if not retryable or attempt > self.opts.retries:
                return False, kind
            pause = min(self.opts.backoff * 2 ** (attempt - 1), max(0.0, deadline - stamp()))
            if pause > 0:
                time.sleep(pause)

    def shed(self, batch, kind):
        """Account for a batch that will not be sent and arm the cooldown when needed."""
        self.report.add('dropped_shutdown' if kind == 'deadline' else 'dropped_export', batch.spans)
        self.failed += 1
        if self.failed >= self.opts.max_failures:
            self.failed = 0
            self.cooldown_until = stamp() + self.opts.cooldown
            self.report.add('cooldown_events')
            self.report.line('cooldown', seconds=self.opts.cooldown, spans=batch.spans,
                             kind=kind, endpoint=host_of(self.url))
        return batch.spans


def flush(batch, exporter, report, deadline):
    """Send or shed one batch. Returns spans lost."""
    if not batch.spans:
        return 0
    report.add('batches')
    if exporter.cooling():
        report.add('dropped_cooldown', batch.spans)
        return batch.spans
    ok, kind = exporter.post(batch.payload(), batch.spans, deadline)
    return 0 if ok else exporter.shed(batch, kind)


def feed(stream, pending, opts, report, stopped):
    """Parse every complete line off the stream; never block the emitting app on a full queue."""
    source = LineReader(stream, opts.line_limit)
    try:
        while not stopped.is_set():
            kind, line = source.read()
            if kind == 'eof':
                break
            report.add('lines')
            if kind == 'oversize':
                report.add('oversize_lines')
                continue
            entries, spans = read_request(line, report)
            if entries is None:
                continue
            try:
                pending.put_nowait((entries, spans))
            except queue.Full:
                report.add('dropped_queue', spans)
    except (OSError, ValueError):
        report.add('read_errors')
    finally:
        while not stopped.is_set():
            try:
                pending.put(end_of_stream, timeout=poll)
                return
            except queue.Full:
                pass


def read_request(line, report):
    try:
        request = json.loads(line)
    except ValueError:
        request = None
    entries = request.get('resourceSpans') if isinstance(request, dict) else None
    if not isinstance(entries, list) or not entries:
        report.add('invalid_lines')
        return None, 0
    return entries, count_spans(entries)


def count_spans(entries):
    total = 0
    for entry in entries:
        if not isinstance(entry, dict):
            continue
        for scoped in entry.get('scopeSpans') or []:
            if isinstance(scoped, dict) and isinstance(scoped.get('spans'), list):
                total += len(scoped['spans'])
    return total


def forward(opts, report, stream=None):
    endpoint = resolve_endpoint(opts.endpoint, os.environ)
    if not is_loopback(endpoint) or urllib.parse.urlsplit(endpoint).username is not None:
        sys.stderr.write('ERROR: refusing to forward spans to {0}: not loopback or contains credentials. '
                         'Use a local Collector without URL credentials.\n'.format(host_of(endpoint)))
        return 1
    exporter = Exporter(endpoint, opts, report)
    report.line('start', endpoint=host_of(endpoint), batch_spans=opts.batch_size,
                batch_bytes=opts.batch_bytes, flush_ms=int(opts.flush * 1000),
                timeout_ms=int(opts.timeout * 1000), retries=opts.retries, queue=opts.queue,
                grace_ms=int(opts.grace * 1000))
    pending = queue.Queue(maxsize=opts.queue)
    stopped = threading.Event()
    threading.Thread(target=feed, args=(stream if stream is not None else sys.stdin.buffer,
                                        pending, opts, report, stopped), daemon=True).start()
    batch = Batch(opts.batch_size, opts.batch_bytes)
    lost = 0
    last_stats = stamp()
    interrupted = False
    try:
        while True:
            wait = max(0.001, opts.flush - (stamp() - batch.opened)) if batch.spans else poll
            try:
                item = pending.get(True, wait)
            except queue.Empty:
                item = None
            if item is end_of_stream:
                break
            if item is not None:
                entries, spans = item
                report.add('spans_read', batch.add(entries))
                if batch.rejected:
                    report.add('spans_rejected', batch.rejected)
                    batch.rejected = 0
            if batch.spans and (batch.full() or stamp() - batch.opened >= opts.flush):
                lost += flush(batch, exporter, report, stamp() + exporter.budget)
                batch = Batch(opts.batch_size, opts.batch_bytes)
            report.losses()
            if opts.stats > 0 and stamp() - last_stats >= opts.stats:
                last_stats = stamp()
                report.line('stats', **report.snapshot())
    except KeyboardInterrupt:
        stopped.set()
        interrupted = True
    lost += flush(batch, exporter, report, stamp() + opts.grace)
    totals = report.snapshot()
    report.losses(force=True)
    totals['dropped_spans'] = lost + totals.get('dropped_queue', 0)
    totals['forwarded_spans'] = totals.get('sent_spans', 0)
    totals['unusable_lines'] = totals.get('invalid_lines', 0) + totals.get('oversize_lines', 0)
    totals['unusable_spans'] = totals.get('spans_rejected', 0)
    report.line('stats', **totals)
    loss = totals['dropped_spans'] or totals['unusable_lines'] or totals['unusable_spans']
    return 2 if loss or interrupted else 0


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description='Forward newline OTLP/JSON spans from stdin to a loopback OpenTelemetry '
                    'Collector over HTTP JSON, with bounded batching and loss-only backpressure.')
    parser.add_argument('--endpoint', help='Collector base or traces URL. Falls back to '
                        'OTEL_EXPORTER_OTLP_TRACES_ENDPOINT, then OTEL_EXPORTER_OTLP_ENDPOINT, '
                        'then ' + default_endpoint + '.')
    parser.add_argument('--timeout', type=float, default=3.0, help='seconds per attempt (3)')
    parser.add_argument('--retries', type=int, default=1, help='extra attempts per batch (1)')
    parser.add_argument('--backoff', type=float, default=0.2, help='first retry delay (0.2)')
    parser.add_argument('--batch-size', type=int, default=256, help='max spans per POST (256)')
    parser.add_argument('--batch-bytes', type=int, default=262144, help='max payload bytes (262144)')
    parser.add_argument('--flush', type=float, default=0.5, help='seconds a batch may wait (0.5)')
    parser.add_argument('--queue', type=int, default=2048, help='buffered parsed lines (2048)')
    parser.add_argument('--line-limit', type=int, default=262144, help='max bytes per line (262144)')
    parser.add_argument('--max-failures', type=int, default=3,
                        help='consecutive failed batches before cooldown (3)')
    parser.add_argument('--cooldown', type=float, default=5.0, help='seconds to shed load (5)')
    parser.add_argument('--grace', type=float, default=2.0,
                        help='seconds for the final flush after EOF (2)')
    parser.add_argument('--stats', type=float, default=0.0,
                        help='stats line every N seconds; 0 disables (0)')
    parser.add_argument('--error-events', type=int, default=20,
                        help='failure lines before suppressing (20)')
    parser.add_argument('--quiet', action='store_true', help='suppress all diagnostics')
    opts = parser.parse_args(argv)
    for name, floor in (('timeout', 0.001), ('retries', 0), ('backoff', 0.0), ('flush', 0.001),
                        ('batch_size', 1), ('batch_bytes', 1024), ('queue', 1),
                        ('line_limit', 65536), ('max_failures', 1), ('cooldown', 0.0),
                        ('grace', 0.001), ('stats', 0.0), ('error_events', 0)):
        if getattr(opts, name) < floor:
            parser.exit(1, 'ERROR: --{0} must be at least {1}\n'.format(
                name.replace('_', '-'), floor))
    return opts


def raise_interrupt(signum, frame):
    """Treat a supervisor SIGTERM like Ctrl-C so the tail batch still flushes and reports."""
    raise KeyboardInterrupt


def main(argv=None):
    opts = parse_args(sys.argv[1:] if argv is None else argv)
    try:
        signal.signal(signal.SIGTERM, raise_interrupt)
    except (AttributeError, ValueError, OSError):
        pass
    return forward(opts, Report(opts.quiet), sys.stdin.buffer)


if __name__ == '__main__':
    sys.exit(main())
