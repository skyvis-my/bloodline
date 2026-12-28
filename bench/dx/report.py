"""Summarize only complete, successful trials. Run from bench/dx."""
import json
import re
import sys
from pathlib import Path
from statistics import median

def metric(raw, p):
    n, unit = re.search(rf'\s{p}%\s+([\d.]+)(us|ms|s)',raw).groups()
    return float(n)*{'us':1,'ms':1000,'s':1000000}[unit]

def summarize(folder, count):
    def read(name):
        return [json.loads(line) for line in (Path(folder)/name).read_text().splitlines()]
    starts, rows = read('startup.jsonl'), read('wrk.jsonl')
    names = sorted(set(r['name'] for r in rows))
    assert len(names)==count and len(starts)==count*4 and len(rows)==count*6
    total = 0
    print('| Fixture | Lines | Bytes | Ready ms | Median req/s | Min–max | p50 µs | p99 µs | RSS MiB |')
    print('|---|'+'---:|'*8)
    for name in names:
        times = [r for r in starts if r['name']==name]
        assert sorted(r['trial'] for r in times)==[-1,0,1,2] and all(r['checks']==4 for r in times)
        group = [r for r in rows if r['name']==name]
        assert sorted((r['seconds'],r['trial']) for r in group)==[(s,i) for s in (1,3) for i in range(3)]
        assert all('Socket errors' not in r['raw'] and 'Non-2xx' not in r['raw'] for r in group)
        measured = [r for r in group if r['seconds']==3]
        raw = [r['raw'] for r in measured]
        total += sum(int(re.search(r'(\d+) requests in',s)[1]) for s in raw)
        rates = [float(re.search(r'Requests/sec:\s+(\S+)',s)[1]) for s in raw]
        tails = ' | '.join(f'{median(metric(s,p) for s in raw):,.0f}' for p in [50,99])
        rss = median(max(r['rss']) for r in measured)/1024
        ms = median(r['ms'] for r in times)
        size = f"{times[0]['lines']} | {times[0]['size']}" if count not in (5,6) else '— | —'
        print(f'| {name} | {size} | {ms:.1f} | {median(rates):,.0f} | {min(rates):,.0f}–{max(rates):,.0f} | {tails} | {rss:.2f} |')
    print(f'\n{total:,} measured requests.\n')

if __name__ == '__main__':
    core, micro, quick = sys.argv[1:] or ['results', 'micro', 'quick']
    summarize(core, 11)
    summarize(micro, 6 if '"queued"' in (Path(micro)/'startup.jsonl').read_text() else 5)
    summarize(quick, 1)
