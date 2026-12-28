"""Recompute the checked-in reports without starting any servers."""
import json
from pathlib import Path
from statistics import median
import subprocess
import sys

if not __debug__:
    sys.exit("Run without -O to enable all validation")
here = Path(__file__).resolve().parent
bench = here.parent


def rows(name):
    return [json.loads(line) for line in (here / (name + '.jsonl')).read_text().splitlines()]


def report(script, name, *folders):
    output = subprocess.check_output([sys.executable, bench / script,
                                      *(here / folder for folder in folders)], text=True)
    if output.strip() != (here / (name + '.md')).read_text().strip():
        sys.exit(f"Stale report for {name}")
    print(name, 'verified')


report('summarize.py', 'core', 'core')
for suite in ('scale', 'payload'):
    report('experiments.py', suite, suite)
report('summarize.py', 'initial/core', 'initial/core')
report('dx/report.py', 'guarded', 'guarded', 'micro', 'quick')
report('dx/features/report.py', 'edit', 'edit')
report('dx/chains/report.py', 'chains', 'chains', 'edits')
report('dx/uploads/report.py', 'uploads', 'uploads', 'nesting')
table = subprocess.check_output([sys.executable, bench / 'comparison/summary.py'], text=True)
assert table.strip() in (bench / 'comparison/README.md').read_text()

clients = rows('concurrent/clients')
assert sorted((r['trial'], r['index']) for r in clients) == [
    (trial, i) for trial in range(3) for i in range(16)]
assert all(r['ok'] and r['status'] == 200 and r['part_bytes'] == 104857600
           and r['body'] == '104857600' for r in clients)
checks = rows('concurrent/checks')
for kind in ('oversized', 'interrupt', 'after-interrupt', 'overlap', 'after-overlap-probe'):
    assert [r['ok'] for r in checks if r['kind'] == kind] == [True], kind
assert [r['ok'] for r in checks if r['kind'] == 'after-wave'] == [True] * 3

edits = [r for r in rows('feedback/feedback') if r['timed']]
summary = json.loads((here / 'feedback/summary.json').read_text())
assert [r['limit'] for r in edits] == [8, 12, 7, 11, 9]
assert all(not r['incremental']['cold'] and r['suite']['executed'] == r['suite']['passed'] == 1
           for r in edits)
for field in ('check_ms', 'test_ms', 'edit_ms'):
    assert median(r[field] for r in edits) == summary['medians'][field]
print('Comparison, concurrent uploads and focused feedback verified')
