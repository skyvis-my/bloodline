"""Start two real private workers and check readiness, failover and recovery."""

import http.client
import os
import secrets
import socket
import subprocess
import sys
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path


def check(port, path, auth=False, body=None):
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=3)
    try:
        headers = {"Content-Type": "application/json"}
        if auth:
            headers["X-Api-Key"] = key
        conn.request("GET" if body is None else "POST", path, body, headers)
        res = conn.getresponse()
        return res.status, res.read()
    finally:
        conn.close()


def wait(port, status):
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        try:
            if check(port, "/health/ready")[0] == status:
                return
        except ConnectionRefusedError:
            pass
        time.sleep(0.05)
    raise RuntimeError((port, status))


def stop(proc):
    if proc.poll() is None:
        proc.terminate()
        try:
            proc.wait(5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


def launch(*args, env=None):
    proc = subprocess.Popen(args, env=env)
    stack.callback(stop, proc)
    return proc


def expect(actual, wanted):
    if wanted != actual:
        raise RuntimeError((wanted, actual))


with ExitStack() as stack:
    with ExitStack() as reservations:
        sockets = [reservations.enter_context(socket.socket()) for _ in range(3)]
        for s in sockets:
            s.bind(("127.0.0.1", 0))
        port, first, second = [s.getsockname()[1] for s in sockets]
    key = secrets.token_hex(32)
    path = Path(stack.enter_context(tempfile.TemporaryDirectory())) / "key"
    path.write_text(key)
    workers = [launch(sys.argv[1], str(p)) for p in (first, second)]
    for p in (first, second):
        wait(p, 200)
    edge = launch(
        sys.argv[2],
        env=dict(
            os.environ,
            BLOODLINE_PORT=str(port),
            BLOODLINE_WORKERS=f"{first},{second}",
            BLOODLINE_TENANT="test",
            BLOODLINE_ISSUER="",
            BLOODLINE_AUDIENCE="",
            BLOODLINE_KEY_FILE=str(path),
        ),
    )
    wait(port, 200)
    expect(check(port, "/items/42")[0], 401)
    expect(check(port, "/items/42", True), (200, b'{"id":42,"name":"Ada"}'))
    expect(check(port, "/items", True, b'{"name":"Ada"}')[0], 201)
    expect(check(port, "/items", True, b'{"name":""}')[0], 422)
    stop(workers[0])
    time.sleep(1.3)
    for _ in range(4):
        expect(check(port, "/items/42", True)[0], 200)
    stop(workers[1])
    wait(port, 503)
    expect(check(port, "/health/live")[0], 200)
    expect(check(port, "/items/42", True)[0], 503)
    launch(sys.argv[1], str(first))
    wait(port, 200)
    expect(check(port, "/items/42", True)[0], 200)
    expect(b"bloodline_edge_denied_total 1\n" in check(port, "/metrics")[1], True)
    stop(edge)
    expect(edge.returncode, 0)
    print("Two workers, denial, binding, failover, outage, recovery and SIGTERM passed")
