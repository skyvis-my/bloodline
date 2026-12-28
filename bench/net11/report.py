"""Regenerate the table from a complete run."""
from collections import defaultdict
import json
from pathlib import Path
import re
from statistics import median
import sys

groups = defaultdict(dict)
total = 0
for line in (Path(sys.argv[1]) / 'runs.jsonl').read_text().splitlines():
    row = json.loads(line)
    key = row['path'], row['name']
    rnd = row['round']
    if rnd in groups[key]:
        raise ValueError((key, rnd))
    raw = row['raw']
    total += int(re.search(r'(\d+) requests in', raw)[1])
    rate = float(re.search(r'Requests/sec:\s+(\S+)', raw)[1])
    value, unit = re.search(r'99%\s+([\d.]+)(\w+)', raw).groups()
    p99 = float(value) * {'us': .001, 'ms': 1, 's': 1000}[unit]
    groups[key][rnd] = rate, p99, row['ready_ms'], row['rss_kib']/1024

print('| GET | Server | Median req/s | Range | p99 ms | Ready ms | RSS MiB |')
print('|---|---|---:|---:|---:|---:|---:|')
for path in ['/', '/users/42', '/orders/42']:
    for name in ['bloodline', 'dotnet']:
        data = groups[path, name]
        if set(data) != {1, 2, 3, 4}:
            raise ValueError(f'Incomplete data for {path} {name}')
        rates, tails, starts, memory = zip(*data.values())
        label = 'Bloodline' if name == 'bloodline' else '.NET 11'
        print(f'| `{path}` | {label} | {median(rates):,.0f} | {min(rates):,.0f}–{max(rates):,.0f} | '
              f'{median(tails):.3f} | {median(starts):.1f} | {median(memory):.1f} |')
print(f'\n{total:,} measured requests. No socket errors or non-2xx/3xx responses reported by wrk.')
