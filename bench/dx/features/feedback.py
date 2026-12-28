"""Time incremental check and focused in-process test feedback after each quantity maximum edit.

The measured application is bench/dx/features/bloodline.blood. It is installed into a generated
workspace under a private temp directory, exactly the five edits the peer benchmark uses (10 then
8, 12, 7, 11 and 9), one literal per source file. Every round times one `blood check api` and one
`blood test api`. Neither lane starts a listener: `blood test` reaches the edited app in-process
through http.call_req, so port 18487 stays closed and the fixture's main is compiled but never run.
Both lanes are scoped to the edited package, so unrelated work in the shared checkout cannot widen
the measured set, and `blood check api` runs first, so the test lane reuses its warm store.

JSONL rows and summary medians land in the output directory. Nothing is written to the repository.
"""
from pathlib import Path
import argparse
import hashlib
import json
import re
import socket
import statistics as stats
import subprocess as sp
import sys
import tempfile
import time

here = Path(__file__).resolve().parent
root = here.parents[2]
fixture = here / 'bloodline.blood'
host, port = '127.0.0.1', 18487
limits = [8, 12, 7, 11, 9]

parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
parser.add_argument('output', type=Path)
parser.add_argument('--rounds', type=int, default=5, choices=range(1, len(limits) + 1),
                    help='timed edits to run (1 is the isolated smoke)')
parser.add_argument('--source', type=Path,
                    help='Bloodline checkout to snapshot, for a dev tree that is mid-edit')
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True)
clock = time.perf_counter


def record(file, obj):
    with (out / file).open('a') as f:
        print(json.dumps(obj), file=f)


def probe(cmd):
    start = clock()
    r = sp.run(cmd, cwd=workspace, capture_output=True, text=True)
    elapsed = 1000 * (clock() - start)
    try:
        data = json.loads(r.stdout)
    except json.JSONDecodeError:
        raise RuntimeError(f'{cmd[1]} produced no json: {(r.stdout + r.stderr)[-1200:]}') from None
    if r.returncode or not data.get('ok'):
        notes = [str(x).splitlines()[0] for x in data.get('diagnostics', [])][:4]
        raise RuntimeError(f'{cmd[1]} refused after {elapsed:.0f} ms: '
                           + (': '.join(notes) or (r.stdout + r.stderr)[-800:]))
    return elapsed, data


def listening():
    with socket.socket() as s:
        s.settimeout(.2)
        return s.connect_ex((host, port)) == 0


def adapt(text):
    """Hoist the fixture's real route wiring into a package function the test can reach."""
    if re.search(r'^\s*(pub |priv )?fn application\(', text, re.M):
        return text
    lines = text.splitlines()
    start = [i for i, line in enumerate(lines) if line.startswith('pub fn main()')]
    if len(start) != 1:
        sys.exit(f'feedback: expected one pub fn main() in {fixture}')
    head, body = lines[:start[0]], lines[start[0] + 1:]
    cut = [i for i, line in enumerate(body) if line.lstrip().startswith('provide {')]
    if len(cut) != 1:
        sys.exit('feedback: expected one provide block in main()')
    wiring, serve = '\n'.join(body[:cut[0]]), '\n'.join(body[cut[0]:])
    composed = re.search(r'let (\w+) = bloodline\.guard\w*\([^;]*?, (\w+)\)', wiring)
    launch = re.search(r'serve_pair\((\d+), move \w+, (true|false)\)', serve) or \
        re.search(r'http\.serve\((\d+)\)', serve)
    docs = re.search(r',\s*(true|false)\)', serve)
    context = re.search(rf'fn {composed.group(2)}\(req: http\.Request\) -> Result<([^,]+),',
                        text) if composed else None
    if not (composed and launch and docs and context):
        sys.exit('feedback: fixture wiring changed; update adapt() to its current composition API')
    name, ctx, shown = composed.group(1), context.group(1), docs.group(1)
    app = '\n'.join(head).rstrip() + '\n\n'
    app += f"""priv fn application() -> bloodline.Pair<{ctx}> {{
{wiring}
    bloodline.pair(bloodline.health(), move {name}, {shown})
}}

{lines[start[0]]}
    provide {{ std.sys.Host, bloodline.Unconfigured, bloodline.ServePair(application()) }} {{
        http.serve({launch.group(1)})?
    }}
}}
"""
    if len(re.findall(r'\b10\b', app)) != 1:
        sys.exit('feedback: adapted application must keep one maximum quantity literal')
    return app


TEST = """namespace api

test "quantity boundary follows the edited maximum" {
    let maximum: u64 = 10
    provide { bloodline.Unconfigured, bloodline.ServePair(application()) } {
        let health = http.call_req(http.TestReq.get("/health"))
        assert health.status == 200
        assert health.body_text()? == "ready"
        let read = http.call_req(http.TestReq.get("/orders/42").header("x-demo-role", "member"))
        assert read.status == 200
        assert read.body_text()? == r#"{"id":42}"#
        assert http.call_req(http.TestReq.get("/orders/43").header("x-demo-role", "member")).status == 404
        let guest = http.call_req(http.TestReq.post("/orders").header("x-demo-role", "guest")
            .body_json("{"))
        assert guest.status == 403
        assert guest.body_text()? == r#"{"error":"denied"}"#
        assert guest.header("Cache-Control") == .Some("no-store")
        assert guest.header("X-Content-Type-Options") == .Some("nosniff")
        for n in [1u64, maximum - 1, maximum, maximum + 1, 0] {
            let body = "{\\"quantity\\":${n}}"
            let hit = http.call_req(http.TestReq.post("/orders").header("x-demo-role", "member")
                .body_json(body))
            if n >= 1 && n <= maximum {
                assert hit.status == 201
                assert hit.body_text()? == body
            } else {
                assert hit.status == 422
                assert hit.body_text()? == r#"{"error":"invalid"}"#
            }
        }
        let text = http.call_req(http.TestReq.post("/orders").header("x-demo-role", "member")
            .body_json(r#"{"quantity":"1"}"#))
        assert text.status == 422
        assert text.body_text()? == r#"{"error":"invalid"}"#
        let missing = http.call_req(http.TestReq.post("/orders").header("x-demo-role", "member")
            .body_json("{}"))
        assert missing.status == 422
    }
}
"""
asserts = len(re.findall(r'^\s+assert\b', TEST, re.M))


def edit(app_template, limit):
    """Replace the single maximum quantity literal in the application and its focused test."""
    written = {}
    for target, template in (('api/main.blood', app_template), ('api/tests.blood', TEST)):
        text, hits = re.subn(r'\b10\b', str(limit), template)
        if hits != 1:
            sys.exit(f'feedback: expected one maximum quantity literal in {target}, found {hits}')
        written[target] = text
    start = clock()
    for target, text in written.items():
        (workspace / target).write_text(text)
    return 1000 * (clock() - start), written


for cmd in ['uname -sm', 'sw_vers -productVersion', 'sysctl machdep.cpu.brand_string hw.ncpu hw.memsize',
            'blood --version', 'date -u']:
    record('env.jsonl', [cmd, sp.getoutput(cmd)])
record('env.jsonl', ['python', sys.version])
template = fixture.read_text()
record('env.jsonl', ['fixture', [str(fixture), len(template.splitlines()), len(template.encode()),
                                 hashlib.sha256(template.encode()).hexdigest()[:12]]])
record('env.jsonl', ['snapshot', str(args.source.resolve() if args.source else root)])
if listening():
    sys.exit(f'feedback: a listener already holds {host}:{port}')
if len(re.findall(r'\b10\b', template)) != 1:
    sys.exit('feedback: the fixture must hold exactly one maximum quantity literal')
app_template = adapt(template)

with tempfile.TemporaryDirectory(dir=here.parent) as tmp:
    generate = [sys.executable, root / 'skills/bloodline/scripts/new.py', Path(tmp) / 'workspace']
    if args.source:
        generate += ['--source', str(args.source.resolve())]
    made = sp.run(generate, capture_output=True, text=True)
    if made.returncode:
        sys.exit(f'feedback: workspace generation failed: {(made.stdout + made.stderr)[-600:]}')
    workspace = Path(tmp) / 'workspace'
    api = workspace / 'api'
    kept = {src.name for src in api.glob('*.blood')} - {'package.blood'}
    if 'package.blood' not in {src.name for src in api.glob('*.blood')} or not kept:
        sys.exit(f'feedback: the starter api must keep package.blood and drop examples, kept {sorted(kept)}')
    for name in kept:
        (api / name).unlink()
    fetch = sp.run(['blood', 'pkg', 'fetch'], cwd=workspace, capture_output=True, text=True)
    if fetch.returncode:
        sys.exit(f'feedback: dependency fetch failed: {(fetch.stdout + fetch.stderr)[-600:]}')

    rows = []
    trials = [(10, False)] + [(limit, True) for limit in limits[:args.rounds]]
    for trial, (limit, timed) in enumerate(trials, -1):
        edit_ms, written = edit(app_template, limit)
        check_ms, check = probe(['blood', 'check', 'api', '--json'])
        test_ms, test = probe(['blood', 'test', 'api', '--json'])
        if (test['picked'], test['executed'], test['passed']) != (1, 1, 1):
            raise RuntimeError(f'in-process boundary suite did not run once: {test}')
        row = dict(name='bloodline', trial=trial, limit=limit, timed=timed,
                   edit_ms=edit_ms, check_ms=check_ms, test_ms=test_ms,
                   incremental=dict(cold=check['cold'], rechecked=check['rechecked'],
                                    defs=check['defs'], rebuilds=check['rebuilds'],
                                    seal_hit=check['seal_hit'], peak_rss_bytes=check['peak_rss_bytes']),
                   suite=dict(picked=test['picked'], executed=test['executed'],
                              passed=test['passed'], failed=test['failed'],
                              cached=test['cached'], refused=test['refused']),
                   assert_sites=asserts,
                   lines={t: sum(bool(x.strip()) for x in s.splitlines()) for t, s in written.items()},
                   size={t: len(s.encode()) for t, s in written.items()})
        record('feedback.jsonl', row)
        rows.append(row)
        print(trial, limit, f'check {check_ms:.1f} ms  test {test_ms:.1f} ms', flush=True)

    if listening():
        sys.exit('feedback: a listener appeared on the fixture port during in-process testing')
    timed = [r for r in rows if r['timed']]
    median = lambda field: stats.median(r[field] for r in timed)
    summary = dict(limits=[r['limit'] for r in timed], order='incremental check before focused test',
                   listeners=False, workspace='generated temp directory',
                   baseline=dict(trial=rows[0]['trial'], limit=rows[0]['limit'],
                                 check_ms=rows[0]['check_ms'], test_ms=rows[0]['test_ms']),
                   medians=dict(edit_ms=median('edit_ms'), check_ms=median('check_ms'),
                                test_ms=median('test_ms')),
                   ranges={f: [min(r[f] for r in timed), max(r[f] for r in timed)]
                           for f in ('check_ms', 'test_ms')},
                   rechecked=[r['incremental']['rechecked'] for r in timed],
                   cold=[r['incremental']['cold'] for r in timed],
                   assert_sites=asserts, files=sorted(timed[0]['lines']))
    if any(r['incremental']['cold'] for r in timed):
        raise RuntimeError('a timed lane reported a cold store')
    summary['check_share_of_test_ms'] = round(summary['medians']['check_ms'] / summary['medians']['test_ms'], 4)
    (out / 'summary.json').write_text(json.dumps(summary, indent=1) + '\n')
    print(f"median per edit: write {summary['medians']['edit_ms']:.2f} ms, "
          f"check {summary['medians']['check_ms']:.1f} ms, "
          f"test {summary['medians']['test_ms']:.1f} ms over {len(timed)} round(s) "
          f"with {asserts} boundary assertion sites")
