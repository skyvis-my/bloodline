"""Nested-prefix route depth load harness for one loopback binary. Stdlib only."""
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
import time

host = '127.0.0.1'
port = 18493
depths = [1, 3, 5, 10]
role = 'x-demo-role'
clock = time.perf_counter


def path(depth):
    return '/a' * depth + '/42'


parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('binary', type=Path)
parser.add_argument('peer', type=Path)
parser.add_argument('directory', type=Path)
args = parser.parse_args()
binary = args.binary.resolve()
out = args.directory
out.mkdir()


def record(file, **data):
    with (out / file).open('a') as f:
        print(json.dumps(dict(data,name=name,round=trial)), file=f)


def get(depth, authorized):
    client = http.client.HTTPConnection(host, port, timeout=5)
    try:
        client.request('GET', path(depth), headers={role: 'member'} if authorized else {})
        res = client.getresponse()
        return res.status, res.read()
    finally:
        client.close()


def verify(depth):
    start = clock()
    for _ in range(3):
        try:
            granted, body = get(depth, True)
            break
        except (ConnectionRefusedError, http.client.RemoteDisconnected):
            time.sleep(.05)
    else:
        raise RuntimeError('no response for depth ' + str(depth))
    if (granted, body) != (200, b'ok'):
        raise ValueError(('authorized', depth, granted, body[:64]))
    denied, denied_body = get(depth, False)
    if denied != 403:
        raise ValueError(('anonymous', depth, denied, denied_body[:64]))
    record('checks.jsonl', depth=depth, path=path(depth), granted=granted, body=body.decode(),
           denied=denied, denied_body=denied_body.decode(errors='replace')[:64],
           ms=1000 * (clock() - start))


@contextmanager
def serve():
    with socket.socket() as probe:
        if probe.connect_ex((host, port)) == 0:
            raise RuntimeError('port busy ' + str(port))
    with (out / 'binary.log').open('w+b') as log:
        proc = sp.Popen([str(binary)], stdout=log, stderr=log)
        try:
            start = clock()
            while proc.poll() is None:
                with socket.socket() as probe:
                    probe.settimeout(.3)
                    if probe.connect_ex((host, port)) == 0:
                        break
                if clock() - start > 15:
                    raise RuntimeError('startup failed after 15s, see ' + str(out / 'binary.log'))
                time.sleep(.005)
            else:
                raise RuntimeError(f'binary exited early with {proc.returncode}, see {out / "binary.log"}')
            record('startup.jsonl', ms=1000 * (clock() - start))
            yield proc
        except Exception:
            log.seek(0)
            sys.stderr.write(log.read()[-1300:].decode(errors='replace'))
            raise
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=5)
                except sp.TimeoutExpired:
                    proc.kill()
                    proc.wait()


def microseconds(text):
    value, unit = re.search(r'([\d.]+)(us|ms|s)', text).groups()
    return float(value) * {'us': 1, 'ms': 1000, 's': 1000000}[unit]


def load(depth, trial, warm):
    if proc.poll() is not None:
        raise RuntimeError(f'binary exited with {proc.returncode} before depth {depth} trial {trial}')
    cmd = ['wrk', '-t2', '-c16', '-d1s', '--latency', '-H', f'{role}: member',
           f'http://{host}:{port}{path(depth)}']
    start = clock()
    wrk = sp.run(cmd, capture_output=True, text=True, timeout=20)
    elapsed = clock() - start
    raw = wrk.stdout
    rps = re.search(r'Requests/sec:\s+(\S+)', raw)
    p99 = re.search(r'^\s+99%\s+[\d.]+(?:us|ms|s)', raw, re.M)
    sent = re.search(r'([\d,]+) requests in', raw)
    rejected = re.search(r'Non-2xx or 3xx responses:\s*(\d+)', raw)
    non_2xx = int(rejected[1]) if rejected else 0
    requests = int(sent[1].replace(',', '')) if sent else None
    record('wrk.jsonl', depth=depth, trial=trial, warm=warm, path=path(depth), cmd=cmd,
           wall_ms=1000 * elapsed, exit=wrk.returncode, raw=raw, requests=requests,
           successes=None if requests is None else requests - non_2xx, non_2xx=non_2xx,
           rps=float(rps[1]) if rps else None,
           p99_us=microseconds(p99[0]) if p99 else None)
    problems = []
    if wrk.returncode:
        problems.append(f'wrk exited {wrk.returncode}: {wrk.stderr.strip()[:120]}')
    if 'Socket errors' in raw:
        problems.append('socket errors')
    if non_2xx:
        problems.append(f'{non_2xx} non-2xx responses')
    if not sent:
        problems.append('wrk reported no requests')
    if not rps:
        problems.append('missing requests/sec')
    if not p99:
        problems.append('missing p99 latency')
    if problems:
        raise RuntimeError(('depth', depth, 'trial', trial, problems, raw))


rng = random.Random(20261228)
for trial in range(3):
    targets = [('bloodline',args.binary),('blust',args.peer)]
    if trial % 2:
        targets.reverse()
    order = list(depths)
    rng.shuffle(order)
    for name,program in targets:
        binary = program.resolve()
        with serve() as proc:
            for depth in depths:
                verify(depth)
            record('order.jsonl', trial=trial, depths=order)
            for depth in order:
                load(depth, trial, True)
                load(depth, trial, False)
                print(name, trial, depth, flush=True)
