"""Guarded single-route benchmark, local requests only. Run from bench/dx."""
from contextlib import contextmanager
import http.client
import json
from pathlib import Path
import random
import re
import socket
import subprocess as sp
import sys
import time

out = Path(sys.argv[1])
out.mkdir(parents=True)
port = 18485
host = '127.0.0.1'
apps = {'bloodline': (['../../bin/dx'], '../../sample/dx.blood')}
for name in ['express','koa','fastify','hono','elysia']:
    apps[name] = (['bun' if name == 'elysia' else 'node', name+'.mjs'], name+'.mjs')
for name in ['fastapi','starlette','litestar','flask','django']:
    apps[name] = ([sys.executable,'-m','uvicorn','app_'+name+':app','--host',host,'--port',str(port),
                   '--no-access-log','--log-level','error','--lifespan','off'], 'app_'+name+'.py')
if '--quick' in sys.argv:
    apps = {'quick': (['../../bin/quick'], '../../sample/quick.blood')}
if '--micro' in sys.argv:
    apps = {name: (['../../bin/'+name], '../../sample/dx.blood')
            for name in ['dx','setters','logged','sampled','traced','queued']}

def record(file, **fields):
    with (out/file).open('a') as f:
        print(json.dumps(fields), file=f)

def request(key, role, status, body):
    client = http.client.HTTPConnection(host, port, timeout=3)
    client.request('GET', '/orders/'+key, headers={'x-demo-role':role} if role else {})
    res = client.getresponse()
    actual = (res.status,json.loads(res.read()),res.getheader('Cache-Control'),
              res.getheader('X-Content-Type-Options'),res.getheader('Content-Type').split(';')[0])
    client.close()
    if actual != (status,body,'no-store','nosniff','application/json'):
        raise RuntimeError((key, role, actual))

success = ('42','member',200,{'id':42})
cases = [success, ('42','',403,{'error':'denied'}), ('43','member',404,{'error':'missing'}),
         ('43','guest',403,{'error':'denied'})]

@contextmanager
def serve(name,trial):
    with socket.socket() as s:
        if s.connect_ex((host,port)) == 0:
            raise RuntimeError('Port busy')
    cmd,source = apps[name]
    with (out/(name+'.log')).open('a') as log:
        target = sp.DEVNULL if name in ('logged','sampled','traced','queued') else log
        start = time.perf_counter()
        p = sp.Popen(cmd, stdout=target, stderr=target)
        try:
            while True:
                if p.poll() is not None or time.perf_counter()-start > 15:
                    raise RuntimeError(f'{name} startup failed, see {log.name}')
                try:
                    request(*success)
                    break
                except ConnectionRefusedError:
                    time.sleep(.002)
            ms = (time.perf_counter()-start)*1000
            for case in cases:
                request(*case)
            source = Path(source).read_text()
            record('startup.jsonl', name=name, trial=trial, ms=ms, checks=len(cases),
                   lines=sum(bool(line.strip()) for line in source.splitlines()), size=len(source.encode()))
            yield p
        finally:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=5)
                except sp.TimeoutExpired:
                    p.kill()
                    p.wait()

def load(name,p,trial,seconds):
    cmd = ['wrk','-t2','-c32',f'-d{seconds}s','--latency','-H','x-demo-role: member',
           'http://127.0.0.1:18485/orders/42']
    samples = []
    with sp.Popen(cmd,stdout=sp.PIPE,stderr=sp.STDOUT,text=True) as w:
        while w.poll() is None:
            try:
                w.wait(.25)
            except sp.TimeoutExpired:
                samples.append(int(sp.check_output(['ps','-o','rss=','-p',str(p.pid)])))
        raw = w.stdout.read()
    record('wrk.jsonl',name=name,trial=trial,seconds=seconds,cmd=cmd,rss=samples,raw=raw)
    if w.returncode or 'Socket errors' in raw or 'Non-2xx' in raw or '99%' not in raw:
        raise RuntimeError(raw)
    return re.search(r'Requests/sec:\s+(\S+)',raw)[1]

for cmd in ['uname -sm','sw_vers','sysctl machdep.cpu.brand_string hw.ncpu hw.memsize','uptime',
            'date -u','node -v','bun -v','blood --version','wrk -v','.venv/bin/python -V']:
    record('env.jsonl',cmd=cmd,output=sp.getoutput(cmd))
rng = random.Random(20261228)
for name in apps:
    with serve(name,-1):
        print(name,'passed',flush=True)
if '--check' not in sys.argv:
    for trial in range(3):
        names = list(apps)
        rng.shuffle(names)
        for name in names:
            with serve(name,trial) as p:
                load(name,p,trial,1)
                rate = load(name,p,trial,3)
                request(*success)
                print(trial,name,rate,flush=True)
