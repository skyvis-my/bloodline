"""Validate the full measurement grid and emit a Markdown table."""
import itertools
import json
from pathlib import Path
import re
from statistics import median
import sys

root = Path(sys.argv[1] if len(sys.argv)>1 else 'results')
def rows(name):
    return [json.loads(line) for line in (root/(name+'.jsonl')).read_text().splitlines()]

def latency(raw, p):
    m = re.search(rf'{p}%\s+([\d.]+)(us|ms|s)',raw)
    return float(m[1])*{'us':1,'ms':1000,'s':1000000}[m[2]]

names = ['bloodline','elysia','hono']
depths = [0,1,3,5,10]
runs = rows('wrk')
if len(runs)!=108 or sum(r['warm'] for r in runs)!=18:
    raise ValueError('expected 90 timed runs and 18 warmups')
for r in runs:
    raw = r['raw']
    total = int(re.search(r'(\d+) requests in',raw)[1])
    bad = re.search(r'Non-2xx or 3xx responses: (\d+)',raw)
    if 'Socket errors' in raw or (int(bad[1]) if bad else 0)!=(total if r['reject'] else 0):
        raise ValueError('unexpected response counts')
    r['rps'] = float(re.search(r'Requests/sec:\s+(\S+)',raw)[1])
    r['p50'],r['p99'] = latency(raw,50),latency(raw,99)
    r['mib'] = r['rss_kib']/1024
for reject in [False,True]:
    print('### '+('Early denial' if reject else 'Success')+'\n')
    print('| Server | Checks | Median req/s | Range | p50 µs | p99 µs | RSS MiB |')
    print('|---|---:|---:|---:|---:|---:|---:|')
    for name,n in itertools.product(names,depths):
        group = [r for r in runs if not r['warm'] and (r['name'],r['n'],r['reject'])==(name,n,reject)]
        if sorted(r['trial'] for r in group)!=[0,1,2]:
            raise ValueError((name,n,reject))
        rate = [r['rps'] for r in group]
        mid = lambda key: median(r[key] for r in group)
        print(f"| {name} | {n} | {median(rate):,.0f} | {min(rate):,.0f}–{max(rate):,.0f} | {mid('p50'):.0f} | {mid('p99'):.0f} | {mid('mib'):.1f} |")
    print()

heap = rows('heap')
if len(heap)!=100:
    raise ValueError('incomplete heap samples')
for n,reject in itertools.product(depths,[False,True]):
    group = [r for r in heap if r['n']==n and r['reject']==reject]
    if sorted(r['trial'] for r in group)!=list(range(10)):
        raise ValueError('incomplete heap samples')
print('Maximum Bloodline application heap counters across 100 calls were '
      f"{max(r['allocs'] for r in heap)} allocations and {max(r['bytes'] for r in heap)} bytes.")
if len(sys.argv)>2:
    root = Path(sys.argv[2])
    edits = rows('edits')
    if len(edits)!=18:
        raise ValueError('incomplete edit series')
    print('\n### Editing a handler\n')
    print('| Server | Write + build ms | Through last check ms | Range ms |')
    print('|---|---:|---:|---:|')
    for name in names:
        group = [r for r in edits if r['name']==name]
        if [(r['trial'],r['order_id']) for r in group]!=list(enumerate(range(42,48),-1)):
            raise ValueError('unexpected edit sequence')
        ms = [r['total_ms'] for r in group[1:]]
        build = median(r['prepare_ms'] for r in group[1:])
        print(f'| {name} | {build:.1f} | {median(ms):.1f} | {min(ms):.1f}–{max(ms):.1f} |')
