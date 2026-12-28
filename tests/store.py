"""Check private publication and cancellation on the dedicated loopback storage fixture."""
from pathlib import Path
import http.client
import re
import socket
import subprocess
import sys
import tempfile
from files import boundary, content, frame, get, guard, head_lines, host, stop, wait_ready

port = 18494
guard(port)
with tempfile.TemporaryDirectory() as work, tempfile.TemporaryFile() as log:
    proc = subprocess.Popen([Path(sys.argv[1]).resolve()], cwd=work, stdout=log, stderr=log)
    try:
        wait_ready(proc, port, log)
        folder = Path(work)/'objects'

        def send(body, member=True):
            client = http.client.HTTPConnection(host, port, timeout=10)
            headers = {'Content-Type': 'multipart/form-data; boundary='+boundary}
            if member:
                headers['X-Demo-Role'] = 'member'
            try:
                client.request('POST', '/upload', body, headers)
                reply = client.getresponse()
                return reply.status, reply.read()
            finally:
                client.close()

        assert send(frame(b'small'), False)[0] == 403 and not folder.exists()
        payload = content(1024*1024) + b'\r\n--' + boundary.encode() + b'X!'
        data = frame(payload, filename='client.bin')
        status, key = send(data)
        assert status == 200 and re.fullmatch(rb'[0-9a-f]{32}', key), (status,key)
        stored = folder/key.decode()
        assert stored.read_bytes() == payload and stored.stat().st_mode & 0o777 == 0o600
        assert folder.stat().st_mode & 0o077 == 0
        assert send(data[:-5])[0] == 422
        with socket.create_connection((host, port), timeout=5) as sock:
            sock.sendall(head_lines(port,len(data))[:-2]+b'X-Demo-Role: member\r\n\r\n'+data[:100000])
        assert get(port, '/health')[:2] == (200,b'ready')
        assert list(folder.iterdir()) == [stored]
        print('private upload, byte equality, malformed input and disconnect cleanup passed')
    finally:
        stop(proc, log)
