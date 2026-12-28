"""Validate matched trials before emitting Markdown. No server or network needed."""
from collections import Counter
import json
from pathlib import Path
import re
from statistics import median

ROOT = Path(__file__).resolve().parent


def latency(text, percentile):
    value, unit = re.search(rf'\s{percentile}%\s+([\d.]+)(us|ms|s)', text).groups()
    return float(value) * {'us': 1, 'ms': 1000, 's': 1000000}[unit]


def report(folder, names, routes, cases):
    def read(file):
        return [json.loads(line) for line in (ROOT / folder / (file+'.jsonl')).read_text().splitlines()]

    data = read('wrk')
    starts = read('startup')
    parity = read('parity')
    assert all(actual[:2] == case[3:5] for _, case, actual in parity)
    assert all([row[1] for row in parity if row[0] == name] ==
               [row[1] for row in parity if row[0] == names[0]] for name in names)
    assert Counter(row[0] for row in parity) == {name: cases for name in names}
    assert Counter(r['name'] for r in starts) == {name: 1 + 3*len(routes) for name in names}
    assert len(data) == len(names)*len(routes)*6
    assert all(r['connections'] == 64 and '-t4' in r['cmd'] and
               'Socket errors' not in r['raw'] and 'Non-2xx' not in r['raw'] for r in data)
    total = 0
    print('| Route | Server | req/s | Range | p50 µs | p90 µs | p99 µs | RSS MiB | First ms |')
    print('|---|---|---:|---:|---:|---:|---:|---:|---:|')
    comparisons = []
    values = []
    for i, label in enumerate(routes):
        rates = {}
        for name in names:
            group = [r for r in data if r['route'] == i and r['name'] == name]
            assert sorted((r['trial'],r['seconds']) for r in group) == [(j,s) for j in range(3) for s in (1,3)]
            measured = [r for r in group if r['seconds'] == 3]
            raw = [r['raw'] for r in measured]
            total += sum(int(re.search(r'(\d+) requests in',s)[1]) for s in raw)
            samples = [float(re.search(r'Requests/sec:\s+(\S+)',s)[1]) for s in raw]
            rates[name] = median(samples)
            rss = median(max(r['rss_kib']) for r in measured)/1024
            tails = ' | '.join(f'{median(latency(s,p) for s in raw):.0f}' for p in (50,90,99))
            first = median(r['ms'] for r in starts if r['name'] == name)
            print(f'| {label} | {name} | {rates[name]:,.0f} | {min(samples):,.0f}–{max(samples):,.0f} | '
                  f'{tails} | {rss:.2f} | {first:.2f} |')
        values.append(rates)
        if folder.endswith('counts'):
            for base, current in zip(names[::2],names[1::2]):
                comparisons.append(f'{current} / {base} {rates[current]/rates[base]:.3f}×')
        else:
            ratios = ', '.join(f'{rates[names[0]]/rates[n]:.3f}× vs {n}' for n in names[1:])
            comparisons.append(f'{label}, {names[0]} {ratios}')
    print(f'\n{total:,} measured requests, zero reported socket or HTTP errors.\n')
    for line in comparisons:
        print('- ' + line)
    print()
    return values


print('# HTTP benchmark results\n\n[Method and reproduction](README.md) · Medians of three trials. Higher req/s is better.\n')
print('## Application\n')
core = report('core', ['bloodline','before','plain','elysia'], ['Hello','ID','Create','Order'], 14)
print('## Static routes\n')
counts = report('counts', [f'{v}-{n}' for n in (10,100,1000,10000) for v in ('before','after')], ['/hot'], 1)
print('## Instrumentation\n')
telemetry = report('telemetry', ['bare','metrics','tracing'], ['Hello'], 1)

if (ROOT / 'initial').is_dir():
    print('## Earlier run during development\n')
    print('Shared machine load changed between and within rounds. These results show how much the comparison moved.\n')
    early = report('initial/core', list(core[0]), ['Hello','ID','Create','Order'], 14)
    report('initial/counts', list(counts[0]), ['/hot'], 1)
    print('### Sensitivity of the comparison\n')
    print('| Bloodline / before | Earlier | Repeat |')
    print('|---|---:|---:|')
    for label, a, b in zip(['Hello','ID','Create','Order'], early, core):
        print(f"| {label} | {a['bloodline']/a['before']:.3f}× | {b['bloodline']/b['before']:.3f}× |")
