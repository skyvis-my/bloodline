"""Verify real loopback probes and graceful listener termination."""
import http.client
import socket
import subprocess
import sys
import time

address = ('127.0.0.1', 18643)
with socket.socket() as check:
    assert check.connect_ex(address) != 0, 'managed port busy'
with subprocess.Popen([sys.argv[1]]) as server:
    try:
        deadline = time.monotonic() + 10
        while True:
            try:
                conn = http.client.HTTPConnection(*address, timeout=3)
                conn.connect()
                break
            except ConnectionRefusedError:
                if server.poll() is not None or time.monotonic() > deadline:
                    raise
                time.sleep(.02)
        for path, expected in [('/health/startup', b'started'), ('/health/live', b'live'),
                               ('/health/ready', b'ready'), ('/', b'hello')]:
            conn.request('GET', path)
            res = conn.getresponse()
            assert (res.status, res.read()) == (200, expected), path
        server.terminate()
        assert server.wait(timeout=4) == 0, server.returncode
        conn.close()
    finally:
        if server.poll() is None:
            server.kill()
print('managed listener probes and SIGTERM passed')
