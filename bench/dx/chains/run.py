"""Run from bench/dx/chains. All servers bind IPv4 loopback."""
from contextlib import contextmanager
import http.client
import json
from pathlib import Path
import random
import re
import socket
import shutil
import tempfile
import subprocess as sp
import sys
import time

out = Path(sys.argv[1])
out.mkdir(parents=True)
host, port = '127.0.0.1', 18489
servers = {'bloodline':['../../../bin/chains'], 'hono':['node','hono.mjs'], 'elysia':['bun','elysia.mjs']}
depths = [0,1,3,5,10]
order_id = 42
allow = '1'*10
deny = '0'+allow[1:]
clock = time.perf_counter

def record(file, **data):
    with (out/file).open('a') as f:
        print(json.dumps(data),file=f)

def check(n, bits=allow, role='member', key='42', expected=200):
    c = http.client.HTTPConnection(host,port,timeout=3)
    try:
        c.request('GET',f'/orders/{n}/{key}',headers={'x-demo-role':role,'x-permits':bits})
        r = c.getresponse()
        body = json.loads(r.read())
        want = {200:{'id':order_id},403:{'error':'denied'},404:{'error':'missing'}}[expected]
        if (r.status!=expected or body!=want or r.getheader('Cache-Control')!='no-store'
                or r.getheader('X-Content-Type-Options')!='nosniff'
                or r.getheader('Content-Type','').split(';')[0]!='application/json'):
            raise RuntimeError((n,bits,role,key,r.status,body,r.getheaders()))
        return [r.getheader('X-Allocs'),r.getheader('X-Bytes')]
    finally:
        c.close()

def parity():
    for n in depths:
        check(n)
        check(n,key='43',expected=404)
        check(n,role='guest',expected=403)
        check(n,bits='1'*n)
        for i in range(n):
            check(n,bits=allow[:i]+'0'+allow[i+1:],key='43',expected=403)
        if n:
            check(n,bits='',expected=403)
            check(n,bits=deny,expected=403)

@contextmanager
def serve(name, cmd, trial):
    with socket.socket() as s:
        if s.connect_ex((host,port))==0:
            raise RuntimeError('port busy')
    start = clock()
    p = sp.Popen(cmd)
    try:
        while True:
            if p.poll() is not None or clock()-start>12:
                raise RuntimeError((name,'startup failed'))
            try:
                check(0)
                break
            except ConnectionRefusedError:
                time.sleep(.002)
        ready = (clock()-start)*1000
        parity()
        record('startup.jsonl',name=name,trial=trial,ms=ready)
        yield p
    finally:
        if p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=3)
            except sp.TimeoutExpired:
                p.kill()
                p.wait()

def load(name, p, trial, n, reject, warm=False):
    role = 'guest' if reject and not n else 'member'
    bits = deny if reject and n else allow
    cmd = ['wrk','-t2','-c32','-d1s','--latency','-H','x-demo-role: '+role,
           '-H','x-permits: '+bits,f'http://{host}:{port}/orders/{n}/42']
    raw = sp.check_output(cmd,text=True,stderr=sp.STDOUT,timeout=12)
    total = int(re.search(r'(\d+) requests in',raw)[1])
    bad = re.search(r'Non-2xx or 3xx responses: (\d+)',raw)
    count = int(bad[1]) if bad else 0
    if not total or count!=(total if reject else 0) or 'Socket errors' in raw or '99%' not in raw:
        raise RuntimeError((name,n,reject,raw))
    check(n,bits,role,expected=403 if reject else 200)
    record('wrk.jsonl',name=name,trial=trial,n=n,reject=reject,warm=warm,cmd=cmd,raw=raw,
           rss_kib=int(sp.check_output(['ps','-o','rss=','-p',str(p.pid)])))

for cmd in ['uname -sm','sw_vers','sysctl machdep.cpu.brand_string hw.ncpu hw.memsize','date -u',
            'blood --version','node -v','bun -v','wrk -v','uptime','npm ls elysia hono @hono/node-server']:
    record('env.jsonl',cmd=cmd,output=sp.getoutput(cmd).replace(str(Path.cwd().parent),'<dx>'))
if '--edits' in sys.argv:
    rng = random.Random(20261228)
    root = Path('../../..').resolve()
    with tempfile.TemporaryDirectory(dir='.') as tmp:
        folder = Path(tmp).resolve()
        for name in ['sample','bloodline','plain']:
            shutil.copytree(root/name,folder/name)
        for name in ['workspace.blood','package.lock']:
            shutil.copyfile(root/name,folder/name)
        sp.run(['blood','pkg','fetch'],cwd=folder,check=True)
        for trial,order_id in enumerate([42,43,44,45,46,47],-1):
            names = list(servers)
            rng.shuffle(names)
            for name in names:
                blood = name=='bloodline'
                source = root/'sample/chains.blood' if blood else Path(name+'.mjs')
                target = folder/'sample/chains.blood' if blood else folder/source
                text = source.read_text()
                if text.count('id: 42')!=1:
                    raise RuntimeError('expected one response literal')
                text = text.replace('id: 42',f'id: {order_id}')
                cmd = [str(folder/'server')] if blood else [servers[name][0],str(target)]
                start = clock()
                target.write_text(text)
                if blood:
                    sp.run(['blood','build','sample.chains.main','--dev','-o','server'],cwd=folder,check=True)
                launch = clock()
                with serve(name,cmd,trial):
                    end = clock()
                record('edits.jsonl',name=name,trial=trial,order_id=order_id,
                       prepare_ms=1000*(launch-start),total_ms=1000*(end-start))
    sys.exit(0)

for name,cmd in servers.items():
    with serve(name,cmd,-1):
        print(name,'parity passed',flush=True)
with serve('probe',['../../../bin/chain-probe'],-1):
    c = http.client.HTTPConnection(host,port,timeout=3)
    c.request('GET','/orders/0/42',headers={'x-calibrate':'yes'})
    response = c.getresponse()
    allocs, size = int(response.getheader('X-Allocs')), int(response.getheader('X-Bytes'))
    if response.read()!=b'x'*1024 or not allocs or size<1024:
        raise RuntimeError(('invalid heap control',allocs,size))
    c.close()
    record('calibration.jsonl',allocs=allocs,bytes=size)
    for n in depths:
        for reject in [False,True]:
            for i in range(10):
                a,b = check(n,deny if reject and n else allow,'guest' if reject and not n else 'member',
                            expected=403 if reject else 200)
                record('heap.jsonl',n=n,reject=reject,trial=i,allocs=int(a),bytes=int(b))
if '--check' not in sys.argv:
    rng = random.Random(20261228)
    names = list(servers)
    rng.shuffle(names)
    for trial in range(3):
        for name in names:
            with serve(name,servers[name],trial) as p:
                load(name,p,trial,10,False,True)
                load(name,p,trial,1,True,True)
                cases = [(n,r) for n in depths for r in [False,True]]
                rng.shuffle(cases)
                for n,reject in cases:
                    load(name,p,trial,n,reject)
                print(name,trial,'passed',flush=True)
        names = names[1:]+names[:1]
