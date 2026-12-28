"""Single-client multipart latency, sampled process RSS, and cookie load. Loopback only."""
import argparse
from contextlib import contextmanager
import http.client
import json
from pathlib import Path
import random
import re
import socket
import subprocess as sp
import sys
import tempfile
import threading
import time

import psutil

host = '127.0.0.1'
servers = {
    'bloodline': (18490,['../../../bin/files']),
    'blust': (18491,['../../../bin/blust-files']),
    'stream': (18492,['../../../bin/stream-files']),
    'store': (18494,[str(Path('../../../bin/store-files').resolve())]),
}
for i,name in enumerate(['elysia','express','fastify','hono','koa'],18501):
    servers[name] = (i,['bun' if name=='elysia' else 'node',name+'.mjs'])
for i,name in enumerate(['django','fastapi','flask','litestar','starlette'],18506):
    servers[name] = (i,[sys.executable,'-B','-m','uvicorn','app_'+name+':app','--host',host,
                       '--port',str(i),'--lifespan','off','--no-access-log','--log-level','error'])
sizes = [1024,102400,1048576,10485760,104857600]
boundary = 'bloodline-fixture-28'
prefix = (f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="bench.bin"\r\n'
          'Content-Type: application/octet-stream\r\n\r\n').encode()
suffix = f'\r\n--{boundary}--\r\n'.encode()
block = bytes(range(256))*256
clock = time.perf_counter
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('directory',type=Path)
parser.add_argument('--only',nargs='+',choices=servers)
parser.add_argument('--check',action='store_true')
args = parser.parse_args()
out = args.directory
out.mkdir(parents=True)
names = args.only or list(servers)

def record(filename,**data):
    with (out/filename).open('a') as f:
        print(json.dumps(data),file=f)

def request(port,path,headers=None):
    c = http.client.HTTPConnection(host,port,timeout=5)
    try:
        c.request('GET',path,headers=headers or {})
        r = c.getresponse()
        return r.status,r.read(),r.getheader('Set-Cookie','')
    finally:
        c.close()

def upload(port,size):
    c = http.client.HTTPConnection(host,port,timeout=60)
    try:
        c.putrequest('POST','/upload')
        if port==18494:
            c.putheader('X-Demo-Role','member')
        c.putheader('Content-Type','multipart/form-data; boundary='+boundary)
        c.putheader('Content-Length',str(len(prefix)+size+len(suffix)))
        c.endheaders()
        c.send(prefix)
        for _ in range(size//len(block)):
            c.send(block)
        if size%len(block):
            c.send(block[:size%len(block)])
        c.send(suffix)
        r = c.getresponse()
        data = r.read()
        if port==18494 and r.status==200 and re.fullmatch(rb'[a-f0-9]{32}',data):
            obj = Path(work)/'objects'/data.decode()
            if obj.stat().st_size!=size or obj.stat().st_mode & 0o077:
                raise ValueError('stored file mismatch')
            obj.unlink()
        elif r.status!=200 or data!=str(size).encode():
            raise ValueError((port,size,r.status,data[:100]))
    finally:
        c.close()

@contextmanager
def serve(name,trial):
    port,cmd = servers[name]
    with socket.socket() as s:
        if s.connect_ex((host,port))==0:
            raise RuntimeError(('port busy',port))
    global work
    with tempfile.TemporaryDirectory() as work, tempfile.TemporaryFile() as log:
        start = clock()
        p = sp.Popen(cmd,cwd=work if name=='store' else None,stdout=log,stderr=log)
        try:
            while p.poll() is None and clock()-start<15:
                try:
                    if request(port,'/health')[:2]!=(200,b'ready'):
                        raise ValueError('health failed')
                    break
                except ConnectionRefusedError:
                    time.sleep(.005)
            else:
                raise RuntimeError('startup failed')
            ready = 1000*(clock()-start)
            if name not in ('stream','store'):
                if request(port,'/cookie')[0]!=403:
                    raise ValueError('missing cookie accepted')
                status,data,header = request(port,'/cookie',{'Cookie':'test=1; theme=dark'})
                attrs = {v.strip().lower() for v in header.split(';')}
                if status!=200 or data!=b'dark' or not {'theme=dark','secure','httponly','samesite=lax','path=/'}<=attrs:
                    raise ValueError((name,status,data,header))
            upload(port,1024)
            record('startup.jsonl',name=name,trial=trial,ready_ms=ready)
            yield port,psutil.Process(p.pid)
        except Exception:
            log.seek(0)
            print(log.read()[-1300:].decode(errors='replace'),file=sys.stderr)
            raise
        finally:
            if p.poll() is None:
                p.terminate()
                try:
                    p.wait(timeout=4)
                except sp.TimeoutExpired:
                    p.kill()
                    p.wait()

def measure(name,port,proc,trial,size):
    rss = [proc.memory_info().rss]
    done = threading.Event()
    def sample():
        while not done.wait(.002):
            rss.append(proc.memory_info().rss)
    sampler = threading.Thread(target=sample)
    sampler.start()
    try:
        start = clock()
        upload(port,size)
        elapsed = clock()-start
    finally:
        done.set()
        sampler.join()
    rss.append(proc.memory_info().rss)
    record('uploads.jsonl',name=name,trial=trial,size=size,ms=elapsed*1000,
           mib_s=size/1048576/elapsed,rss_start=rss[0],rss_peak=max(rss),samples=len(rss))

def cookies(name,port,trial):
    cmd = ['wrk','-t2','-c16','-d1s','--latency','-H','Cookie: test=1; theme=dark',
           f'http://{host}:{port}/cookie']
    for warm in (True,False):
        raw = sp.check_output(cmd,stderr=sp.STDOUT,text=True,timeout=15)
        if 'Socket errors' in raw or 'Non-2xx' in raw or '99%' not in raw:
            raise RuntimeError(raw)
        record('cookies.jsonl',name=name,trial=trial,warm=warm,raw=raw,
               rps=float(re.search(r'Requests/sec:\s+(\S+)',raw)[1]))

for cmd in ['uname -sm','sw_vers','sysctl machdep.cpu.brand_string hw.memsize','blood --version',
            'node -v','bun -v','date -u','uptime']:
    record('env.jsonl',cmd=cmd,output=sp.getoutput(cmd))
record('env.jsonl',cmd='python',output=sys.version)
rng = random.Random(20261228)
for trial in ([-1] if args.check else range(3)):
    rng.shuffle(names)
    for name in names:
        print(name,trial,flush=True)
        with serve(name,trial) as (port,proc):
            for size in sizes:
                measure(name,port,proc,trial,size)
            if not args.check and name not in ('stream','store'):
                cookies(name,port,trial)
