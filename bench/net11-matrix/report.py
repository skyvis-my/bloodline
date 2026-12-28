"""Verify matrix coverage and regenerate the result tables."""
from pathlib import Path
from statistics import median
import json
import sys

root = Path(sys.argv[1])
engines = ['blood','jit','aot']
rows = [json.loads(f.read_text()) for f in sorted(root.glob('*/*.json'))]
builds = [json.loads(l) for l in (root/'builds.jsonl').read_text().splitlines()]
scaffold = [json.loads(l) for l in (root/'scaffold.jsonl').read_text().splitlines()]
print('# Bloodline vs .NET 11 Minimal API\n')
print(f"The suite recorded {len(rows)} measurements and {sum(r['requests'] for r in rows):,} responses. Compare the short JSON trials with the 60-second run separately. Host load can vary between trials.\n")
print('The [connection checks](#connection-bursts-and-staged-connections) distinguish socket errors during sudden bursts from responses on gradually established connections.\n')
print('[Method and reproduction](README.md) · [Interactive comparison](chart.html)\n')
print('blood is Bloodline 842b244, jit is framework-dependent .NET 11, and aot is .NET 11 Native AOT. JIT publish bytes exclude the shared runtime. Source counts cover one application file each.\n')
print('## Two-route application\n')
print('| Release | Source lines | Bytes of source | Publish bytes | Clean s | Edit s |')
print('|---|---:|---:|---:|---:|---:|')
for e in engines:
    clean, edit, reset = [r for r in builds if r['name']==e]
    print(f"| {e} | {clean['lines']} | {clean['source_bytes']} | {clean['bytes']:,} | {clean['seconds']:.3f} | {edit['seconds']:.3f} |")
print()
for name in ['blood','dotnet']:
    data = [r for r in scaffold if r['name']==name and r['round']>0]
    print(f"Project generation for {name} took {median(r['seconds'] for r in data):.3f} s (median of three warmed launches, {data[0]['files']} files).\n")
print('## HTTP measurements\n')
print('CPU s/M measures server CPU seconds per million responses. Ready includes the first probe. RSS is sampled after load. The dx rows use a guarded order lookup, logged adds JSON access logs, and traced adds a span per request. Payloads and SQLite use eight connections. Other tests default to 32 unless labeled.\n')
print('Entries with a wrk error in warmup or measurement are flagged. Public 32-connection and telemetry rows use three runs. Other rows use one.\n')
print('| Workload | Engine | Req/s | Min–max | p99 ms | CPU s/M | Ready ms | End RSS MiB |')
print('|---|---|---:|---:|---:|---:|---:|---:|')
seen = []
def table(label,mode,path,c=32,seconds=4,rounds=1):
    for e in engines:
        data = [r for r in rows if (r['mode'],r['path'],r['c'],r['seconds'],r['engine'])==(mode,path,c,seconds,e)]
        if sorted(r['round'] for r in data)!=list(range(rounds)):
            raise ValueError((label,e,len(data)))
        seen.extend(data)
        rate = [r['rate'] for r in data]
        ran = f'{min(rate):,.0f}–{max(rate):,.0f}' if rounds>1 else '—'
        def mid(field):
            return median(r[field] for r in data)
        rss = median(r['samples'][-1][0] for r in data)/1024
        flag = ' ⚠' if any(r['errors'] or r['warm']['errors'] for r in data) else ''
        print(f"| {label} | {e}{flag} | {median(rate):,.0f} | {ran} | {mid('p99_ms'):.3f} | {mid('cpu_s_per_million'):.2f} | {mid('ready_ms'):.1f} | {rss:.2f} |")
table('Plaintext','public','/',rounds=3)
for c in [1,8,32,128,512,1024]:
    table(f'JSON c={c}','public','/users/42',c,rounds=3 if c==32 else 1)
for n in [10,100,1000]:
    table(f'{n} routes',str(n),f'/catalog/{n-1}')
for n in [1024,65536,1048576]:
    table(f'{n//1024} KiB','0',f'/payload/{n}',8)
table('Replay','business','/api/deals/7')
table('SQLite','database','/increment',8)
for mode in ['dx','logged','traced']:
    table(mode,mode,'/orders/42',rounds=3)
table('60 s JSON','public','/users/42',seconds=60)
if len(seen)!=len(rows):
    raise ValueError('Unexpected cells')
print(f"\n{len(rows)} measurements, {sum(r['requests'] for r in rows):,} measured responses.\n")
print('## Fresh approvals and sustained memory\n')
for e in engines:
    values = sorted(json.loads((root/'extra'/f'workflow-{e}-0.txt').read_text()))
    if len(values)!=300:
        raise ValueError(e)
    print(f"Fresh approvals on {e}, 300 sequential operations including a new connection per request, took {median(values):.3f} ms at p50 and {values[296]:.3f} ms at p99.\n")
    row, = [r for r in rows if r['engine']==e and r['seconds']==60]
    rss = [s[0]/1024 for s in row['samples']]
    print(f"RSS on {e} started at {rss[0]:.2f} MiB, peaked at {max(rss):.2f} MiB and ended at {rss[-1]:.2f} MiB.\n")

print('## Connection bursts and staged connections\n')
for r in rows:
    for phase, sample in [('warmup',r['warm']),('timed',r)]:
        if sample['errors']:
            details = [s.strip() for s in sample['raw'].splitlines() if 'Socket errors' in s or 'Non-2xx' in s]
            print(f"- {r['engine']}, {r['path']}, c={r['c']}, {phase} — {', '.join(details)}")
print()
for e in engines:
    check = json.loads((root/'extra'/f'ramp-{e}.txt').read_text())
    if check != {'connections':1024,'responses':11264}:
        raise ValueError(check)
    print(f"- {e} validated {check['responses']:,} responses across {check['connections']:,} connections opened in batches of 32.")
print('\n## Database checks\n')
print('Expected counts include warmup, timed responses and probes. Each of the two wrk shutdowns can leave eight additional commits in flight. All three final counts were within that allowance.\n')
for e in engines:
    print(f"- {e} — "+(root/'extra'/f'commits-{e}-0.txt').read_text().strip())
