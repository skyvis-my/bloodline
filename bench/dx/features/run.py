"""Edit one validation constraint, rebuild/restart and run the same local API contract."""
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
import time

here = Path(__file__).resolve().parent
root = here.parents[2]
host, port = '127.0.0.1', 18487
js = ['elysia', 'express', 'fastify', 'hono', 'koa']
py = ['django', 'fastapi', 'flask', 'litestar', 'starlette']
names = ['bloodline', *js, *py]
out = Path(sys.argv[1]).resolve()
out.mkdir(parents=True)
clock = time.perf_counter

def record(file, obj):
    with (out / file).open('a') as f:
        print(json.dumps(obj), file=f)

def request(path, raw=None, role='member'):
    c = http.client.HTTPConnection(host, port, timeout=4)
    headers = {'x-demo-role': role} if role else {}
    if raw is not None:
        headers['Content-Type'] = 'application/json'
    c.request('GET' if raw is None else 'POST', path, raw, headers)
    r = c.getresponse()
    data = r.read().decode()
    c.close()
    return r, data

def contract(limit):
    denied, missing, invalid = ({'error': x} for x in ['denied','missing','invalid'])
    cases = [
        ('read','/orders/42',None,'member',200,{'id':42}),
        ('missing','/orders/43',None,'member',404,missing),
        ('anonymous','/orders/42',None,'',403,denied),
        ('guard before lookup','/orders/43',None,'guest',403,denied),
        ('guard before decode','/orders','{','guest',403,denied),
        ('anonymous create','/orders','{"quantity":1}','',403,denied),
    ]
    for title,raw in [('malformed','{'),('required','{}'),('type','{"quantity":"1"}'),
                      ('boolean','{"quantity":true}'),('fraction','{"quantity":1.5}'),
                      ('zero','{"quantity":0}'),('negative','{"quantity":-1}'),
                      ('over limit',json.dumps({'quantity':limit+1}))]:
        cases.append((title,'/orders',raw,'member',422,invalid))
    for title,n in [('minimum',1),('maximum',limit),('original boundary',10)]:
        expected = {'quantity':n} if n<=limit else invalid
        cases.append((title,'/orders',json.dumps({'quantity':n}),'member',201 if n<=limit else 422,expected))
    cases.append(('declared output','/orders','{"quantity":2,"extra":"discard"}','member',201,{'quantity':2}))
    for title,path,raw,role,status,body in cases:
        r,data = request(path,raw,role)
        actual = (r.status,r.getheader('Cache-Control'),r.getheader('X-Content-Type-Options'),
                  r.getheader('Content-Type','').split(';')[0],data)
        if actual[:4] != (status,'no-store','nosniff','application/json') or json.loads(data)!=body:
            raise RuntimeError((title,actual))
    return ['public health']+[c[0] for c in cases]

def spec(name,limit):
    if name not in ('fastapi','litestar'):
        return None
    r,data = request('/openapi.json' if name=='fastapi' else '/schema/openapi.json')
    doc = json.loads(data)
    schema = doc['paths']['/orders']['post']['requestBody']['content']['application/json']['schema']
    if '$ref' in schema:
        schema = doc['components']['schemas'][schema['$ref'].split('/')[-1]]
    qty = schema['properties']['quantity']
    assert r.status==200 and qty['maximum']==limit and qty['minimum']==1
    return {'openapi':doc['openapi'],'quantity':qty}

@contextmanager
def server(cmd, folder):
    with tempfile.TemporaryFile() as log:
        proc = sp.Popen(cmd,cwd=folder,stdout=log,stderr=log)
        try:
            deadline = clock()+15
            while clock()<deadline and proc.poll() is None:
                try:
                    r,body = request('/health',role='')
                    if r.status!=200 or body!='ready':
                        raise RuntimeError((r.status,body))
                    break
                except ConnectionRefusedError:
                    time.sleep(.002)
            else:
                raise RuntimeError('server startup failed')
            yield
        except Exception:
            log.seek(0)
            print(log.read().decode()[-1500:],file=sys.stderr)
            raise
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=4)
                except sp.TimeoutExpired:
                    proc.kill()
                    proc.wait()

def setup(name,base):
    folder = base/name
    folder.mkdir()
    if name=='bloodline':
        sp.run([sys.executable,root/'skills/bloodline/scripts/new.py',folder/'workspace'],check=True)
        folder /= 'workspace'
        (folder/'api/tests.blood').unlink()
        (folder/'api/projects.blood').unlink()
        sp.run(['blood','pkg','fetch'],cwd=folder,check=True)
        source = here/'bloodline.blood'
        target = folder/'api/main.blood'
        cmd = ['./server']
    elif name in js:
        source = here/(name+'.mjs')
        target = folder/'app.mjs'
        cmd = ['bun' if name=='elysia' else 'node','app.mjs']
    else:
        source = here/('app_'+name+'.py')
        target = folder/'app.py'
        cmd = [sys.executable,'-B','-m','uvicorn','app:app','--host',host,'--port',str(port),
               '--lifespan','off','--no-access-log','--log-level','error']
    return folder,source.read_text(),target,cmd

def run(name,setup,trial,limit):
    folder,template,target,cmd = setup
    text,n = re.subn(r'\b10\b',str(limit),template)
    assert n==1 and (trial<0 or target.read_text()!=text)
    with socket.socket() as s:
        if s.connect_ex((host,port))==0:
            raise RuntimeError('port busy')
    start = clock()
    target.write_text(text)
    if name=='bloodline':
        sp.run(['blood','build','api.main','--dev','-o','server'],cwd=folder,check=True)
    launch = clock()
    with server(cmd,folder):
        ready = clock()
        cases = contract(limit)
        finish = clock()
        schema = spec(name,limit)
    # Repeat with no edit or rebuild, isolating first-launch effects.
    restart = clock()
    with server(cmd,folder):
        ready_again = clock()
        assert contract(limit)==cases
        again_done = clock()
    row = dict(restart_ms=1000*(ready_again-restart),recheck_ms=1000*(again_done-restart),name=name,trial=trial,limit=limit,lines=sum(bool(x.strip()) for x in template.splitlines()),
               size=len(template.encode()),prepare_ms=1000*(launch-start),ready_ms=1000*(ready-launch),
               contract_ms=1000*(finish-ready),total_ms=1000*(finish-start),cases=cases,schema=schema)
    record('runs.jsonl',row)
    print(name,trial,round(row['total_ms'],1),'ms',flush=True)

for cmd in ['uname -sm','sw_vers','sysctl machdep.cpu.brand_string hw.ncpu hw.memsize',
            'blood --version','node -v','bun -v','date -u','uptime']:
    record('env.jsonl',[cmd,sp.getoutput(cmd)])
record('env.jsonl',['python',sys.version])
rng = random.Random(20261228)
with tempfile.TemporaryDirectory(dir=here.parent) as tmp:
    configs = {name:setup(name,Path(tmp)) for name in names}
    errors=[]
    for name in names:
        try:
            run(name,configs[name],-1,10)
        except Exception as e:
            print(name, str(e)[:500],flush=True)
            errors.append(name)
    if errors:
        sys.exit('Failed baseline: '+str(errors))
    if '--check' not in sys.argv:
        for i,limit in enumerate([8,12,7,11,9]):
            rng.shuffle(names)
            for name in names:
                run(name,configs[name],i,limit)
