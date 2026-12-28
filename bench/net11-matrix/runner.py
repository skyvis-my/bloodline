"""Run one process at a time. Never overwrite a completed cell."""
from contextlib import contextmanager
import http.client
import json
import os
from pathlib import Path
import re
import socket
import subprocess as sp
import sys
import time

b = Path(os.environ['B']).resolve()
d = os.environ['D']
out = Path(sys.argv[1])
out.mkdir(exist_ok=True)
host = '127.0.0.1'
engines = ['blood', 'jit', 'aot']


def request(port, path, method='GET', body=None, headers=None):
    conn = http.client.HTTPConnection(host, port, timeout=10)
    try:
        conn.request(method, path, body, headers or {})
        res = conn.getresponse()
        return res.status, res.read(), dict((k.lower(), v) for k,v in res.getheaders())
    finally:
        conn.close()


@contextmanager
def server(cmd, port, probe, env=None, output=sp.DEVNULL):
    with socket.socket() as sock:
        if sock.connect_ex((host, port)) == 0:
            raise RuntimeError('Port busy')
    start = time.perf_counter()
    telemetry = Path(cmd[-1]).name in ('logged', 'traced')
    p = sp.Popen(cmd, stdout=output, stderr=output if telemetry else None, env=env)
    try:
        while True:
            if p.poll() is not None or time.perf_counter()-start > 25:
                raise RuntimeError(f'Launch failed: {cmd}')
            try:
                probe()
                break
            except ConnectionRefusedError:
                time.sleep(.002)
        yield p, (time.perf_counter()-start)*1000
    finally:
        if p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=4)
            except sp.TimeoutExpired:
                p.kill()
                p.wait()


def sample(p):
    rss, cpu = sp.check_output(['ps','-o','rss=,time=','-p',str(p.pid)], text=True).split()
    seconds = 0
    for field in cpu.split(':'):
        seconds = seconds*60 + float(field)
    return [int(rss), seconds]


def load(p, port, path, c, seconds, flags):
    cmd = ['wrk','-t'+str(min(c,2)),f'-c{c}',f'-d{seconds}s','--latency',*flags,
           f'http://{host}:{port}{path}']
    samples = [sample(p)]
    with sp.Popen(cmd, stdout=sp.PIPE, stderr=sp.STDOUT, text=True) as proc:
        while proc.poll() is None:
            try:
                proc.wait(1)
            except sp.TimeoutExpired:
                samples.append(sample(p))
        raw = proc.stdout.read()
    samples.append(sample(p))
    if proc.returncode or '99%' not in raw:
        raise RuntimeError(raw)
    n = int(re.search(r'(\d+) requests in', raw)[1])
    value, unit = re.search(r'99%\s+([\d.]+)(\w+)',raw).groups()
    return dict(raw=raw, samples=samples, requests=n, rate=float(re.search(r'Requests/sec:\s+(\S+)',raw)[1]),
                cpu_s_per_million=(samples[-1][1]-samples[0][1])*1e6/n,
                p99_ms=float(value)*{'us':.001,'ms':1,'s':1000}[unit],
                errors='Socket errors' in raw or 'Non-2xx' in raw)


def command(engine, mode):
    if mode == 'public':
        return {'blood':[b/'build-blood/app'], 'jit':[d,b/'build-jit/out/Public.dll'],
                'aot':[b/'build-aot/out/Public']}[engine]
    if engine != 'blood':
        base = [d,b/'jit/More.dll'] if engine == 'jit' else [b/'aot/More']
        return base+[mode]
    if mode.isdigit():
        return [b/'extra',mode]
    return [b/mode]


def run(engine, mode, path, port, c, seconds, rnd, probe, flags=(), env=None):
    key = f'{mode}-{path.strip("/").replace("/", "_")}-{c}-{seconds}-{rnd}-{engine}'
    target = out/(key+'.json')
    if target.exists():
        return
    row = dict(engine=engine, mode=mode, path=path, port=port, c=c, seconds=seconds,
               round=rnd, loadavg=os.getloadavg())
    with server(command(engine, mode), port, probe, env) as (p, ready):
        row['ready_ms'] = ready
        row['warm'] = load(p, port, path, c, 2, flags)
        row.update(load(p, port, path, c, seconds, flags))
        probe()
    target.write_text(json.dumps(row, indent=2)+'\n')
    print(key, row['rate'], 'ERROR' if row['errors'] or row['warm']['errors'] else 'ok', flush=True)
    return row


def public_probe(path):
    def probe():
        status, body, h = request(18090, path)
        expected = b'Hello, World!' if path == '/' else b'{"id":42,"name":"Ada"}'
        if status != 200 or body != expected or h.get('x-content-type-options')!='nosniff':
            raise ValueError((status, body, h))
    return probe


def public():
    for rnd in range(3):
        for path in ['/', '/users/42']:
            for engine in engines[rnd:]+engines[:rnd]:
                run(engine, 'public', path, 18090, 32, 4, rnd, public_probe(path))
    path = '/users/42'
    for i, c in enumerate([1,8,128,512,1024]):
        for engine in engines[i%3:]+engines[:i%3]:
            run(engine, 'public', path, 18090, c, 4, 0, public_probe(path))


if __name__ == '__main__':
    public()
