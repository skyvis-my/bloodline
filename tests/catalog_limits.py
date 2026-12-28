"""Check transport limits, recovery and the original worker's continued availability."""

import http.client
import socket
import sys
import time

port = int(sys.argv[1]) if len(sys.argv) > 1 else 18670
address = ("127.0.0.1", port)
limit = int(sys.argv[2]) if len(sys.argv) > 2 else 512


def check(path, expected, body=None, headers=None):
    conn = http.client.HTTPConnection(*address, timeout=5)
    try:
        conn.request(
            "GET" if path != "/items" or body is None else "POST",
            path,
            body,
            {"Content-Type": "application/json", **(headers or {})},
        )
        response = conn.getresponse()
        result = response.read()
        assert response.status == expected, (response.status, expected, result[:100])
        return result
    finally:
        conn.close()


for attempt in range(50):
    try:
        assert check("/items/42", 200) == b'{"id":42,"name":"Ada"}'
        break
    except ConnectionRefusedError:
        if attempt == 49:
            raise
        time.sleep(0.1)

# An oversized declared length must fail before any body bytes arrive.
check("/items/42", 413, headers={"Content-Length": "1025"})
check("/items", 431, headers={"X-Long": "a" * 16400})
check("/items", 431, headers={f"X-{n}": "a" for n in range(65)})
check("/items", 413, iter([b"x" * 512, b"x" * 513]))
check("/items", 422, b'{"name":"a","name":"b"}')
# Partial requests hold buffers until the progress deadline. Leave slots for
# normal traffic, then verify that the idle connections are actually reclaimed.
pending = []
try:
    for _ in range(limit - 1):
        sock = socket.create_connection(address, timeout=5)
        pending.append(sock)
        sock.sendall(
            b"GET /items HTTP/1.1\r\nHost: localhost\r\nX-Pending: " + b"a" * 15000
        )
    check("/health/ready", 200)
    for sock in pending:
        try:
            data = sock.recv(256)
            assert not data or data.startswith(b"HTTP/1.1 408"), data
        except ConnectionResetError:
            pass
finally:
    for sock in pending:
        sock.close()

# Saturation must refuse excess connections instead of growing the worker.
# Even if a socket is closed immediately, the worker must survive the burst.
held = []
try:
    for _ in range(limit):
        held.append(socket.create_connection(address, timeout=5))
    try:
        check("/health/ready", 503)
    except (ConnectionResetError, http.client.RemoteDisconnected, BrokenPipeError):
        pass
finally:
    for sock in held:
        sock.close()

assert check("/items", 201, b'{"name":"Lin"}') == b'{"id":42,"name":"Lin"}'
print(f"Passed request limits, recovery and saturation at {limit} connections")
