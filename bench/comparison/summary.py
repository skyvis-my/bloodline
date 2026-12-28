"""Validate the complete five-round grid and format the same columns as Blust."""
import csv
from pathlib import Path
from statistics import median

folder = Path(__file__).resolve().parent
with (folder/'runs.tsv').open() as src:
    rows = list(csv.DictReader(src, delimiter='\t'))
names = ['Bloodline','Blust','Axum','Gin','Fastify','Hono','Express','FastAPI']
if len(rows)!=80 or any(int(row['failed']) or int(row['non2xx']) for row in rows):
    raise ValueError('Missing measurements or unsuccessful responses')
def value(name,route,key):
    group = [r for r in rows if r['server']==name and r['route']==route]
    if sorted(int(r['round']) for r in group)!=[1,2,3,4,5]:
        raise ValueError((name,route,'missing or duplicated round'))
    return median(float(r[key]) for r in group)

print('| Framework | Language | Plaintext req/s | JSON req/s | JSON p99 ms | RSS MiB | First response ms |')
print('|---|---|---:|---:|---:|---:|---:|')
for name in sorted(names,key=lambda n:value(n,'json','rps'),reverse=True):
    lang = next(r['lang'] for r in rows if r['server']==name)
    plain = value(name,'plaintext','rps')
    rate,p99,rss,ready = [value(name,'json',key) for key in ['rps','p99','rss_mib','startup_ms']]
    print(f'| {name} | {lang} | {plain:,.0f} | {rate:,.0f} | {p99:.2f} | {rss:.1f} | {ready:.0f} |')
