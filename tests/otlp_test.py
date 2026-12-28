"""Loopback fake-collector checks for tools/otlp_forward.py: stdlib only, no collector install.

Every case points the forwarder at a 127.0.0.1 server bound to an ephemeral port, so the suite is
safe to run concurrently in a shared checkout. The last case uses the prebuilt bin/traced when it
exists and port 18485 is free, and reports itself as skipped otherwise.
"""

import http.client
import http.server
import json
import os
import socket
import subprocess
import sys
import threading
import time
from pathlib import Path

root = Path(__file__).resolve().parent.parent
tool = root / 'tools' / 'otlp_forward.py'
python = sys.executable or 'python3'
secret = 'demo-secret-marker-91'
checks = []


def check(fn):
    checks.append(fn)
    return fn


def span(trace, sid, route=''):
    attributes = [{'key': 'http.request.method', 'value': {'stringValue': 'GET'}},
                  {'key': 'url.scheme', 'value': {'stringValue': 'http'}}]
    if route:
        attributes.append({'key': 'http.route', 'value': {'stringValue': route}})
    attributes.append({'key': 'demo.marker', 'value': {'stringValue': secret}})
    return {'traceId': trace, 'spanId': sid, 'name': 'GET ' + route if route else 'GET',
            'kind': 2, 'flags': 1, 'startTimeUnixNano': '1798446038460214000',
            'endTimeUnixNano': '1798446038460214917', 'attributes': attributes,
            'status': {'code': 0}}


def hexid(i, width=32):
    return ('%0' + str(width) + 'x') % (i + 1)


def request(i, route='/orders/{id}'):
    return line([span(hexid(i), '%016x' % (i + 1), route)])


def line(spans, service='dx', scope='bloodline.http'):
    """One export request, shaped exactly like bloodline/observe.blood export_span."""
    body = {'resourceSpans': [{'resource': {'attributes': [{'key': 'service.name',
                                                            'value': {'stringValue': service}}]},
                               'scopeSpans': [{'scope': {'name': scope}, 'spans': list(spans)}]}]}
    return json.dumps(body, separators=(',', ':')) + '\n'


def loads(body):
    try:
        return json.loads(body)
    except ValueError:
        return None


def flatten(payload):
    found = []
    for entry in (payload or {}).get('resourceSpans') or []:
        for scoped in entry.get('scopeSpans') or []:
            found += [item.get('traceId') for item in scoped.get('spans') or []]
    return found


class State:
    """mode: ok answers 200, stall sleeps delay first, gate holds every response until released."""

    def __init__(self, mode='ok', delay=0.0, failures=0, status=503, echo=False):
        self.lock = threading.Lock()
        self.received = []
        self.mode = mode
        self.delay = delay
        self.failures = failures
        self.status = status
        self.echo = echo
        self.gate = threading.Event()

    def take(self, path, ctype, body):
        with self.lock:
            payload = loads(body)
            self.received.append({'path': path, 'type': ctype, 'spans': flatten(payload),
                                  'payload': payload, 'body': body})
            fail = self.failures > 0
            if fail:
                self.failures -= 1
            return ({'delay': self.delay if self.mode == 'stall' else 0.0,
                     'gate': self.mode == 'gate',
                     'status': self.status if fail else 200,
                     'echo': self.echo and fail})

    def count(self):
        with self.lock:
            return len(self.received), sum(len(entry['spans']) for entry in self.received)


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = 'fake-collector/1'
    protocol_version = 'HTTP/1.1'

    def do_POST(self):
        try:
            body = self.rfile.read(int(self.headers.get('Content-Length') or 0))
            answer = self.server.state.take(self.path, self.headers.get('Content-Type'), body)
            if answer['delay']:
                time.sleep(answer['delay'])
            if answer['gate']:
                self.server.state.gate.wait(10)
            if answer['status'] == 200:
                payload = b'{}'
            elif answer['echo']:
                payload = b'{"detail":"rejected: ' + body[:4000] + b'"}'
            else:
                payload = b'{"detail":"unavailable"}'
            self.send_response(answer['status'])
            self.send_header('Content-Type', 'application/json')
            self.send_header('Content-Length', str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)
        except (OSError, ValueError):
            self.close_connection = True

    def log_message(self, *args):
        pass


class Collector:
    """Loopback HTTP server on an ephemeral port."""

    def __init__(self, **mode):
        self.state = State(**mode)
        self.server = http.server.ThreadingHTTPServer(('127.0.0.1', 0), Handler)
        self.server.state = self.state
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    @property
    def port(self):
        return self.server.server_address[1]

    @property
    def base(self):
        return 'http://127.0.0.1:{0}'.format(self.port)

    def release(self):
        self.state.gate.set()

    def stop(self):
        self.state.gate.set()
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)


def closed_port():
    with socket.socket() as probe:
        probe.bind(('127.0.0.1', 0))
        return probe.getsockname()[1]


def run(stdin_lines, args, env=None, limit=40):
    environ = dict(os.environ)
    for name in ('OTEL_EXPORTER_OTLP_ENDPOINT', 'OTEL_EXPORTER_OTLP_TRACES_ENDPOINT'):
        environ.pop(name, None)
    environ.update(env or {})
    started = time.monotonic()
    proc = subprocess.run([python, str(tool)] + list(args), input=stdin_lines.encode('utf-8'),
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=environ,
                          timeout=limit)
    return proc.returncode, proc.stdout, proc.stderr.decode('utf-8', 'replace'), \
        time.monotonic() - started


def pump(chunks, args, head, gap=0.6, limit=40):
    """Feed chunks with a pause after `head` of them so timing windows are observable."""
    proc = subprocess.Popen([python, str(tool)] + list(args), stdin=subprocess.PIPE,
                            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    try:
        for index, chunk in enumerate(chunks):
            proc.stdin.write(chunk.encode('utf-8'))
            proc.stdin.flush()
            if index + 1 == head:
                time.sleep(gap)
        proc.stdin.close()
        proc.wait(timeout=limit)
    finally:
        if proc.poll() is None:
            proc.kill()
        err = proc.stderr
        text = err.read().decode('utf-8', 'replace') if err is not None else ''
    return proc.returncode, text


def events(text):
    parsed = []
    for raw in text.splitlines():
        body = loads(raw)
        if isinstance(body, dict) and str(body.get('event', '')).startswith('otlp_forward.'):
            parsed.append(body)
    return parsed


def stats(text):
    final = [event for event in events(text) if event['event'] == 'otlp_forward.stats']
    assert final, ('missing stats line', text)
    return final[-1]


def kinds(text, event='otlp_forward.failed'):
    return [entry.get('kind') for entry in events(text) if entry['event'] == event]


def expect_no_secret(text, label):
    for needle in (secret, 'demo.marker', 'stringValue'):
        if needle in text:
            raise AssertionError('{0} leaked span content: {1}'.format(label, needle))


def verify_collector(state, label):
    for entry in state.received:
        if entry['path'] != '/v1/traces':
            raise AssertionError('{0} posted to {1}'.format(label, entry['path']))
        if not (entry['type'] or '').startswith('application/json'):
            raise AssertionError('{0} posted {1}'.format(label, entry['type']))


def reconcile(total, text, label):
    body = stats(text)
    if body.get('sent_spans', 0) + body.get('dropped_spans', 0) != total:
        raise AssertionError('{0} accounting: {1} sent + {2} dropped != {3} in {4}'.format(
            label, body.get('sent_spans', 0), body.get('dropped_spans', 0), total, body))
    return body


@check
def batch_bounds_and_eof_flush():
    """--batch-size must trigger before --flush, and EOF must flush the tail immediately."""
    collector = Collector()
    try:
        data = ''.join(request(i) for i in range(7))
        code, _, text, elapsed = run(data, ['--endpoint', collector.base, '--batch-size', '4',
                                            '--flush', '30', '--grace', '1'])
        assert code == 0, (code, text)
        assert elapsed < 5, 'EOF waited for the flush interval: {0}s'.format(elapsed)
        posts, spans = collector.state.count()
        assert posts == 2 and spans == 7, (posts, spans, text)
        assert sorted(collector.state.received[0]['spans']) == sorted(hexid(i)
                                                                     for i in range(4))
        assert sorted(collector.state.received[1]['spans']) == sorted(hexid(i)
                                                                     for i in range(4, 7))
        verify_collector(collector.state, 'batching')
        expect_no_secret(text, 'batching')
        print('  bounded 7 spans into 2 POSTs (4 + 3) and flushed the tail at EOF in {0:.2f}s'
              .format(elapsed))
    finally:
        collector.stop()


@check
def coalescing_and_multiple_resources():
    """Same (resource, scope) merges into one entry; distinct resources stay separate."""
    collector = Collector()
    try:
        data = (request(1) + request(2)
                + line([span(hexid(3), '%016x' % 3), span(hexid(4), '%016x' % 4)])
                + request(5, route='/health') + line(request_spans(6), service='other'))
        code, _, text, _ = run(data, ['--endpoint', collector.base, '--batch-size', '32',
                                      '--grace', '1'])
        assert code == 0, (code, text)
        posts, spans = collector.state.count()
        assert posts == 1 and spans == 6, (posts, spans, text)
        payload = collector.state.received[0]['payload']
        services = [attribute['value']['stringValue']
                    for entry in payload['resourceSpans']
                    for attribute in entry['resource']['attributes']]
        scopes = [scoped['scope']['name'] for entry in payload['resourceSpans']
                  for scoped in entry['scopeSpans']]
        assert sorted(services) == ['dx', 'other'], services
        assert scopes == ['bloodline.http', 'bloodline.http'], scopes
        assert [len(scoped['spans']) for entry in payload['resourceSpans']
                for scoped in entry['scopeSpans']] == [5, 1]
        print('  coalesced 5 requests into 2 merged resource entries and 6 spans')
    finally:
        collector.stop()


def request_spans(i):
    return [span(hexid(i), '%016x' % i)]


@check
def invalid_oversize_and_bad_ids():
    collector = Collector()
    try:
        good = line(request_spans(9))
        garbage = 'not-json {0}\n'.format(secret)
        huge = line([span(hexid(10), '%016x' % 10, route='x' * 80000)])
        forged = line([{'traceId': 'zz', 'spanId': '', 'name': 'GET'}])
        data = garbage + '{"other":1}\n' + '\n' + huge + good + forged
        code, _, text, _ = run(data, ['--endpoint', collector.base, '--line-limit', '65536',
                                      '--grace', '1'])
        assert code == 2, (code, text)
        body = stats(text)
        assert body.get('invalid_lines', 0) == 3, body      # garbage, {"other":1}, blank line
        assert body.get('oversize_lines', 0) == 1, body     # the 80 KB route line
        assert body.get('spans_rejected', 0) == 1, body     # the forged ids
        assert body.get('sent_spans', 0) == 1, body
        assert body.get('dropped_spans', 0) == 0, body
        assert collector.state.count() == (1, 1), collector.state.count()
        expect_no_secret(text, 'invalid input')
        drops = [event for event in events(text) if event['event'] == 'otlp_forward.drop']
        assert drops and drops[0]['invalid'] >= 1 and drops[0]['oversize'] == 1, drops
        print('  counted {0} invalid, {1} oversize and {2} malformed-id records, forwarded only '
              'the usable span'.format(body['invalid_lines'], body['oversize_lines'],
                                       body['spans_rejected']))
    finally:
        collector.stop()


@check
def timeout_diagnostics_are_bounded():
    collector = Collector(mode='stall', delay=1.5)
    try:
        data = ''.join(request(i) for i in range(3))
        code, _, text, elapsed = run(data, ['--endpoint', collector.base, '--timeout', '0.2',
                                           '--retries', '0', '--grace', '0.5', '--batch-size', '1'])
        assert code == 2, (code, text)
        body = stats(text)
        assert body.get('timeouts', 0) == 3, body
        assert body.get('sent_spans', 0) == 0, body
        assert body.get('dropped_spans', 0) == 3, body
        assert elapsed < 6, 'stalled collector was not bounded: {0}s'.format(elapsed)
        assert kinds(text) == ['timeout'] * 3, text
        expect_no_secret(text, 'timeout path')
        print('  {0} timeouts, {1} spans dropped, done in {2:.2f}s against a stalled collector'
              .format(body['timeouts'], body['dropped_spans'], elapsed))
    finally:
        collector.stop()


@check
def retry_then_success():
    collector = Collector(failures=1, status=503)
    try:
        code, _, text, _ = run(request(1), ['--endpoint', collector.base, '--retries', '2',
                                            '--backoff', '0.05', '--grace', '1'])
        assert code == 0, (code, text)
        body = stats(text)
        assert body.get('requests', 0) == 1 and body.get('sent_spans', 0) == 1, body
        assert collector.state.count()[0] == 2, collector.state.count()
        assert not any(event['event'] == 'otlp_forward.cooldown' for event in events(text)), text
        print('  retried one 503 batch and delivered the span without loss')
    finally:
        collector.stop()


@check
def cooldown_and_recovery():
    """Two 503 batches arm the cooldown; a later batch after the window must recover."""
    collector = Collector(failures=2, status=503)
    try:
        chunks = [request(i) for i in range(5)]
        code, text = pump(chunks, ['--endpoint', collector.base, '--batch-size', '1',
                                   '--flush', '0.2', '--max-failures', '2', '--cooldown', '0.3',
                                   '--retries', '0', '--grace', '1'], head=2, gap=0.8)
        assert code == 2, (code, text)
        body = stats(text)
        assert kinds(text)[:2] == ['status503', 'status503'], text
        assert body.get('cooldown_events', 0) == 1, body
        assert body.get('dropped_cooldown', 0) >= 0, body
        assert body.get('sent_spans', 0) >= 3, body
        assert any(event['event'] == 'otlp_forward.recovered' for event in events(text)), text
        reconcile(5, text, 'cooldown')
        expect_no_secret(text, 'recovery path')
        print('  cooled down after two 503 batches, then recovered and sent {0} of 5 spans'
              .format(body['sent_spans']))
    finally:
        collector.stop()


@check
def dead_collector_sheds_load():
    port = closed_port()
    data = ''.join(request(i) for i in range(60))
    code, _, text, elapsed = run(data, ['--endpoint', 'http://127.0.0.1:{0}'.format(port),
                                        '--batch-size', '2', '--timeout', '0.2', '--retries', '0',
                                        '--max-failures', '2', '--cooldown', '0.6', '--grace', '0.5'])
    assert code == 2, (code, text)
    body = stats(text)
    assert body.get('cooldown_events', 0) >= 1, body
    assert body.get('sent_spans', 0) == 0, body
    assert elapsed < 8, 'cooldown did not shed load: {0}s'.format(elapsed)
    reconcile(60, text, 'dead collector')
    expect_no_secret(text, 'dead collector')
    assert all(event['detail'] == 'ConnectionRefusedError'
               for event in events(text) if event['event'] == 'otlp_forward.failed'), text
    print('  shed all 60 spans against a closed port in {0:.2f}s through {1} cooldown windows'
          .format(elapsed, body['cooldown_events']))


@check
def queue_overflow_drops_and_reconciles():
    collector = Collector(mode='gate')
    try:
        total = 400
        data = ''.join(request(i) for i in range(total))
        started = time.monotonic()
        timer = threading.Timer(0.8, collector.release)
        timer.start()
        try:
            code, _, text, _ = run(data, ['--endpoint', collector.base, '--queue', '8',
                                          '--batch-size', '1', '--timeout', '5', '--retries', '0',
                                          '--grace', '2', '--stats', '0.2'])
        finally:
            timer.cancel()
        body = stats(text)
        assert code == 2, (code, body)
        assert body.get('lines', 0) == total, body
        assert body.get('dropped_queue', 0) > 0, body
        assert body.get('dropped_queue', 0) < total, body
        assert body.get('sent_spans', 0) >= 1, body
        assert body.get('spans_read', 0) + body.get('dropped_queue', 0) == total, body
        assert time.monotonic() - started < 20, 'gated collector stalled the whole run'
        reconcile(total, text, 'overflow')
        expect_no_secret(text, 'overflow path')
        print('  bounded queue shed {0} of {1} spans while the collector held a connection'
              .format(body['dropped_queue'], total))
    finally:
        collector.stop()


@check
def loopback_guard_and_credential_masking():
    remote = 'http://forwarder:hw@example.invalid:4318/v1/traces?token=abc123'
    code, _, text, _ = run(request(1), ['--endpoint', remote])
    assert code == 1, (code, text)
    assert 'not loopback' in text, text
    for needle in ('hw', 'abc123', 'forwarder', secret):
        if needle in text:
            raise AssertionError('unsafe endpoint text: {0}'.format(needle))
    port = closed_port()
    code, _, text, _ = run(request(1), ['--endpoint', 'http://u:p@127.0.0.1:{0}'.format(port),
                                        '--retries', '0', '--timeout', '0.2', '--grace', '0.3'])
    assert code == 1, (code, text)
    assert 'u:p@' not in text, text
    assert '127.0.0.1:{0}'.format(port) in text, text
    print('  refused a non-loopback endpoint and masked userinfo/query in every diagnostic')


@check
def localhost_names_resolve_as_loopback():
    for name in ('localhost', '[::1]'):
        port = closed_port()
        code, _, text, _ = run(request(1), ['--endpoint', 'http://{0}:{1}'.format(name, port),
                                            '--retries', '0', '--timeout', '0.2', '--grace', '0.3'])
        assert code == 2, (name, code, text)
        assert 'not loopback' not in text, (name, text)
    print('  accepted localhost and [::1] as loopback targets')


@check
def collector_error_bodies_are_not_logged():
    collector = Collector(failures=99, status=400, echo=True)
    try:
        data = ''.join(request(i) for i in range(5))
        code, _, text, _ = run(data, ['--endpoint', collector.base, '--batch-size', '1',
                                      '--retries', '0', '--error-events', '3',
                                      '--max-failures', '99', '--grace', '0.5'])
        assert code == 2, (code, text)
        expect_no_secret(text, 'collector echo')
        assert collector.state.count()[0] == 5, collector.state.count()
        reported = kinds(text)
        assert reported == ['status400'] * 3 + ['suppressing'], reported
        for event in events(text):
            allowed = {'event', 'kind', 'attempt', 'spans', 'detail', 'endpoint'}
            if event['event'] == 'otlp_forward.failed':
                assert set(event) <= allowed, event
        print('  logged status only for 5 rejected batches and suppressed the burst')
    finally:
        collector.stop()


@check
def quiet_and_empty_streams():
    collector = Collector()
    try:
        code, out, text, _ = run(request(1), ['--endpoint', collector.base, '--quiet'])
        assert code == 0 and text == '' and out == b'', (code, text)
        assert collector.state.count() == (1, 1), collector.state.count()
        code, _, text, _ = run('', ['--endpoint', collector.base, '--quiet'])
        assert code == 0 and text == '', (code, text)
        code, _, text, _ = run('', ['--endpoint', collector.base])
        assert code == 0, (code, text)
        body = stats(text)
        assert body.get('lines', 0) == 0 and body.get('dropped_spans') == 0, body
        print('  honoured --quiet and closed an empty stream with exit 0 and a stats line')
    finally:
        collector.stop()


@check
def endpoint_resolution_and_precedence():
    collector = Collector()
    other = Collector()
    try:
        code, _, text, _ = run(request(1), [], env={'OTEL_EXPORTER_OTLP_ENDPOINT':
                                                    collector.base + '/'})
        assert code == 0, (code, text)
        assert collector.state.count() == (1, 1), collector.state.count()
        verify_collector(collector.state, 'env base')
        code, _, text, _ = run(request(2), ['--endpoint', other.base],
                               env={'OTEL_EXPORTER_OTLP_TRACES_ENDPOINT': collector.base + '/v1/traces'})
        assert code == 0, (code, text)
        assert other.state.count() == (1, 1) and collector.state.count() == (1, 1), \
            (other.state.count(), collector.state.count())
        start = [event for event in events(text) if event['event'] == 'otlp_forward.start']
        assert start[0]['endpoint'] == other.base + '/v1/traces', text
        code, _, text, _ = run(request(3), [], env={
            'OTEL_EXPORTER_OTLP_ENDPOINT': collector.base,
            'OTEL_EXPORTER_OTLP_TRACES_ENDPOINT': other.base + '/custom'})
        assert code == 0, (code, text)
        assert other.state.count()[0] == 2 and other.state.received[1]['path'] == '/custom', \
            other.state.received
        assert collector.state.count()[0] == 1, collector.state.count()
        print('  resolved base URLs to /v1/traces, kept explicit paths, and ordered flag over env')
    finally:
        other.stop()
        collector.stop()


@check
def sample_traced_end_to_end():
    """Real bin/traced OTLP stdout through the forwarder, when the binary is available."""
    binary = root / 'bin' / 'traced'
    with socket.socket() as probe:
        if not binary.exists():
            print('  skipped: bin/traced not built (blood build sample.traced.main -o bin/traced)')
            return
        if probe.connect_ex(('127.0.0.1', 18485)) == 0:
            print('  skipped: port 18485 is busy in this shared checkout')
            return
    collector = Collector()
    proc = subprocess.Popen([str(binary)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    forwarder = None
    ids = []
    try:
        deadline = time.monotonic() + 8
        while time.monotonic() < deadline:
            try:
                client = http.client.HTTPConnection('127.0.0.1', 18485, timeout=2)
                try:
                    client.request('GET', '/health')
                    reply = client.getresponse()
                    ids.append(reply.getheader('X-Request-Id'))
                    reply.read()
                finally:
                    client.close()
                break
            except OSError:
                if proc.poll() is not None:
                    raise AssertionError('traced sample exited with {0}'.format(proc.returncode))
                time.sleep(0.05)
        else:
            raise AssertionError('traced sample never accepted a request')
        forwarder = subprocess.Popen([python, str(tool), '--endpoint', collector.base,
                                      '--flush', '0.2', '--grace', '1'],
                                     stdin=proc.stdout, stdout=subprocess.DEVNULL,
                                     stderr=subprocess.PIPE)
        proc.stdout.close()
        for path in ('/orders/42', '/health', '/orders/7'):
            client = http.client.HTTPConnection('127.0.0.1', 18485, timeout=5)
            try:
                client.request('GET', path, headers={'traceparent':
                                                     '00-{0}-1111111111111111-01'.format('ab' * 16)})
                reply = client.getresponse()
                ids.append(reply.getheader('X-Request-Id'))
                reply.read()
            finally:
                client.close()
        time.sleep(0.8)
        forwarder.terminate()
        out = forwarder.communicate(timeout=10)[1].decode('utf-8', 'replace')
        posts, spans = collector.state.count()
        assert posts >= 1 and spans >= 3, (posts, spans, out)
        body = stats(out)
        assert body.get('invalid_lines', 0) == 0 and body.get('oversize_lines', 0) == 0, body
        assert body.get('spans_rejected', 0) == 0, body
        spans_seen = [item for received in collector.state.received
                      for entry in received['payload']['resourceSpans']
                      for scoped in entry['scopeSpans'] for item in scoped['spans']]
        trusted = [item for item in spans_seen if item['traceId'] == 'ab' * 16]
        assert len({item['spanId'] for item in spans_seen}) == spans, 'duplicate spans'
        assert {item['spanId'] for item in spans_seen} <= set(ids), (spans_seen, ids)
        assert len(trusted) >= 3, spans_seen
        assert all(item.get('parentSpanId') == '1111111111111111' and item['flags'] == 1
                   and item['kind'] == 2 for item in trusted), trusted
        first = collector.state.received[0]['payload']['resourceSpans'][0]
        assert {'key': 'service.name', 'value': {'stringValue': 'dx'}} in \
            first['resource']['attributes'], first
        print('  forwarded {0} live spans from bin/traced in {1} OTLP/JSON POSTs, correlated '
              'with X-Request-Id and the traceparent'.format(spans, posts))
    finally:
        if forwarder is not None and forwarder.poll() is None:
            forwarder.kill()
            forwarder.communicate(timeout=5)
        proc.kill()
        proc.communicate(timeout=5)
        collector.stop()


def main():
    if not tool.exists():
        raise SystemExit('missing {0}'.format(tool))
    failures = 0
    for case in checks:
        try:
            case()
        except AssertionError as error:
            failures += 1
            print('{0} FAILED: {1!r}'.format(case.__name__, error))
        except Exception as error:  # noqa: BLE001 - surface harness bugs as failures too
            failures += 1
            print('{0} ERROR: {1!r}'.format(case.__name__, error))
    if failures:
        raise SystemExit('{0} of {1} otlp_forward cases failed'.format(failures, len(checks)))
    print('otlp_forward passed {0} loopback cases: bounded batching, coalescing, framing, '
          'timeout, cooldown, retry, queue drop, loopback guard, payload-free diagnostics, '
          'endpoint resolution'.format(len(checks)))


if __name__ == '__main__':
    main()
