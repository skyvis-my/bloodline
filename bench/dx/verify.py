"""Exercise the real default sample, log layer and trace encoder on loopback."""
import base64
import http.client
import json
from pathlib import Path
import re
import os
import socket
import tempfile
import subprocess as sp
import time
from google.protobuf.json_format import ParseDict
from opentelemetry.proto.collector.trace.v1.trace_service_pb2 import ExportTraceServiceRequest

host = '127.0.0.1'
trace = '0123456789abcdef0123456789abcdef'
parent = '1111222233334444'
valid = f'00-{trace}-{parent}-01'
secret = 'omit-this-marker'

def check(binary, port):
    with socket.socket() as sock:
        assert sock.connect_ex((host,port)) != 0
    stdout, stderr = tempfile.TemporaryFile(), tempfile.TemporaryFile()
    proc = sp.Popen([str(Path('../../bin')/binary)], stdout=stdout, stderr=stderr)
    ids = []
    try:
        for _ in range(100):
            if proc.poll() is not None:
                raise RuntimeError((binary,proc.returncode))
            try:
                socket.create_connection((host,port),.3).close()
                break
            except ConnectionRefusedError:
                time.sleep(.02)
        cases = [('GET','/orders/42',403 if binary=='sample' else 200),
                 ('GET','/orders/'+secret,403 if binary=='sample' else 404),
                 ('GET','/'+secret,404),('POST','/orders/42',405)]
        if binary=='sample':
            cases.append(('POST','/users',422))
        for index, (method,path,status) in enumerate(cases):
            headers = {'x-demo-role':'member','Traceparent':valid if index==0 else 'invalid',
                       'Authorization':'Bearer '+secret,'Cookie':'test='+secret,'X-Request-ID':secret,
                       'Content-Type':'application/json'}
            conn = http.client.HTTPConnection(host,port,timeout=3)
            conn.request(method,path+'?q='+secret,secret if method=='POST' else None,headers)
            res = conn.getresponse()
            res.read()
            assert res.status==status, (binary,path,res.status)
            assert res.getheader('X-Content-Type-Options')=='nosniff'
            assert res.getheader('Cache-Control')=='no-store'
            ids.append(res.getheader('X-Request-Id'))
            conn.close()
        if binary=='sample':
            # Transport rejections occur before the observation layer.
            conn = http.client.HTTPConnection(host,port,timeout=3)
            conn.request('POST','/users',b' '*65537,{'Content-Type':'application/json'})
            res = conn.getresponse()
            assert res.status==413
            res.read()
            conn.close()
        if binary=='buffered':
            deadline = time.monotonic()+3
            while time.monotonic()<deadline:
                if os.pread(stdout.fileno(),65536,0).count(b'\n')>=len(cases):
                    break
                time.sleep(.002)
    finally:
        proc.terminate()
        proc.wait(timeout=5)
        stdout.seek(0)
        stderr.seek(0)
        out, err = stdout.read().decode(), stderr.read().decode()
        stdout.close()
        stderr.close()
    assert secret not in out+err
    events = [json.loads(line) for line in err.splitlines()]
    assert len(events)==len(cases) and len(set(ids))==len(ids)
    for i,event in enumerate(events):
        assert set(event)=={'trace_id','span_id','duration_ns','start_unix_ns','method','status','route'}
        assert event['span_id']==ids[i] and re.fullmatch('[0-9a-f]{16}',ids[i])
        assert event['status']==cases[i][2]
        assert event['route']==('/orders/{id}' if i<2 else '/users' if i==4 else '')
        assert (event['trace_id']==trace)==(binary=='traced' and i==0)
    if binary not in ('traced','buffered'):
        assert not out
    else:
        assert len(out.splitlines())==len(events)
        for i,line in enumerate(out.splitlines()):
            obj = json.loads(line)
            span = obj['resourceSpans'][0]['scopeSpans'][0]['spans'][0]
            assert span['traceId']==events[i]['trace_id'] and span['spanId']==ids[i]
            assert span.get('parentSpanId')==(parent if i==0 and binary=='traced' else None)
            assert int(span['endTimeUnixNano'])-int(span['startTimeUnixNano'])==events[i]['duration_ns']
            # OTLP JSON encodes identifiers in hex. Protobuf's generic JSON decoder expects base64.
            for key in ('traceId','spanId','parentSpanId'):
                if key in span:
                    span[key]=base64.b64encode(bytes.fromhex(span[key])).decode()
            parsed=ParseDict(obj,ExportTraceServiceRequest())
            assert parsed.resource_spans[0].scope_spans[0].spans[0].kind==2
    print(binary,len(events),'events verified')

for binary in ['sample','logged','traced']:
    check(binary,18481 if binary=='sample' else 18485)
check('buffered',18488)
