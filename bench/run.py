"""Run from repository root. The results directory must be new."""
import http.client
import json
import os
from pathlib import Path
import re
import socket
import subprocess as sp
import sys
import time
from contextlib import contextmanager

out = Path(sys.argv[1])
out.mkdir(parents=True)
host = '127.0.0.1'
servers = {'bloodline': (18481, ['bin/bloodline']), 'plain': (18482, ['bin/plain']),
           'elysia': (18483, ['bun', 'bench/elysia/server.ts'])}
member = {'x-demo-role': 'member'}
draft = '{"name":"Ada","age":36}'
invalid = '{"error":"invalid"}'
missing = '{"error":"missing"}'
cases = [
    ('/', None, {}, 200, 'hello'),
    ('/users/42', None, {}, 200, '{"id":42,"name":"Ada"}'),
    ('/users', draft, {}, 201, draft),
    ('/orders/42', None, member, 200, '{"id":42,"actor":"ada","total_cents":2599}'),
    ('/users/bad', None, {}, 422, invalid),
    ('/users', '{}', {}, 422, invalid),
    ('/users', '{', {}, 422, invalid),
    ('/users', '{"name":"","age":36}', {}, 422, invalid),
    ('/users', '{"name":"Ada","age":131}', {}, 422, invalid),
    ('/orders/42', None, {}, 403, '{"error":"denied"}'),
    ('/orders/bad', None, {}, 403, '{"error":"denied"}'),
    ('/orders/bad', None, member, 422, invalid),
    ('/orders/43', None, member, 404, missing),
    ('/absent', None, {}, 404, missing),
]

def record(file, row):
    with (out / file).open('a') as f:
        print(json.dumps(row), file=f)

def request(port, case):
    path, data, headers, status, body = case
    conn = http.client.HTTPConnection(host, port, timeout=2)
    if data is not None:
        headers = {**headers, 'Content-Type': 'application/json'}
    conn.request('POST' if data is not None else 'GET', path, data, headers)
    res = conn.getresponse()
    actual = (res.status, res.read().decode(), res.getheader('Cache-Control'),
              res.getheader('Content-Type','').split(';')[0])
    conn.close()
    expected = (status, body, 'no-store' if path.startswith('/orders/') else None,
                'text/plain' if path == '/' else 'application/json')
    if actual != expected:
        raise RuntimeError((port, case, actual))
    return actual

@contextmanager
def server(name):
    port, cmd = servers[name]
    with socket.socket() as sock:
        if sock.connect_ex((host, port)) == 0:
            raise RuntimeError(f'port {port} busy')
    with (out / (name+'.log')).open('a') as log:
        start = time.perf_counter()
        proc = sp.Popen(cmd, stdout=log, stderr=log)
        try:
            while True:
                if proc.poll() is not None or time.perf_counter()-start > 5:
                    raise RuntimeError(f'{name} failed startup, see {log.name}')
                try:
                    request(port, cases[0])
                    break
                except ConnectionRefusedError:
                    time.sleep(.001)
            record('startup.jsonl', dict(name=name, ms=(time.perf_counter()-start)*1000))
            yield port, proc
        finally:
            if proc.poll() is None:
                proc.terminate()
                proc.wait(timeout=5)

def load(name, port, proc, route, trial, seconds):
    path, data, headers, *_ = cases[route]
    cmd = ['wrk','-t4','-c64',f'-d{seconds}s','--latency']
    if data:
        cmd += ['-s','bench/post.lua']
    for k,v in headers.items():
        cmd += ['-H',f'{k}: {v}']
    cmd.append(f'http://{host}:{port}{path}')
    rss = []
    with sp.Popen(cmd, stdout=sp.PIPE, stderr=sp.STDOUT, text=True) as wrk:
        while wrk.poll() is None:
            try:
                wrk.wait(.25)
            except sp.TimeoutExpired:
                rss.append(int(sp.check_output(['ps','-o','rss=','-p',str(proc.pid)])))
        raw = wrk.stdout.read()
    record('wrk.jsonl', dict(name=name, route=route, trial=trial, seconds=seconds,
                             cmd=cmd, rss_kib=rss, raw=raw))
    if wrk.returncode or 'Socket errors' in raw or 'Non-2xx' in raw or '99%' not in raw:
        raise RuntimeError(raw)
    print(name, trial, path, seconds, re.search(r'Requests/sec:\s+(\S+)',raw)[1], flush=True)

for cmd in ['sw_vers','uname -sm','sysctl machdep.cpu.brand_string hw.ncpu hw.memsize',
            'blood --version','bun --version','wrk -v','python3 -V','uptime','date -u']:
    record('env.jsonl', [cmd, sp.getoutput(cmd)])
record('env.jsonl', ['elysia',json.loads(Path('bench/elysia/node_modules/elysia/package.json').read_text())['version']])
for name in servers:
    with server(name) as (port, proc):
        for case in cases:
            record('parity.jsonl', [name, case, request(port,case)])
    print(name, 'passed', len(cases), flush=True)
if '--check' not in sys.argv:
    names = list(servers)
    for trial in range(3):
        for route in range(4):
            for offset in range(3):
                name = names[(offset+trial+route)%3]
                with server(name) as (port, proc):
                    for seconds in (1,3):
                        load(name, port, proc, route, trial, seconds)
                    request(port,cases[route])
