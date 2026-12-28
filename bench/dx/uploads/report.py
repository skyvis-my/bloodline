"""Summarize complete upload and cookie measurements, never smoke checks."""
from pathlib import Path
import json
import re
from statistics import median
import sys

folder = Path(sys.argv[1])
def rows(name):
    return [json.loads(line) for line in (folder/(name+'.jsonl')).read_text().splitlines()]

def latency(row, pct):
    m = re.search(rf'{pct}%\s+([\d.]+)(us|ms|s)', row['raw'])
    return float(m[1])*{'us':1,'ms':1000,'s':1000000}[m[2]]

def trials(group):
    if sorted(r['trial'] for r in group)!=[0,1,2]:
        raise ValueError('missing trial or duplicate sample')
    return group

sizes = [1024,102400,1048576,10485760,104857600]
names = ['bloodline','stream','store','blust','elysia','express','fastify','hono','koa',
         'django','fastapi','flask','litestar','starlette']
uploads = rows('uploads')
cookies = rows('cookies')
starts = rows('startup')
if (len(uploads),len(cookies),len(starts)) != (210,72,42):
    raise ValueError('incomplete measurement grid')

print('### Uploads\n')
print('| App | 1 KiB ms | 100 KiB ms | 1 MiB ms | 10 MiB ms | 100 MiB ms | 100 MiB range ms | MiB/s | Sampled RSS MiB |')
print('|---|---:|---:|---:|---:|---:|---:|---:|---:|')
for name in names:
    times = []
    for size in sizes:
        group = trials([r for r in uploads if r['name']==name and r['size']==size])
        values = [r['ms'] for r in group]
        times.append(f'{median(values):.2f}')
    rate = median(r['mib_s'] for r in group)
    rss = median(r['rss_peak'] for r in group)/1048576
    print(f"| {name} | {' | '.join(times)} | {min(values):.1f}–{max(values):.1f} | {rate:.1f} | {rss:.1f} |")

print('\n### Cookie read and write\n')
print('| App | Requests/s | Range | p50 µs | p99 µs | Ready ms |')
print('|---|---:|---:|---:|---:|---:|')
for name in names:
    startup = trials([r for r in starts if r['name']==name])
    if name in ('stream','store'):
        continue
    trials([r for r in cookies if r['name']==name and r['warm']])
    measured = trials([r for r in cookies if r['name']==name and not r['warm']])
    rates = [r['rps'] for r in measured]
    p50,p99 = [median(latency(r,pct) for r in measured) for pct in [50,99]]
    ready = median(r['ready_ms'] for r in startup)
    print(f'| {name} | {median(rates):,.0f} | {min(rates):,.0f}–{max(rates):,.0f} | {p50:.0f} | {p99:.0f} | {ready:.1f} |')

if len(sys.argv) > 2:
    folder = Path(sys.argv[2])
    loads = rows('wrk')
    checks = rows('checks')
    if len(loads)!=48 or len(checks)!=24 or any(
            r['exit'] or r['non_2xx'] or 'Socket errors' in r['raw'] for r in loads):
        raise ValueError('incomplete or failed depth grid')
    print('\n### Guarded path depth\n')
    print('| App | Prefixes | Requests/s | Range | p50 µs | p99 µs |')
    print('|---|---:|---:|---:|---:|---:|')
    for name in ['bloodline','blust']:
        for depth in [1,3,5,10]:
            group = [r for r in loads if r['name']==name and r['depth']==depth]
            valid = [r['round'] for r in checks if r['name']==name and r['depth']==depth
                     and (r['granted'],r['body'],r['denied'])==(200,'ok',403)]
            if sorted(valid)!=[0,1,2]:
                raise ValueError('route parity failed')
            trials([r for r in group if r['warm']])
            measured = trials([r for r in group if not r['warm']])
            rates = [r['rps'] for r in measured]
            p50,p99 = [median(latency(r,pct) for r in measured) for pct in [50,99]]
            print(f'| {name} | {depth} | {median(rates):,.0f} | {min(rates):,.0f}–{max(rates):,.0f} | {p50:.0f} | {p99:.0f} |')
