"""Black-box HTTP contract checks for the deals demo server.
Run: python3 tests/business.py path-to-compiled-server
Loopback only. The binary owns 127.0.0.1:18520, is launched with no args, and keeps state in memory."""
import http.client
import json
import os
import re
import socket
import subprocess
import sys
import tempfile
import threading
import time

host = '127.0.0.1'
port = 18520
readiness = 20
request_timeout = 25
race = 100
suspect = re.compile(r'(?i)panicked|panic\[|^panic:|stack trace|traceback \(most recent call last\)|SIGSEGV|SIGABRT')


class Reply:
    def __init__(self, status, body, headers):
        self.status = status
        self.body = body
        self.headers = headers

    def header(self, name):
        return self.headers.get(name.lower())

    def json(self):
        try:
            return json.loads(self.body.decode('utf-8'))
        except Exception:
            return None

    def brief(self):
        return (self.status, self.body[:120], self.header('etag'), self.header('idempotent-replayed'))


def raw(method, path, body=None, **fields):
    """One request per connection: no keep-alive framing can mask a server fault."""
    out = {'Host': '{0}:{1}'.format(host, port)}
    for key, value in fields.items():
        if value is not None:
            out[key.replace('_', '-')] = str(value)
    conn = http.client.HTTPConnection(host, port, timeout=request_timeout)
    try:
        conn.request(method, path, body=body, headers=out)
        reply = conn.getresponse()
        return Reply(reply.status, reply.read(), {k.lower(): v for k, v in reply.getheaders()})
    finally:
        conn.close()


def envelope(action='approve', note='ok'):
    return json.dumps({'action': action, 'data': {'note': note}}).encode()


def call(method='POST', path='/api/deals/7', body=None, role='member', match='"1"', key='k', media='application/json'):
    """Defaults to the smallest legal approve at revision 1; pass None to omit a header."""
    return raw(method, path, envelope() if body is None and method == 'POST' else body,
               content_type=media, x_demo_role=role, if_match=match, idempotency_key=key)


def expect(reply, status, label):
    if reply.status != status:
        raise RuntimeError('{0}: wanted {1}, got {2}'.format(label, status, reply.brief()))
    return reply


def etag(reply, quoted, label):
    seen = reply.header('ETag')
    if seen != quoted:
        raise RuntimeError('{0}: wanted ETag {1}, got {2} {3}'.format(label, quoted, seen, reply.brief()))


def revision(reply, wanted, label):
    if 'json' not in (reply.header('Content-Type') or ''):
        raise RuntimeError('{0}: success without JSON media {1}'.format(label, reply.brief()))
    seen = reply.json()
    if seen != {'revision': wanted}:
        raise RuntimeError('{0}: wanted revision {1}, got {2} {3}'.format(label, wanted, seen, reply.brief()))


def guard():
    with socket.socket() as probe:
        probe.settimeout(.5)
        if probe.connect_ex((host, port)) == 0:
            raise RuntimeError('port busy, refusing to test an unknown listener')


def tail(log):
    log.flush()
    log.seek(0)
    return log.read()[-4000:].decode('utf-8', 'replace')


def wait_ready(binary, log):
    deadline = time.monotonic() + readiness
    seen = None
    while time.monotonic() < deadline:
        if binary.poll() is not None:
            raise RuntimeError('server exited before readiness: {0} {1}'.format(binary.returncode, tail(log)))
        try:
            seen = raw('GET', '/health')
            if seen.status == 200:
                return
        except OSError:
            pass
        time.sleep(.01)
    raise RuntimeError('never became ready on /health: {0} {1}'.format(seen and seen.brief(), tail(log)))


def stop(binary, log):
    if binary.poll() is None:
        binary.terminate()
        try:
            binary.wait(timeout=5)
        except subprocess.TimeoutExpired:
            binary.kill()
            binary.wait()


def fan_out(jobs):
    """Fire every job at once from its own thread and connection. Returns replies or faults in order."""
    if not jobs:
        return []
    gate = threading.Barrier(len(jobs))
    results = [None] * len(jobs)

    def worker(at, job):
        try:
            gate.wait(timeout=request_timeout)
            results[at] = job()
        except BaseException as fault:
            results[at] = fault

    threads = [threading.Thread(target=worker, args=(at, job), daemon=True) for at, job in enumerate(jobs)]
    for thread in threads:
        thread.start()
    for thread in threads:
        thread.join(request_timeout * 2)
        if thread.is_alive():
            raise RuntimeError('a concurrent request never returned')
    faults = [item for item in results if isinstance(item, BaseException)]
    if faults:
        raise RuntimeError('concurrent request failed: {0!r}'.format(faults[0]))
    return results


def basics():
    expect(raw('GET', '/health'), 200, 'health')
    # Only the member role, and only deal 7: these must not depend on the other headers being valid.
    expect(call(role=None), 403, 'missing role')
    expect(call(role='admin'), 403, 'non-member role')
    expect(call(role='Member'), 403, 'wrong-case role')
    expect(call(path='/api/deals/8'), 403, 'deal 8 as member')
    expect(call(path='/v1/deals/8'), 403, 'deal 8 on alias')
    # Rejections that must leave revision 1 intact.
    expect(call(match=None), 428, 'missing If-Match')
    expect(call(key=None), 422, 'missing Idempotency-Key')
    for label, stamp in (('unquoted If-Match', '1'), ('non-decimal If-Match', '"x"'),
                         ('zero If-Match', '"0"')):
        reply = call(match=stamp)
        if reply.status not in (400, 412, 422):
            raise RuntimeError('{0}: wanted a refusal, got {1}'.format(label, reply.brief()))
    for media in ('text/plain', 'application/x-www-form-urlencoded', None):
        reply = call(body=envelope(), media=media)
        if reply.status != 415:
            raise RuntimeError('non-JSON media {0!r} not refused: {1}'.format(media, reply.brief()))
    for label, body in (('broken json', b'{"action":'),
                        ('json array', b'[{"action":"approve"}]'),
                        ('json scalar', b'7'),
                        ('empty object', b'{}'),
                        ('missing data', b'{"action":"approve"}'),
                        ('unknown action', b'{"action":"explode","data":{"note":"ok"}}'),
                        ('duplicate action key', b'{"action":"approve","action":"reject","data":{"note":"ok"}}'),
                        ('duplicate data key', b'{"action":"approve","data":{"note":"ok","note":"x"}}'),
                        ('note not a string', b'{"action":"approve","data":{"note":7}}')):
        expect(call(body=body, key='k-bad-' + label.split()[0]), 422, label)
    # Nothing above may have consumed revision 1.
    return call(key='k-seed')


def replay(first):
    expect(first, 200, 'first approve')
    revision(first, 2, 'first approve')
    etag(first, '"2"', 'first approve')
    expect(call(key='k-seed', role=None), 403, 'anonymous replay')
    expect(call(key='k-seed', path='/api/deals/8'), 403, 'foreign resource replay')
    expect(call(key='k-seed', match='"2"'), 409, 'same key under another revision')
    again = call(key='k-seed', path='/v1/deals/7')
    expect(again, 200, 'exact replay')
    if again.body != first.body or again.header('ETag') != first.header('ETag'):
        raise RuntimeError('exact replay differs: {0} vs {1}'.format(first.brief(), again.brief()))
    if again.header('Idempotent-Replayed') != 'true':
        raise RuntimeError('exact replay without Idempotent-Replayed: {0}'.format(again.brief()))
    expect(call(key='k-seed', body=envelope(note='changed'), match='"1"'), 409, 'same key, changed note')
    stale = expect(call(key='k-stale', match='"1"'), 412, 'fresh key on stale revision')
    if stale.json().get('code') != 'stale_revision' or stale.header('X-Error-Code') != 'stale_revision':
        raise RuntimeError('stale revision missing stable problem code')
    if stale.header('Cache-Control') != 'no-store':
        raise RuntimeError('private failure must be uncacheable')
    alias = call(path='/v1/deals/7', key='k-alias', match='"2"', body=envelope(note='alias'))
    expect(alias, 200, 'alias route')
    revision(alias, 3, 'alias route')
    return 3


def duplicates(at):
    """One key, one body, one revision, 100 clients: one fresh advance, the rest replayed or busy."""
    job = lambda: call(key='k-race-dup', match='"{0}"'.format(at), body=envelope(note='race'))
    replies = fan_out([job] * race)
    won = [reply for reply in replies if reply.status == 200]
    if not won:
        raise RuntimeError('no duplicate submission succeeded: {0}'.format(
            [reply.brief() for reply in replies[:6]]))
    shapes = {(reply.body, reply.header('ETag')) for reply in won}
    if len(shapes) != 1:
        raise RuntimeError('duplicate submissions returned {0} distinct bodies'.format(len(shapes)))
    strays = [reply for reply in replies if reply.status not in (200, 409)]
    if strays:
        raise RuntimeError('{0} duplicate submissions were neither 200 nor 409 busy: {1}'.format(
            len(strays), [reply.brief() for reply in strays[:4]]))
    fresh = [reply for reply in won if reply.header('Idempotent-Replayed') != 'true']
    if len(fresh) != 1:
        raise RuntimeError('{0} duplicate submissions advanced the revision, wanted 1'.format(len(fresh)))
    revision(fresh[0], at + 1, 'duplicate winner')
    etag(fresh[0], '"{0}"'.format(at + 1), 'duplicate winner')
    expect(call(key='k-after-dup', match='"{0}"'.format(at)), 412, 'duplicate round advanced once')
    return at + 1


def unique_updates(at):
    """100 distinct keys on one revision: exactly one advance, every loser sees 412."""
    jobs = [lambda at=at, index=index: call(key='k-race-{0}'.format(index), match='"{0}"'.format(at),
                                            body=envelope(note='writer {0}'.format(index)))
            for index in range(race)]
    replies = fan_out(jobs)
    winners = [reply for reply in replies if reply.status == 200]
    if len(winners) != 1:
        raise RuntimeError('{0} unique updates succeeded, wanted 1: {1}'.format(
            len(winners), [reply.brief() for reply in replies[:6]]))
    revision(winners[0], at + 1, 'unique winner')
    etag(winners[0], '"{0}"'.format(at + 1), 'unique winner')
    losers = [reply for reply in replies if reply.status != 200]
    stray = [reply for reply in losers if reply.status != 412]
    if stray:
        raise RuntimeError('{0} losers were not 412: {1}'.format(len(stray), [reply.brief() for reply in stray[:4]]))
    return at + 1


def live():
    expect(raw('GET', '/health'), 200, 'health after load')


def scan(log):
    bad = [line for line in tail(log).splitlines() if suspect.search(line)]
    if bad:
        raise RuntimeError('server logged {0}: {1}'.format('fault markers', bad[:3]))


if __name__ == '__main__':
    if len(sys.argv) != 2:
        raise SystemExit(__doc__.strip())
    binary = sys.argv[1]
    if not os.path.isfile(binary) or not os.access(binary, os.X_OK):
        raise SystemExit('not an executable binary: ' + binary)
    guard()
    with tempfile.TemporaryFile() as log:
        launched = subprocess.Popen([binary], stdout=log, stderr=log)
        stages = []
        try:
            wait_ready(launched, log)
            revision_at = replay(basics())
            stages.append('replay')
            revision_at = duplicates(revision_at)
            stages.append('duplicate race')
            revision_at = unique_updates(revision_at)
            stages.append('unique race')
            live()
            if launched.poll() is not None:
                raise RuntimeError('server exited during the run: {0} {1}'.format(launched.returncode, tail(log)))
            scan(log)
        except BaseException as fault:
            sys.stderr.write('server log: {0}\n'.format(tail(log)))
            stop(launched, log)
            raise SystemExit('business checks failed{0}: {1}'.format(
                ' after ' + ', '.join(stages) if stages else '', fault)) from None
        stop(launched, log)
    print('business contract passed on port {0}: health, authz, preconditions, idempotent replay, '
          '{1}-way duplicate race, {1}-way unique race (final revision {2})'.format(port, race, revision_at))
