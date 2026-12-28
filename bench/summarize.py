"""Recompute summary from raw wrk output. Reject incomplete matrices."""
import json
from pathlib import Path
import re
from statistics import median
import sys

root = Path(sys.argv[1])

def rows(file):
    return [json.loads(line) for line in (root/file).read_text().splitlines()]

def latency(raw, p):
    value, unit = re.search(rf'\s{p}%\s+([\d.]+)(us|ms|s)', raw).groups()
    return float(value) * {'us':1,'ms':1000,'s':1000000}[unit]

data = rows('wrk.jsonl')
starts = rows('startup.jsonl')
# Preserve archived runs made before the project was renamed.
for row in data + starts:
    if row['name'] == 'rill':
        row['name'] = 'bloodline'
names = ['bloodline', 'plain', 'elysia']
assert len(data) == 72 and len(rows('parity.jsonl')) == 42
print('| Route | Server | Median req/s | Min–max | p50 µs | p90 µs | p99 µs | RSS MiB |')
print('|---|---|---:|---:|---:|---:|---:|---:|')
total = 0
for route, label in enumerate(['Hello', 'ID', 'Create', 'Order']):
    for name in names:
        group = [r for r in data if r['route']==route and r['name']==name]
        assert sorted((r['trial'],r['seconds']) for r in group)==[(i,s) for i in range(3) for s in (1,3)]
        samples = [r for r in group if r['seconds']==3]
        raw = [r['raw'] for r in samples]
        assert all('Socket errors' not in s and 'Non-2xx' not in s for s in raw)
        total += sum(int(re.search(r'(\d+) requests in',s)[1]) for s in raw)
        rates = [float(re.search(r'Requests/sec:\s+(\S+)',s)[1]) for s in raw]
        rss = median(max(r['rss_kib']) for r in samples)/1024
        tails = ' | '.join(f'{median(latency(s,p) for s in raw):.0f}' for p in [50,90,99])
        print(f'| {label} | {name} | {median(rates):,.0f} | {min(rates):,.0f}–{max(rates):,.0f} | {tails} | {rss:.2f} |')
print(f'\n{total:,} measured requests.\n')
for name in names:
    times = [r['ms'] for r in starts if r['name']==name]
    assert len(times) == 13
    print(f'{name} readiness median {median(times):.2f} ms, range {min(times):.2f}–{max(times):.2f} ms.')
