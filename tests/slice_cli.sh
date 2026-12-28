#!/bin/sh
# Exercise the CLI, generated sources, manifests and server inventory together.
set -eu
cd "$(dirname "$0")/.."
cli="$PWD/bloodline-cli"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$cli" new "$tmp/app"
cd "$tmp/app"
"$cli" add slice finance/invoices
"$cli" add command finance/invoices approve
"$cli" inspect finance/invoices > "$tmp/named.json"
"$cli" inspect > "$tmp/all.json"
"$cli" routes finance/invoices > "$tmp/table"
blood pkg fetch
"$cli" test finance/invoices
"$cli" openapi > "$tmp/spec.json"
python3 - "$tmp" <<'PY'
from pathlib import Path
import json,sys
root = Path(sys.argv[1])
record = json.loads(Path('.bloodline/slices/finance/invoices.json').read_text())
paths = json.loads((root/'spec.json').read_text())['paths']
assert 'approve' in record['commands']
assert len(record['routes']) >= 2
for name in ('named.json', 'all.json'):
    assert 'finance/invoices' in json.dumps(json.loads((root/name).read_text()))
for route in record['routes']:
    path = route['path']
    assert path in (root/'table').read_text()
    assert paths[path][route['method'].lower()]['x-bloodline-guarded'] is True
assert any(r['path'].endswith('/approve') for r in record['routes'])
print('Verified generated slice registration, command, manifest and access policy')
PY
