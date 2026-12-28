"""Multipart upload and cookie integration checks for both upload lanes.
Run: python3 tests/files.py path-to-buffered-binary path-to-stream-binary"""
import http.client
import os
import socket
import struct
import subprocess
import sys
import tempfile
import time

host = '127.0.0.1'
boundary = 'bloodline-files-fixture-28'
closing = '\r\n--{0}--\r\n'.format(boundary).encode()
pattern = bytes(range(256))
readiness = 10
sizes = (16383, 16384, 16385, 65535, 65536, 65537)


def content(size):
    """Ascending bytes 0x00-0xff: carries nulls and high bytes, never a CRLF."""
    return (pattern * (size // 256 + 1))[:size]


def frame(body, name='file', filename='bench.bin', media='application/octet-stream', terminator=True):
    head = ('--{0}\r\nContent-Disposition: form-data; name="{1}"; filename="{2}"\r\n'
            'Content-Type: {3}\r\n\r\n').format(boundary, name, filename, media).encode()
    return head + body + (closing if terminator else b'')


def get(port, path, headers=None):
    conn = http.client.HTTPConnection(host, port, timeout=15)
    try:
        conn.request('GET', path, headers=headers or {})
        reply = conn.getresponse()
        return reply.status, reply.read(), reply.getheaders()
    finally:
        conn.close()


def post(port, body, declared=None, splits=()):
    conn = http.client.HTTPConnection(host, port, timeout=30)
    try:
        conn.putrequest('POST', '/upload')
        conn.putheader('Content-Type', 'multipart/form-data; boundary=' + boundary)
        conn.putheader('Content-Length', str(len(body) if declared is None else declared))
        conn.endheaders()
        at = 0
        for amount in splits:
            nxt = min(at + amount, len(body))
            if nxt > at:
                conn.send(body[at:nxt])
            at = nxt
        if at < len(body):
            conn.send(body[at:])
        reply = conn.getresponse()
        return reply.status, reply.read()
    finally:
        conn.close()


def head_lines(port, declared):
    return ('POST /upload HTTP/1.1\r\nHost: {0}:{1}\r\nContent-Type: multipart/form-data; '
            'boundary={2}\r\nContent-Length: {3}\r\n\r\n').format(host, port, boundary, declared).encode()


def drain(port, sent, declared, linger=False):
    """Send a short body and hang up. Returns a status, or 0 if the peer dropped unanswered."""
    data = b''
    try:
        with socket.create_connection((host, port), timeout=8) as sock:
            sock.sendall(head_lines(port, declared) + sent)
            if not linger:
                sock.shutdown(socket.SHUT_WR)
                while len(data) <= 4096:
                    chunk = sock.recv(1024)
                    if not chunk:
                        break
                    data += chunk
                    if b'\r\n\r\n' in data:
                        break
    except socket.timeout:
        raise RuntimeError(('truncated request was never answered', port))
    except ConnectionRefusedError:
        raise RuntimeError(('server refused a truncated request', port))
    except OSError:
        return 0
    if linger:
        return None
    if not data:
        return 0
    try:
        return int(data.split(b' ', 2)[1])
    except (IndexError, ValueError):
        raise RuntimeError(('unreadable reply to a truncated request', data[:120]))


def accepted(port, body, splits=()):
    status, data = post(port, frame(body), splits=splits)
    if status != 200 or data != str(len(body)).encode():
        raise RuntimeError(('accepted upload mismatch', len(body), status, data[:120]))


def refused(port, body, label):
    status, data = post(port, body)
    if not 400 <= status < 500:
        raise RuntimeError((label, status, data[:120]))


def recovered(port):
    for _ in range(2):
        deadline, seen, body = time.monotonic() + 10, None, b''
        while True:
            try:
                seen, body, _ = get(port, '/health')
                if seen == 200 and body == b'ready':
                    break
            except OSError as fault:
                seen = repr(fault)
            if time.monotonic() >= deadline:
                raise RuntimeError(('no health after disconnect', port, seen, body[:60]))
            time.sleep(.02)
        accepted(port, content(4093))


def guard(port):
    with socket.socket() as probe:
        probe.settimeout(.5)
        if probe.connect_ex((host, port)) == 0:
            raise RuntimeError(('port busy, refusing to test an unknown listener', port))


def tail(log):
    log.flush()
    log.seek(0)
    return log.read()[-2000:].decode(errors='replace')


def wait_ready(binary, port, log):
    deadline = time.monotonic() + readiness
    seen = None
    while time.monotonic() < deadline:
        if binary.poll() is not None:
            raise RuntimeError(('server exited before readiness', binary.returncode, tail(log)))
        try:
            seen, data, _ = get(port, '/health')
            if seen == 200 and data == b'ready':
                return
        except OSError:
            pass
        time.sleep(.005)
    raise RuntimeError(('server never became ready on /health', port, seen, tail(log)))


def stop(binary, log):
    if binary.poll() is None:
        binary.terminate()
        try:
            binary.wait(timeout=5)
        except subprocess.TimeoutExpired:
            binary.kill()
            binary.wait()


def short_body(port):
    body = frame(content(4096))
    status = drain(port, body[:len(body) - 800], len(body))
    if not (status == 0 or 400 <= status < 500):
        raise RuntimeError(('truncated body accepted', status))
    recovered(port)


def reset_mid_body(port):
    body = frame(content(4096))
    drain(port, body[:512], len(body), linger=True)
    recovered(port)


def framing(port):
    accepted(port, content(1))
    accepted(port, content(8192))
    for size in sizes:
        accepted(port, content(size))
    accepted(port, content(300))


def fragmented(port):
    accepted(port, content(65537), splits=(1, 2, 7, 4096, 3000))


def lookalike(port):
    """A truncated boundary prefix is payload, not a delimiter, and must not cut the file short."""
    accepted(port, ('\r\n--' + boundary[:-2] + '\r\n').encode() + content(300))


def wrong_name(port):
    refused(port, frame(content(2048), name='upload'), 'wrong field name accepted')


def wrong_media(port):
    refused(port, frame(content(2048), media='text/plain'), 'wrong media type accepted')


def missing_file(port):
    refused(port, ('--{0}\r\nContent-Disposition: form-data; name="note"\r\n\r\n'
                   'plain text\r\n--{0}--\r\n').format(boundary).encode(), 'missing file accepted')


def unclosed(port):
    refused(port, frame(content(2048), terminator=False), 'missing closing delimiter accepted')


upload_cases = (('binary and near-boundary framing', framing),
                ('fragmented writes', fragmented),
                ('boundary lookalike in payload', lookalike),
                ('wrong field name', wrong_name),
                ('wrong media type', wrong_media),
                ('missing file part', missing_file),
                ('truncated closing delimiter', unclosed),
                ('short body vs Content-Length', short_body),
                ('client reset mid body', reset_mid_body))


def uploads(port):
    for label, case in upload_cases:
        try:
            case(port)
        except Exception as fault:
            raise RuntimeError('{0}: {1}'.format(label, fault)) from None


def cookie_reply(port, sent):
    status, data, headers = get(port, '/cookie', {'Cookie': sent} if sent else {})
    attrs = set()
    for name, value in headers:
        if name.lower() == 'set-cookie':
            attrs.update(v.strip().lower() for v in value.split(';'))
    return status, data, attrs


def hardened(port, sent):
    status, data, attrs = cookie_reply(port, sent)
    needed = {'theme=dark', 'secure', 'httponly', 'samesite=lax', 'path=/'}
    if status != 200 or data != b'dark' or not needed <= attrs:
        raise RuntimeError(('theme not served with a hardened cookie', sent,
                           status, data[:60], sorted(attrs)))


def cookie_refused(port, sent, label):
    status, data, _ = cookie_reply(port, sent)
    if status != 403:
        raise RuntimeError((label, status, data[:60]))


cookie_cases = (('theme=dark beside other cookies', lambda port: hardened(port, 'test=1; theme=dark')),
                ('theme=dark alone', lambda port: hardened(port, 'theme=dark')),
                ('missing theme', lambda port: cookie_refused(port, '', 'missing theme cookie')),
                ('wrong theme', lambda port: cookie_refused(port, 'test=1; theme=light', 'wrong theme cookie')),
                ('duplicate theme', lambda port: cookie_refused(port, 'theme=dark; theme=dark', 'duplicate theme cookie')),
                ('conflicting theme', lambda port: cookie_refused(port, 'theme=dark; theme=light', 'conflicting theme cookie')))


def cookies(port):
    conn = http.client.HTTPConnection(host, port, timeout=5)
    try:
        conn.putrequest('GET', '/cookie')
        conn.putheader('Cookie', 'theme=dark')
        conn.putheader('Cookie', 'theme=light')
        conn.endheaders()
        if conn.getresponse().status != 403:
            raise RuntimeError('duplicate Cookie lines accepted')
    finally:
        conn.close()
    for label, case in cookie_cases:
        try:
            case(port)
        except Exception as fault:
            raise RuntimeError('{0}: {1}'.format(label, fault)) from None


def lane(label, binary, port, cases):
    guard(port)
    with tempfile.TemporaryFile() as log:
        launched = subprocess.Popen([binary], stdout=log, stderr=log)
        try:
            wait_ready(launched, port, log)
            for case in cases:
                case(port)
        except BaseException as fault:
            sys.stderr.write('{0} log: {1}\n'.format(label, tail(log)))
            raise RuntimeError('{0} lane failed: {1}'.format(label, fault)) from None
        finally:
            stop(launched, log)
    print('{0} lane passed {1} case groups on port {2}'.format(label, len(cases), port))


if __name__ == '__main__':
    if len(sys.argv) != 3:
        raise SystemExit(__doc__.strip())
    for path in sys.argv[1:]:
        if not os.path.isfile(path) or not os.access(path, os.X_OK):
            raise SystemExit('not an executable binary: ' + path)
    lane('buffered', sys.argv[1], 18490, [uploads, cookies])
    lane('stream', sys.argv[2], 18492, [uploads])
