"""Summarize the larger routing table and the paired response ownership runs."""
import json
from pathlib import Path
import re
from statistics import median
import sys

root = Path(sys.argv[1])
def rows(name):
    return [json.loads(line) for line in (root / name).read_text().splitlines()]

data = rows('wrk.jsonl')
payload = (root / 'allocations.jsonl').exists()
assert len(data) == (24 if payload else 72)
assert len(rows('parity.jsonl')) == (5 if payload else 45)
assert all('Socket errors' not in r['raw'] and 'Non-2xx' not in r['raw'] for r in data)
assert all(r['rss_kib'] and r['cpu_pct'] for r in data)

def latency(raw, p):
    n, unit = re.search(rf'\s{p}%\s+([\d.]+)(us|ms|s)', raw).groups()
    return float(n) * {'us':1,'ms':1000,'s':1000000}[unit]

def summarize(group):
    assert sorted((r['trial'],r['seconds']) for r in group) == [(i,s) for i in range(3) for s in (1,5)]
    samples = [r for r in group if r['seconds']==5]
    rates = [float(re.search(r'Requests/sec:\s+(\S+)',r['raw'])[1]) for r in samples]
    cpu = median(median(r['cpu_pct']) for r in samples)
    rss = median(max(r['rss_kib']) for r in samples)/1024
    tails = ' | '.join(f"{median(latency(r['raw'],p) for r in samples):,.0f}" for p in (50,90,99))
    return f'{median(rates):,.0f} | {min(rates):,.0f}–{max(rates):,.0f} | {tails} | {rss:.2f} | {cpu:.1f} |'

columns = 'Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB | CPU % |'
if payload:
    print('| Path | Allocs | Bytes | ' + columns)
    print('|---|' + '---:|'*9)
    allocs = rows('allocations.jsonl')
    for route, path in enumerate(['/clone/1024','/write/1024','/clone/65536','/write/65536'],1):
        batch = [r for r in allocs if r['path']==path][1:]
        assert len(batch) == 10
        n = median(r['allocations'] for r in batch)
        size = median(r['bytes'] for r in batch)
        print(f'| {path} | {n:g} | {size:,.0f} |', summarize([r for r in data if r['route']==route]))
else:
    print('| Connections | Server | ' + columns)
    print('|---:|---|' + '---:|'*7)
    for c in (1,16,64,256):
        for name in ('bloodline','plain','elysia'):
            print(f'| {c} | {name} |', summarize([r for r in data if r['connections']==c and r['name']==name]))
total = sum(int(re.search(r'(\d+) requests in',r['raw'])[1]) for r in data if r['seconds']==5)
print(f'\n{total:,} measured requests.')
