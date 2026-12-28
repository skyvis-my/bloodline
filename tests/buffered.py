"""Verify real backpressure and listener shutdown with no collector dependencies."""
import http.client
import json
import socket
import subprocess
import sys
import time

address = ('127.0.0.1', 18488)
binary = sys.argv[1]
# A bind failure must wake the writer task before propagating the error.
with socket.socket() as busy:
    busy.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    busy.bind(address)
    busy.listen()
    failed = subprocess.run([binary], capture_output=True, timeout=5)
    if failed.returncode == 0:
        raise RuntimeError('unexpected success on an occupied port')

proc = subprocess.Popen([binary], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
conn = http.client.HTTPConnection(*address, timeout=5)
try:
    deadline = time.monotonic() + 5
    while True:
        try:
            conn.connect()
            break
        except ConnectionRefusedError:
            if proc.poll() is not None or time.monotonic() >= deadline:
                raise RuntimeError('buffered server failed to start')
            time.sleep(.005)
    # Leave both pipes unread. Output exceeds normal pipe capacity and 1,024 slots.
    for i in range(2048):
        conn.request('GET', '/orders/42?omit-marker', headers={'x-demo-role':'member'})
        reply = conn.getresponse()
        if reply.status != 200 or json.loads(reply.read()) != {'id':42} or not reply.getheader('X-Request-Id'):
            raise RuntimeError(('failed while writer stalled',i))
finally:
    conn.close()
    proc.kill()
    out, err = proc.communicate(timeout=5)
if b'omit-marker' in out+err or not out or not err:
    raise RuntimeError('missing or unsafe telemetry')
# Termination may interrupt a write. Only inspect a complete pair.
event = json.loads(err.splitlines()[0])
span = json.loads(out.splitlines()[0])['resourceSpans'][0]['scopeSpans'][0]['spans'][0]
if event['span_id'] != span['spanId'] or event['route'] != '/orders/{id}':
    raise RuntimeError('correlation mismatch')
print('Buffered telemetry passed listener failure and 2048 requests with unread pipes')
