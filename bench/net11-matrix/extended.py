import json
import os
from pathlib import Path
import sqlite3
import sys
import tempfile
import time

from runner import command, engines, out, request, run, server


def require(condition, detail):
    if not condition:
        raise ValueError(detail)


def numeric(mode, engine, rnd):
    n = int(mode)
    if n:
        paths = [f'/catalog/{n-1}']
    else:
        paths = ['/payload/'+str(size) for size in (1024,65536,1048576)]
    for path in paths:
        def probe():
            status, body, h = request(18481, path)
            require(status == 200 and h.get('x-content-type-options') == 'nosniff', (status,h))
            if n:
                require(body == b'ok', body[:100])
                require(request(18481,'/catalog/0')[:2] == (200,b'ok'), n)
                require(request(18481,f'/catalog/{n}')[0] == 404, n)
            else:
                size = int(path.split('/')[-1])
                require(len(body)==size and json.loads(body)=={'data':'x'*(size-11)}, (size,len(body)))
        run(engine, mode, path, 18481, 32 if n else 8, 4, rnd, probe)


def guarded(mode, engine, rnd):
    path = '/orders/42'
    def probe():
        status, body, h = request(18485,path,headers={'x-demo-role':'member'})
        require(status==200 and json.loads(body)=={'id':42} and h.get('cache-control')=='no-store',
                (status,body,h))
        require(request(18485,path)[0]==403, 'member check')
    if mode!='dx':
        with tempfile.TemporaryFile() as f:
            with server(command(engine,mode),18485,probe,output=f):
                time.sleep(.1)
            f.seek(0)
            records = [json.loads(line) for line in f if line.strip()]
            events = [r for r in records if r.get('status')==200]
            require(events and len(events[0]['trace_id'])==32, records)
            if mode=='traced':
                spans = [r['resourceSpans'][0]['scopeSpans'][0]['spans'][0] for r in records if 'resourceSpans' in r]
                require(any(s['traceId']==events[0]['trace_id'] for s in spans), records)
    run(engine, mode, path, 18485, 32, 4, rnd, probe, ['-H','x-demo-role: member'])


def database(engine, rnd):
    with tempfile.TemporaryDirectory() as tmp:
        path = str(Path(tmp)/'matrix.sqlite')
        with sqlite3.connect(path) as conn:
            conn.execute('PRAGMA journal_mode=WAL')
            conn.execute('CREATE TABLE counter(n INTEGER NOT NULL)')
            conn.execute('INSERT INTO counter VALUES (0)')
        conn.close()
        values = []
        def probe():
            status, body, _ = request(18481,'/increment','POST')
            require(status==200 and int(body)>0, (status,body))
            values.append(int(body))
        row = run(engine,'database','/increment',18481,8,4,rnd,probe,
                  ['-s','transaction.lua'],dict(os.environ,MATRIX_DB=path))
        if row:
            with sqlite3.connect(path) as conn:
                final = conn.execute('SELECT n FROM counter').fetchone()[0]
            conn.close()
            expected = row['requests']+row['warm']['requests']+2
            require(values[0]==1 and expected<=final<=expected+16 and values[-1]<=final, (expected,final,values))
            (out/f'commits-{engine}-{rnd}.txt').write_text(f'expected {expected} committed {final} probes {values}\n')


payload = b'{"action":"approve","data":{"note":"ok"}}'
deal = '/api/deals/7'


def call(key='seed', rev=1, role='member', path=deal, body=payload):
    return request(18520,path,'POST',body,{'Content-Type':'application/json','X-Demo-Role':role,
                   'If-Match':f'"{rev}"','Idempotency-Key':key})


def approval(engine, rnd):
    def probe():
        status,body,h = call()
        require(status==200 and json.loads(body)=={'revision':2} and h['etag']=='"2"',(status,body,h))
        require(call(role='guest')[0]==403 and call(path='/api/deals/8')[0]==403,'access')
        require(call(path='/v1/deals/7')[2].get('idempotent-replayed')=='true','alias')
        require(call(body=payload.replace(b'ok',b'changed'))[0]==409,'conflict')
        require(call('stale')[0]==412,'stale')
        require(call('bad',2,body=payload.replace(b'ok',b''))[0]==422,'validation')
    run(engine,'business',deal,18520,32,4,rnd,probe,['-s','replay.lua'])
    target = out/f'workflow-{engine}-{rnd}.txt'
    if target.exists():
        return
    with server(command(engine,'business'),18520,probe):
        timings = []
        for rev in range(2,302):
            start = time.perf_counter_ns()
            status,body,h = call(str(rev),rev)
            timings.append((time.perf_counter_ns()-start)/1e6)
            require(status==200 and json.loads(body)=={'revision':rev+1} and
                    h['etag']==f'"{rev+1}"' and 'idempotent-replayed' not in h, (rev,status,body,h))
        require(call('301',301)[2].get('idempotent-replayed')=='true','last replay')
        target.write_text(json.dumps(timings)+'\n')


def sustain(engine):
    def probe():
        require(request(18090,'/users/42')[:2]==(200,b'{"id":42,"name":"Ada"}'),engine)
    run(engine,'public','/users/42',18090,32,60,0,probe)


for i,mode in enumerate(sys.argv[2:]):
    for engine in engines[i%3:]+engines[:i%3]:
        if mode.isdigit():
            numeric(mode,engine,0)
        elif mode=='business':
            approval(engine,0)
        elif mode=='database':
            database(engine,0)
        elif mode=='sustain':
            sustain(engine)
        else:
            guarded(mode,engine,0)

# Repeat the telemetry comparison with modes adjacent per implementation
# and rotate their order to reduce sensitivity to changing host load.
if all(m in sys.argv[2:] for m in ('dx','logged','traced')):
    modes = ['dx','logged','traced']
    for rnd in [1,2]:
        for engine in engines[rnd:]+engines[:rnd]:
            for mode in modes[rnd:]+modes[:rnd]:
                guarded(mode,engine,rnd)
