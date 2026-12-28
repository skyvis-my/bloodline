"""Summarize only complete runs of the feature benchmark."""
from pathlib import Path
import json
import statistics as stats
import sys

if not __debug__:
    sys.exit('Use Python without -O for report validation')

folder = Path(sys.argv[1] if len(sys.argv)>1 else 'results')
rows = [json.loads(line) for line in (folder/'runs.jsonl').read_text().splitlines()]
labels = dict(bloodline='Bloodline', express='Express', fastify='Fastify', hono='Hono',
              koa='Koa', elysia='Elysia RC', fastapi='FastAPI', django='Django',
              litestar='Litestar', starlette='Starlette', flask='Flask')
limits = [10,8,12,7,11,9]
assert len(rows)==66 and {r['name'] for r in rows}==set(labels)
assert all(r['cases']==rows[0]['cases'] and len(set(r['cases']))==19 for r in rows)
summary = []
for name,label in labels.items():
    runs = [r for r in rows if r['name']==name]
    assert [r['trial'] for r in runs]==list(range(-1,5))
    assert [r['limit'] for r in runs]==limits
    assert len({(r['lines'],r['size']) for r in runs})==1
    for r in runs:
        if name in ('fastapi','litestar') or (name=='bloodline' and 'config' in r):
            assert r['schema']['quantity']['maximum']==r['limit']
            assert r['schema']['quantity']['minimum']==1
    timed = runs[1:]
    times = [r['total_ms'] for r in timed]
    med = lambda field: stats.median(r[field] for r in timed)
    summary.append((label,runs[0]['lines'],runs[0]['size'],med('prepare_ms'),med('ready_ms'),
                    med('contract_ms'),stats.median(times),min(times),max(times),med('restart_ms'),med('recheck_ms')))
print('| Stack | Lines | Bytes | Write + build | Start | Checks | Total | Range | Restart | Recheck |')
print('|---|---:|---:|---:|---:|---:|---:|---:|')
for label,lines,size,build,start,checks,total,lo,hi,restart,recheck in sorted(summary,key=lambda r:r[6]):
    print(f'| {label} | {lines} | {size} | {build:.1f} | {start:.1f} | {checks:.1f} | {total:.1f} | {lo:.1f}–{hi:.1f} | {restart:.1f} | {recheck:.1f} |')
print()
print('Peer medians across ten stacks, excluding Bloodline, were '
      f'{stats.median(r[1] for r in summary[1:]):g} lines and {stats.median(r[6] for r in summary[1:]):.1f} ms per edit.')
