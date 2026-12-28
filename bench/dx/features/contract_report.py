"""Validate an eleven-app run and summarize the four policy observations."""
import json
from pathlib import Path
import sys

folder = Path(sys.argv[1] if len(sys.argv)>1 else 'contracts-run')
rows = [json.loads(line) for line in (folder/'contracts.jsonl').read_text().splitlines()]
apps = ['bloodline','elysia','express','fastify','hono','koa','django','fastapi','flask','litestar','starlette']
probes = ['wrong media','missing media','wrong method','unknown route']
cases = [r['case'] for r in rows if r['name']=='bloodline']
if len(rows)!=187 or len(set(cases))!=17 or cases[-4:]!=probes:
    raise ValueError('Expected 17 distinct cases across 11 apps')
print('| Fixture | text/plain | No Content-Type | DELETE on GET path | Unknown path |')
print('|---|---:|---:|---:|---:|')
for app in apps:
    group = [r for r in rows if r['name']==app]
    if [r['case'] for r in group]!=cases:
        raise ValueError(f'Incomplete or inconsistent cases for {app}')
    for r in group:
        required = app=='bloodline' or r['case'] not in probes
        if required!=r['required'] or (required and not r['matches']):
            raise ValueError(r)
    print('| '+app+' | '+' | '.join(str(r['status']) for r in group[-4:])+' |')
