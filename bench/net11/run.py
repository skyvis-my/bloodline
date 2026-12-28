"""Run from bench/net11 after building the three release binaries."""
import http.client
import json
import os
from pathlib import Path
import re
import socket
import subprocess as sp
import sys
import time

out = Path(sys.argv[1])
out.mkdir()
host = '127.0.0.1'
member = {'x-demo-role': 'member'}
cases = {
    '/': [('/', {}, 200, 'Hello, World!')],
    '/users/42': [('/users/42', {}, 200, {'id': 42, 'name': 'Ada'}),
                  ('/users/43', {}, 404, {'error': 'missing'})],
    '/orders/42': [('/orders/42', member, 200, {'id': 42}),
                   ('/orders/42', {}, 403, {'error': 'denied'}),
                   ('/orders/43', member, 404, {'error': 'missing'}),
                   ('/orders/43', {'x-demo-role': 'guest'}, 403, {'error': 'denied'})],
}


def check(port, case):
    path, headers, status, expected = case
    conn = http.client.HTTPConnection(host, port, timeout=3)
    try:
        conn.request('GET', path, headers=headers)
        res = conn.getresponse()
        data = res.read()
        plain = isinstance(expected, str)
        body = data.decode() if plain else json.loads(data)
        if (res.status != status or body != expected
                or res.getheader('Content-Type', '').split(';')[0] != ('text/plain' if plain else 'application/json')
                or res.getheader('X-Content-Type-Options') != 'nosniff'
                or (port == 18485 and res.getheader('Cache-Control') != 'no-store')):
            raise ValueError((case, res.status, body, res.getheaders()))
    finally:
        conn.close()


def trial(name, path, rnd):
    orders = path.startswith('/orders')
    port = 18485 if orders else 18090
    with socket.socket() as sock:
        if sock.connect_ex((host, port)) == 0:
            raise RuntimeError('Port busy')
    cmd = ['../../bin/net11-orders' if orders else '../../bin/net11-bloodline']
    if name == 'dotnet':
        cmd = [os.getenv('DOTNET', 'dotnet'), 'bin/Release/net11.0/Minimal.dll',
               'orders' if orders else 'public']
    load = os.getloadavg()
    start = time.perf_counter()
    p = sp.Popen(cmd)
    try:
        while True:
            if p.poll() is not None or time.perf_counter() - start > 15:
                raise RuntimeError(f'{name} startup failed')
            try:
                check(port, cases[path][0])
                break
            except ConnectionRefusedError:
                time.sleep(.002)
        ready = (time.perf_counter() - start) * 1000
        for case in cases[path]:
            check(port, case)
        if rnd == 0:
            return
        for seconds in (3, 5):
            args = ['wrk', '-t2', '-c32', f'-d{seconds}s', '--latency']
            if orders:
                args += ['-H', 'x-demo-role: member']
            raw = sp.check_output(args + [f'http://{host}:{port}{path}'], text=True, stderr=sp.STDOUT)
            if 'Socket errors' in raw or 'Non-2xx' in raw or '99%' not in raw:
                raise RuntimeError(raw)
            if seconds == 3:
                warm = raw
        rss = int(sp.check_output(['ps', '-o', 'rss=', '-p', str(p.pid)]))
        for case in cases[path]:
            check(port, case)
        row = dict(loadavg=load, name=name, path=path, round=rnd, ready_ms=ready, rss_kib=rss, warm=warm, raw=raw)
        with (out/'runs.jsonl').open('a') as f:
            print(json.dumps(row), file=f)
        print(rnd, name, path, re.search(r'Requests/sec:\s+(\S+)', raw)[1], flush=True)
    finally:
        if p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=5)
            except sp.TimeoutExpired:
                p.kill()
                p.wait()


for rnd in range(5):
    for path in cases:
        for name in (['bloodline', 'dotnet'] if rnd % 2 else ['dotnet', 'bloodline']):
            trial(name, path, rnd)
