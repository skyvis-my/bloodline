"""Run from repository root. The results directory must be new."""
import http.client
import json
import random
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
matrix = '--http-suite' in sys.argv
counts = '--route-counts' in sys.argv
watch = '--telemetry' in sys.argv
if sum([matrix, counts, watch, '--payload' in sys.argv, '--scale' in sys.argv]) > 1:
    sys.exit('Choose one experiment')
if matrix:
    servers['before'] = (18481, ['bin/http-suite/before'])
    servers['bloodline'] = (18481, ['bin/http-suite/after'])
    servers['plain'] = (18482, ['bin/http-suite/plain'])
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

if counts:
    servers = {f'{version}-{n}': (18641, [f'bin/http-suite/{version}-routes', mode])
               for n, mode in zip((10, 100, 1000, 10000), ('ten','hundred','thousand','large'))
               for version in ('before', 'after')}
    cases = [('/hot', None, {}, 200, 'ok')]
if watch:
    servers = {name: (18642, ['bin/http-suite/instrument', name]) for name in ('bare', 'metrics', 'tracing')}
    cases = cases[:1]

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
    if res.getheader('X-Allocs') is not None:
        record('allocations.jsonl', dict(path=path, allocations=int(res.getheader('X-Allocs')),
                                          bytes=int(res.getheader('X-Bytes'))))
    # Bloodline additionally disables caching for all application errors.
    private = path.startswith('/orders/') or (port == 18481 and status >= 400)
    expected = (status, body, 'no-store' if private else None,
                'text/plain' if path in ('/', '/hot') or path.startswith(('/catalog/', '/clone/', '/write/')) else 'application/json')
    if actual != expected:
        raise RuntimeError((port, case, actual))
    return actual

@contextmanager
def server(name):
    port, cmd = servers[name]
    with socket.socket() as sock:
        if sock.connect_ex((host, port)) == 0:
            raise RuntimeError(f'port {port} busy')
    # Tracing emits allowlisted access events at request rate. Discard bytes
    # after serialization, rather than measuring disk write performance.
    destination = Path('/dev/null') if watch else out / (name+'.log')
    with destination.open('a') as log:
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

def load(name, port, proc, route, trial, seconds, connections=64):
    path, data, headers, *_ = cases[route]
    cmd = ['wrk',f'-t{min(4,connections)}',f'-c{connections}',f'-d{seconds}s','--latency']
    if data:
        cmd += ['-s','bench/post.lua']
    for k,v in headers.items():
        cmd += ['-H',f'{k}: {v}']
    cmd.append(f'http://{host}:{port}{path}')
    rss, cpu = [], []
    with sp.Popen(cmd, stdout=sp.PIPE, stderr=sp.STDOUT, text=True) as wrk:
        while wrk.poll() is None:
            try:
                wrk.wait(.25)
            except sp.TimeoutExpired:
                mem, usage = sp.check_output(['ps','-o','rss=,%cpu=','-p',str(proc.pid)]).split()
                rss.append(int(mem))
                cpu.append(float(usage))
        raw = wrk.stdout.read()
    record('wrk.jsonl', dict(name=name, route=route, trial=trial, seconds=seconds,
                             cmd=cmd, rss_kib=rss, cpu_pct=cpu, connections=connections, raw=raw))
    if wrk.returncode or 'Socket errors' in raw or 'Non-2xx' in raw or '99%' not in raw:
        raise RuntimeError(raw)
    print(name, trial, path, seconds, re.search(r'Requests/sec:\s+(\S+)',raw)[1], flush=True)

for cmd in ['sw_vers','uname -sm','sysctl machdep.cpu.brand_string hw.ncpu hw.memsize',
            'blood --version','bun --version','wrk -v','python3 -V','uptime','date -u']:
    record('env.jsonl', [cmd, sp.getoutput(cmd)])
record('env.jsonl', ['elysia',json.loads(Path('bench/elysia/node_modules/elysia/package.json').read_text())['version']])
payload = '--payload' in sys.argv
scale = '--scale' in sys.argv
if payload and scale:
    sys.exit('Choose a single experiment')
if payload:
    servers = {'bloodline': (18481, ['bin/allocations'])}
    cases = cases[:1] + [(f'/{mode}/{size}', None, {}, 200, 'x' * size)
                         for size in (1024,65536) for mode in ('clone','write')]
    with server('bloodline') as (port, proc):
        for _ in range(11):
            for case in cases[1:]:
                request(port, case)
    servers['bloodline'][1][0] = 'bin/payload'
if scale:
    servers['bloodline'][1][0] += '-scale'
    servers['plain'][1][0] += '-scale'
    servers['elysia'][1].append('--scale')
    cases.append(('/catalog/255', None, {}, 200, 'ok'))

for name in servers:
    with server(name) as (port, proc):
        for case in cases:
            result = request(port,case)
            if payload:
                record('parity.jsonl', [name, case[0], result[0], len(result[1]), result[3]])
            else:
                record('parity.jsonl', [name, case, result])
    print(name, 'passed', len(cases), flush=True)
if '--check' in sys.argv:
    sys.exit(0)

rng = random.Random(20261228)
for trial in range(3):
    if counts or watch:
        jobs = [(name, 0, 64) for name in servers]
        rng.shuffle(jobs)
    elif payload:
        jobs = [('bloodline',i,64) for i in range(1,5)]
        rng.shuffle(jobs)
    elif scale:
        jobs = [(name,14,c) for c in (1,16,64,256) for name in servers]
        rng.shuffle(jobs)
    else:
        names = list(servers)
        jobs = [(names[(offset+trial+route)%len(names)],route,64)
                for route in range(4) for offset in range(len(names))]
    for name, route, connections in jobs:
        with server(name) as (port, proc):
            request(port,cases[route])
            for seconds in (1,5 if scale or payload else 3):
                load(name, port, proc, route, trial, seconds, connections)
            request(port,cases[route])
