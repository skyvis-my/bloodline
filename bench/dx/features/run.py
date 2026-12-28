"""Edit one validation constraint, rebuild/restart and run the same local API contract."""
from contextlib import contextmanager, nullcontext
import argparse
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
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('output', type=Path)
parser.add_argument('--check', action='store_true')
parser.add_argument('--contracts', action='store_true', help='Run untimed regression cases on the baseline')
parser.add_argument('--bloodline-only', action='store_true')
parser.add_argument('--rules', action='store_true', help='Bloodline only, change launch configuration')
parser.add_argument('--scratch', type=Path, help='Caller-managed parent for a fresh contract workspace')
parser.add_argument('--client-pairs', action='store_true', help='Compare connection policies on one live server')
parser.add_argument('--interactive', action='store_true', help='Read numeric bounds on stdin after the first build')
parser.add_argument('--fresh', action='store_true', help='Control with one connection per request')
args = parser.parse_args()
if args.contracts:
    if args.rules or args.interactive or args.client_pairs or args.fresh:
        parser.error('--contracts requires the standard baseline')
    args.check = True
if args.interactive:
    args.rules = True
if args.scratch and not (args.check and args.bloodline_only):
    parser.error('--scratch requires --check --bloodline-only')
if args.client_pairs:
    args.bloodline_only = args.check = True
if args.bloodline_only or args.rules:
    names = ['bloodline']
out = args.output.resolve()
out.mkdir(parents=True)
clock = time.perf_counter

def record(file, obj):
    with (out / file).open('a') as f:
        print(json.dumps(obj), file=f)

def request(path, raw=None, role='member', connection=None):
    c = connection or http.client.HTTPConnection(host, port, timeout=4)
    headers = {'x-demo-role': role} if role else {}
    if raw is not None:
        headers['Content-Type'] = 'application/json'
    c.request('GET' if raw is None else 'POST', path, raw, headers)
    r = c.getresponse()
    data = r.read().decode()
    if connection is None or args.fresh:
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
    value = min(limit,2)
    extra = '{"quantity":%d,"extra":"discard"}' % value
    cases.append(('declared output','/orders',extra,'member',201,{'quantity':value}))
    connection = http.client.HTTPConnection(host, port, timeout=4)
    try:
        for title,path,raw,role,status,body in cases:
            try:
                r,data = request(path,raw,role,connection)
            except OSError as exc:
                raise RuntimeError(f'{title} {path} at limit {limit}: {exc}') from exc
            actual = (r.status,r.getheader('Cache-Control'),r.getheader('X-Content-Type-Options'),
                      r.getheader('Content-Type','').split(';')[0],data)
            if (actual[:4] != (status,'no-store','nosniff','application/json') or
                    json.dumps(json.loads(data),sort_keys=True)!=json.dumps(body,sort_keys=True)):
                raise RuntimeError((title,actual))
    finally:
        connection.close()
    return ['public health']+[c[0] for c in cases]

def spec(name,limit):
    if name not in ('bloodline','fastapi','litestar'):
        return None
    r,data = request('/openapi.json' if name!='litestar' else '/schema/openapi.json')
    doc = json.loads(data)
    schema = doc['paths']['/orders']['post']['requestBody']['content']['application/json']['schema']
    if '$ref' in schema:
        schema = doc['components']['schemas'][schema['$ref'].split('/')[-1]]
    qty = schema['properties']['quantity']
    if r.status!=200 or qty['maximum']!=limit or qty['minimum']!=1:
        raise RuntimeError(('stale schema',qty,limit))
    if name=='bloodline':
        read = doc['paths']['/orders/{id}']['get']
        post = doc['paths']['/orders']['post']
        if (read['parameters'] != [dict(name='id',required=True,schema={'type':'string'},**{'in':'path'})]
                or not post['x-bloodline-guarded'] or schema['required']!=['quantity']
                or not {'403','404','422'} <= post['responses'].keys()):
            raise RuntimeError(('incorrect API description',doc))
        if args.contracts:
            from generated import exercise
            exercise(doc, record)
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
                except (ConnectionRefusedError, ConnectionResetError) as exc:
                    # Only the idempotent startup probe can race listener initialization.
                    if isinstance(exc, ConnectionResetError):
                        print('Health probe reset during startup',file=sys.stderr)
                    time.sleep(.002)
            else:
                raise RuntimeError('server startup failed')
            yield
        except Exception:
            try:
                proc.wait(timeout=.2)
            except sp.TimeoutExpired:
                pass
            print(f'Server status at failure: {proc.poll()}',file=sys.stderr)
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
        for src in (folder/'api').glob('*.blood'):
            if src.name not in ('main.blood', 'package.blood'):
                src.unlink()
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
    if n!=1 or (trial>=0 and not args.rules and target.read_text()==text):
        raise RuntimeError('expected one changed source limit')
    with socket.socket() as s:
        if s.connect_ex((host,port))==0:
            raise RuntimeError('port busy')
    start = clock()
    if args.rules:
        if trial<0:
            text = template.replace('maximum: 10', 'maximum: maximum').replace(
                '    let orders =', """    let maximum = provide { std.sys.Host } {
        std.num.parse_u64(std.os.args()[0]) ?? return
    }
    let orders =""")
            target.write_text(text)
        config = folder/'maximum.txt'
        config.write_text(str(limit))
        cmd = [*cmd,config.read_text()]
    else:
        target.write_text(text)
    if name=='bloodline' and (not args.rules or trial<0):
        sp.run(['blood','build','api.main','--dev','-o','server'],cwd=folder,check=True)
    launch = clock()
    with server(cmd,folder):
        ready = clock()
        cases = contract(limit)
        finish = clock()
        try:
            schema = spec(name,limit)
        except OSError as exc:
            raise RuntimeError(f'OpenAPI probe: {exc}') from exc
        if args.contracts:
            from contracts import exercise
            exercise(name, host, port, record)
        if args.client_pairs:
            original = args.fresh
            for pair in range(20):
                for args.fresh in (bool(pair%2), not bool(pair%2)):
                    tick = clock()
                    checked = contract(limit)
                    elapsed = 1000*(clock()-tick)
                    if checked != cases:
                        raise RuntimeError('incomplete paired contract')
                    record('pairs.jsonl',dict(pair=pair,fresh=args.fresh,ms=elapsed,cases=len(checked)-1))
            args.fresh = original
    # Repeat with no edit or rebuild, isolating first-launch effects.
    restart = clock()
    with server(cmd,folder):
        ready_again = clock()
        if contract(limit)!=cases:
            raise RuntimeError('restart contract mismatch')
        again_done = clock()
    if args.rules:
        template = target.read_text()
    row = dict(fresh=args.fresh,config=args.rules,restart_ms=1000*(ready_again-restart),recheck_ms=1000*(again_done-restart),name=name,trial=trial,limit=limit,lines=sum(bool(x.strip()) for x in template.splitlines()),
               size=len(template.encode()),prepare_ms=1000*(launch-start),ready_ms=1000*(ready-launch),
               contract_ms=1000*(finish-ready),total_ms=1000*(finish-start),cases=cases,schema=schema)
    record('runs.jsonl',row)
    print(name,trial,round(row['total_ms'],1),'ms',flush=True)

for cmd in ['uname -sm','sw_vers','sysctl machdep.cpu.brand_string hw.ncpu hw.memsize',
            'blood --version','node -v','bun -v','date -u','uptime']:
    record('env.jsonl',[cmd,sp.getoutput(cmd)])
record('env.jsonl',['python',sys.version])
rng = random.Random(20261228)
with (nullcontext(args.scratch) if args.scratch else tempfile.TemporaryDirectory(dir=here.parent)) as tmp:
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
    if args.interactive:
        print('Enter one maximum per line, or EOF to finish.',flush=True)
        for i,line in enumerate(sys.stdin):
            if not re.fullmatch('[1-9][0-9]{0,8}',line.strip()):
                print('Expected a positive integer up to 999999999',flush=True)
                continue
            run('bloodline',configs['bloodline'],i,int(line))
    elif not args.check:
        for i,limit in enumerate([8,12,7,11,9]):
            rng.shuffle(names)
            for name in names:
                run(name,configs[name],i,limit)
