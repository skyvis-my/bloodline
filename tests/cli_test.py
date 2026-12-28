"""Check the root bloodline-cli wrapper against recorded fakes, so no compiler or load run happens.

Run: python3 -B tests/cli_test.py
"""
import json
import os
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
from pathlib import Path

CLI = Path(__file__).resolve().parents[1] / 'bloodline-cli'
SCRIPTS = 'skills/bloodline/scripts'
RECORDER = '''#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
with Path(os.environ['TRACE']).open('a') as handle:
    handle.write(json.dumps({'name': os.path.basename(sys.argv[0]), 'argv': sys.argv[1:],
                             'cwd': os.getcwd()}) + '\\n')
if os.environ.get('FAKE_OUT'):
    print(os.environ['FAKE_OUT'])
sys.exit(int(os.environ.get('FAKE_RC', '0')))
'''


class Skip(Exception):
    pass


def write(path, text, exe=False):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(0o755 if exe else 0o644)


def fixture(root, kind):
    """A fake checkout or generated workspace holding every file the wrapper looks for."""
    app = 'sample' if kind == 'repository' else 'api'
    port = 18481 if kind == 'repository' else 18486
    members = '"bloodline", "sample", "plain"' if kind == 'repository' else '"bloodline", "api"'
    write(root / 'workspace.blood', 'Workspace {\n    toolchain: "0.0.25"\n    members: [%s]\n}\n' % members)
    write(root / 'package.lock', 'Lock {\n  deps: [\n    LockedDep {\n      name: "http"\n    }\n  ]\n}\n')
    write(root / 'bloodline' / 'package.blood', 'Package { name: "bloodline" }\n')
    write(root / 'bloodline' / 'main.blood', 'namespace bloodline\n')
    for name in ['main', 'inventory', 'contract']:
        write(root / app / f'{name}.blood', f'namespace {app}\n')
    write(root / app / 'package.blood', f'Package {{ name: "{app}" entry: "{app}.main" }}\n')
    write(root / app / 'main.blood', f'namespace {app}\npub fn main() {{ http.serve({port})? }}\n')
    for name in ['new', 'dev', 'add', 'slice', 'inspect_slices', 'addons']:
        write(root / SCRIPTS / f'{name}.py', RECORDER, exe=True)
    if kind == 'repository':
        write(root / 'plain' / 'package.blood', 'Package { name: "plain" }\n')
        for name in ['build.sh', 'run.py', 'summarize.py']:
            write(root / 'bench' / name, RECORDER, exe=True)
        write(root / 'bench/elysia/node_modules/elysia/package.json', '{"version": "2.0.0-rc.13"}\n')
        write(root / 'tests' / 'verify.sh', RECORDER, exe=True)
        for name in ['bloodline', 'plain', 'bloodline-scale', 'plain-scale', 'allocations', 'payload']:
            write(root / 'bin' / name, RECORDER, exe=True)
    return root


def setup(root, kind='repository', tools=('bun', 'wrk')):
    """Copy the CLI into a fake checkout, then point PATH and the call log at throwaway files."""
    home = Path(tempfile.mkdtemp(dir=str(root))).resolve()
    checkout = home / kind
    checkout.mkdir(parents=True)
    shutil.copyfile(CLI, checkout / 'bloodline-cli')
    (checkout / 'bloodline-cli').chmod(0o755)
    fixture(checkout, kind)
    for name in ['blood'] + list(tools):
        write(home / 'bin' / name, RECORDER, exe=True)
    env = dict(os.environ)
    env['PATH'] = os.pathsep.join([str(home / 'bin'), '/usr/bin', '/bin'])
    env['TRACE'] = str(home / 'calls.jsonl')
    env['FAKE_OUT'] = 'blood 0.0.25 (store vintage #fake)'
    env['FAKE_RC'] = '0'
    return checkout, home, env


def call(binary, args, cwd, env, expect=0):
    done = subprocess.run([str(binary)] + list(args), cwd=str(cwd), env=env,
                          capture_output=True, text=True)
    assert done.returncode == expect, (list(args), done.returncode, done.stdout, done.stderr)
    return done


def logged(home):
    if not (home / 'calls.jsonl').is_file():
        return []
    return [json.loads(line) for line in (home / 'calls.jsonl').read_text().splitlines()]


def plans(done):
    """Rebuild each argv list that --dry-run printed."""
    rows = []
    for line in done.stdout.splitlines():
        assert line.startswith('+ '), line
        rows.append(shlex.split(line[2:].split('    # in ')[0]))
    return rows


def taken(*ports):
    return [p for p in ports if socket.socket().connect_ex(('127.0.0.1', p)) == 0]


def test_launcher_is_executable(home):
    assert CLI.stat().st_mode & 0o111, 'bloodline-cli is not executable'
    assert CLI.read_text().startswith('#!/usr/bin/env python3'), 'missing python shebang'
    checkout, _, env = setup(home)
    call(CLI, ['--help'], home, env)
    call(checkout / 'bloodline-cli', [], home, env, expect=2)


def test_help_lists_every_verb(home):
    text = call(CLI, ['--help'], home, dict(os.environ)).stdout
    for verb in ['new', 'dev', 'add', 'doctor', 'routes', 'test', 'openapi', 'bench', 'inspect', 'addons']:
        assert verb in text, verb


def test_repository_entry_points(home):
    checkout, home, env = setup(home)
    for verb, entry in [('routes', 'sample.inventory.main'), ('openapi', 'sample.contract.main')]:
        done = call(checkout / 'bloodline-cli', [verb], checkout, env)
        rows = logged(home)
        assert len(rows) == 1, rows
        assert Path(rows[0]['argv'][0]).name != 'git'
        assert rows[0]['name'] == 'blood' and rows[0]['argv'] == ['run', entry], rows
        assert rows[0]['cwd'] == str(checkout), rows
        (home / 'calls.jsonl').unlink()


def test_starter_entry_points(home):
    checkout, home, env = setup(home, 'starter')
    for verb, entry in [('routes', 'api.inventory.main'), ('openapi', 'api.contract.main')]:
        call(checkout / 'bloodline-cli', [verb], checkout, env)
        assert [row['argv'] for row in logged(home)] == [['run', entry]]
        (home / 'calls.jsonl').unlink()
    nested = checkout / 'api' / 'deep'
    nested.mkdir(parents=True)
    call(checkout / 'bloodline-cli', ['test'], nested, env)
    assert logged(home)[0]['cwd'] == str(checkout), 'the walk up to workspace.blood did not happen'


def test_dry_run_runs_nothing(home):
    checkout, home, env = setup(home)
    done = call(checkout / 'bloodline-cli', ['--dry-run', 'routes'], checkout, env)
    argv = plans(done)
    assert len(argv) == 1 and argv[0][1:] == ['run', 'sample.inventory.main'], argv
    assert Path(argv[0][0]).name == 'blood', argv
    assert logged(home) == [] and done.stderr == ''


def test_test_filters_and_forwarding(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    call(cli, ['test'], checkout, env)
    call(cli, ['test', 'guard', 'route'], checkout, env)
    call(cli, ['test', 'typed', '--', '--release'], checkout, env)
    call(cli, ['routes', '--dev'], checkout, env)
    assert [row['argv'] for row in logged(home)] == [
        ['test'],
        ['test', '-k', 'guard', '-k', 'route'],
        ['test', '-k', 'typed', '--release'],
        ['run', '--dev', 'sample.inventory.main']]


def test_arguments_reach_the_child_untouched(home):
    checkout, home, env = setup(home)
    tricky = ['x; touch pwn', '$(touch pwn2)', '`touch pwn3`', 'a b', '*', '../..', 'ñé"\\', '-k=--help']
    call(checkout / 'bloodline-cli', ['test', '--'] + tricky, checkout, env)
    assert logged(home)[0]['argv'] == ['test'] + tricky, logged(home)
    assert [p.name for p in checkout.rglob('pwn*')] == []
    assert list(home.glob('pwn*')) == [] and list(Path.cwd().glob('pwn*')) == []


def test_child_failure_is_reported(home):
    checkout, home, env = setup(home)
    call(checkout / 'bloodline-cli', ['routes'], checkout, dict(env, FAKE_RC='7'), expect=7)
    assert len(logged(home)) == 1
    call(checkout / 'bloodline-cli', ['openapi'], checkout, env)
    assert len(logged(home)) == 2


def test_add_matches_the_script_arguments(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    call(cli, ['add', 'feature', 'notes'], checkout, env)
    call(cli, ['add', 'route', 'projects', 'create'], checkout, env)
    call(cli, ['add', 'feature', 'notes', '--root', str(checkout)], checkout, env)
    rows = logged(home)
    assert [row['argv'] for row in rows] == [['feature', 'notes'], ['route', 'projects', 'create'],
                                             ['--root', str(checkout), 'feature', 'notes']], rows
    assert [row['name'] for row in rows] == ['add.py'] * 3
    assert all(row['cwd'] == str(checkout) for row in rows), rows
    for bad in [['add', 'route', 'projects'], ['add', 'feature'], ['add', 'feature', 'a', 'b'], ['add', 'model']]:
        call(cli, bad, checkout, env, expect=2)


def test_slice_verbs_call_the_helpers(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    env = dict(env, FAKE_OUT='invoices-approve')
    call(cli, ['add', 'slice', 'finance/invoices', '--root', str(checkout)], checkout, env)
    call(cli, ['add', 'command', 'finance/invoices', 'approve'], checkout, env)
    rows = logged(home)
    assert [row['name'] for row in rows] == ['slice.py'] * 2, rows
    assert [row['argv'] for row in rows] == [['--root', str(checkout), 'slice', 'finance/invoices'],
                                             ['--root', str(checkout), 'command', 'finance/invoices', 'approve']], rows
    assert all(row['cwd'] == str(checkout) for row in rows), rows
    (home / 'calls.jsonl').unlink()
    done = call(cli, ['inspect'], checkout, dict(env, FAKE_OUT='{"slices": []}'))
    assert done.stdout.strip() == '{"slices": []}', done.stdout
    assert logged(home)[0]['argv'] == ['--root', str(checkout)], logged(home)
    call(cli, ['routes', 'finance/invoices', '--', '--json'], checkout, env)
    assert logged(home)[-1]['argv'] == ['--root', str(checkout), '--json', 'finance/invoices', '--routes'], logged(home)
    call(cli, ['test', 'finance/invoices'], checkout, env)
    rows = logged(home)[-2:]
    assert [row['name'] for row in rows] == ['inspect_slices.py', 'blood'], rows
    assert rows[0]['argv'] == ['--root', str(checkout), 'finance/invoices', '--filter'], rows
    assert rows[1]['argv'] == ['test', '-k', 'invoices-approve'], rows
    (home / 'calls.jsonl').unlink()
    dry = plans(call(cli, ['--dry-run', 'test', 'finance/invoices'], checkout, env))
    assert Path(dry[0][0]).name.startswith('python') and Path(dry[0][1]).name == 'inspect_slices.py', dry
    assert dry[0][2:] == ['--root', str(checkout), 'finance/invoices', '--filter'], dry
    assert Path(dry[1][0]).name == 'blood' and dry[1][1:] == ['test', '-k', 'invoices-approve'], dry
    assert [row['name'] for row in logged(home)] == ['inspect_slices.py'], 'dry-run ran the compiler'


def test_slice_verbs_stop_on_bad_input(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    for bad in [['add', 'slice'], ['add', 'slice', 'a', 'b'], ['add', 'slice', 'finance'],
                ['add', 'command', 'finance/invoices'], ['add', 'command', 'finance/invoices', 'a', 'b'],
                ['inspect', 'finance'], ['routes', '../invoices'], ['test', 'finance/invoices', 'extra']]:
        assert 'finance/invoices' in call(cli, bad, checkout, env, expect=2).stderr, bad
    (checkout / SCRIPTS / 'slice.py').unlink()
    assert 'slice.py is not present yet' in call(cli, ['add', 'slice', 'finance/invoices'], checkout, env,
                                                 expect=3).stderr
    (checkout / SCRIPTS / 'inspect_slices.py').unlink()
    for verb in [['inspect'], ['routes', 'finance/invoices'], ['test', 'finance/invoices']]:
        done = call(cli, verb, checkout, env, expect=3)
        assert 'inspect_slices.py is not present yet' in done.stderr, (verb, done.stderr)
    write(checkout / SCRIPTS / 'inspect_slices.py', RECORDER, exe=True)
    assert 'failed for `bloodline-cli test`' in call(cli, ['test', 'finance/invoices'], checkout,
                                                     dict(env, FAKE_RC='4'), expect=3).stderr
    assert 'no test substring' in call(cli, ['test', 'finance/invoices'], checkout, dict(env, FAKE_OUT=''),
                                       expect=3).stderr
    assert [row['name'] for row in logged(home)] == ['inspect_slices.py'] * 2, 'a blocked command ran the compiler'


def test_dev_runs_in_the_workspace(home):
    checkout, home, env = setup(home)
    call(checkout / 'bloodline-cli', ['dev', 'api', '--once'], checkout, env)
    row = logged(home)[0]
    assert row['name'] == 'dev.py' and row['argv'] == ['api', '--once'], row
    assert row['cwd'] == str(checkout), row


def test_missing_prerequisites_stop_before_running(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    (checkout / SCRIPTS / 'dev.py').unlink()
    done = call(cli, ['dev'], checkout, env, expect=3)
    assert 'dev.py is not present yet' in done.stderr and done.stderr.rstrip().endswith('dev.py.'), done.stderr
    (checkout / 'sample' / 'contract.blood').unlink()
    assert 'sample/contract.blood is missing' in call(cli, ['openapi'], checkout, env, expect=3).stderr
    (checkout / 'sample' / 'inventory.blood').unlink()
    assert 'no entry point' in call(cli, ['routes'], checkout, env, expect=3).stderr
    assert logged(home) == [], 'a blocked command still ran something'


def test_outside_a_workspace(home):
    checkout, home, env = setup(home)
    stray = home / 'stray'
    stray.mkdir()
    done = call(checkout / 'bloodline-cli', ['routes'], stray, env, expect=3)
    assert 'No workspace.blood above' in done.stderr and logged(home) == []
    # new is the one verb that works anywhere, and it keeps the caller's directory.
    done = call(checkout / 'bloodline-cli', ['--dry-run', 'new', '../api', '--source', str(checkout)], stray, env)
    assert plans(done)[0][-3:] == ['../api', '--source', str(checkout)], done.stdout
    assert '    # in ' + str(stray) in done.stdout, done.stdout


def test_bench_plans(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    single = plans(call(cli, ['--dry-run', 'bench', '--check'], checkout, env))
    assert len(single) == 1, single
    assert Path(single[0][1]).name == 'run.py' and single[0][1].endswith('bench/run.py'), single
    assert single[0][2].startswith('bench/local/'), single
    assert single[0][3:] == ['--check'], single
    assert logged(home) == []
    stacked = plans(call(cli, ['--dry-run', 'bench', '--build', '--summary', '--scale',
                               '--out', 'bench/local/manual'], checkout, env))
    assert [Path(row[1]).name for row in stacked] == ['build.sh', 'run.py', 'summarize.py'], stacked
    assert all(row[2] == 'bench/local/manual' for row in stacked[1:]), stacked
    assert stacked[1][3:] == ['--scale'], stacked


def test_bench_guards(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    (checkout / 'bench/local/used').mkdir(parents=True)
    assert 'already exists' in call(cli, ['bench', '--out', 'bench/local/used'], checkout, env, expect=3).stderr
    assert 'one experiment' in call(cli, ['--dry-run', 'bench', '--payload', '--scale'], checkout, env,
                                    expect=2).stderr
    assert '--summary needs a load run' in call(cli, ['--dry-run', 'bench', '--summary', '--check'],
                                                checkout, env, expect=2).stderr
    for name in ['bloodline', 'plain']:
        (checkout / 'bin' / name).unlink()
    done = call(cli, ['bench'], checkout, env, expect=3)
    assert 'bin/bloodline is not built' in done.stderr and '--build' in done.stderr, done.stderr
    assert logged(home) == []
    bare = dict(env, PATH='/usr/bin:/bin')
    done = call(cli, ['bench'], checkout, bare, expect=3)
    assert 'bun is not on PATH' in done.stderr and 'wrk is not on PATH' in done.stderr, done.stderr
    listener = socket.socket()
    listener.bind(('127.0.0.1', 18482))
    listener.listen()
    try:
        assert 'port 18482 is busy' in call(cli, ['bench'], checkout, env, expect=3).stderr
    finally:
        listener.close()
    starter, _, stenv = setup(home, 'starter')
    assert 'generated workspace' in call(starter / 'bloodline-cli', ['bench'], starter, stenv, expect=3).stderr


def test_bench_runs_the_harness(home):
    checkout, home, env = setup(home)
    if taken(18481):
        raise Skip('loopback 18481 is already taken')
    call(checkout / 'bloodline-cli', ['bench', '--payload'], checkout, env)
    row = logged(home)[0]
    assert row['name'] == 'run.py' and row['cwd'] == str(checkout), row
    assert len(row['argv']) == 2 and row['argv'][1] == '--payload', row
    assert row['argv'][0].startswith('bench/local/'), row


def test_doctor_reads_the_workspace(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    # Use an ephemeral fixture port so a running benchmark does not affect this check.
    with socket.socket() as sock:
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
    write(checkout / 'sample/main.blood', f'namespace sample\npub fn main() {{ http.serve({port})? }}\n')
    done = call(cli, ['doctor'], checkout, env)
    assert 'repository · sample' in done.stdout and done.stdout.rstrip().endswith('0 fail'), done.stdout
    assert 'WARN' not in done.stdout and 'FAIL' not in done.stdout, done.stdout
    starter, _, stenv = setup(home, 'starter')
    done = call(starter / 'bloodline-cli', ['doctor'], starter, stenv)
    assert 'starter · api' in done.stdout and '18486' in done.stdout, done.stdout
    (starter / SCRIPTS / 'add.py').unlink()
    assert 'WARN  add.py' in call(starter / 'bloodline-cli', ['doctor'], starter, stenv).stdout
    (checkout / 'plain' / 'package.blood').unlink()
    done = call(cli, ['doctor'], checkout, env, expect=1)
    assert 'FAIL  members' in done.stdout and 'plain' in done.stdout, done.stdout
    (checkout / 'package.lock').unlink()
    assert 'FAIL  dependencies' in call(cli, ['doctor'], checkout, env, expect=1).stdout
    assert 'doctor takes no extra' in call(cli, ['doctor', 'now'], checkout, env, expect=2).stderr


def test_doctor_full_uses_the_compiler(home):
    checkout, home, env = setup(home)
    cli = checkout / 'bloodline-cli'
    call(cli, ['doctor', '--full'], checkout, env)
    assert [row['argv'] for row in logged(home)][-2:] == [['check'], ['lint']], logged(home)
    (home / 'calls.jsonl').unlink()
    done = call(cli, ['doctor', '--full'], checkout, dict(env, FAKE_RC='1'), expect=1)
    assert 'FAIL  blood check' in done.stdout and 'FAIL  blood lint' in done.stdout, done.stdout
    (home / 'calls.jsonl').unlink()
    done = call(cli, ['--dry-run', 'doctor', '--full'], checkout, env)
    assert '+ ' in done.stdout and [row['argv'] for row in logged(home)][-1] == ['pkg', 'info', 'http'], logged(home)


def test_doctor_without_a_compiler(home):
    checkout, home, env = setup(home)
    (home / 'bin/blood').unlink()
    done = call(checkout / 'bloodline-cli', ['routes'], checkout, env, expect=3)
    assert 'blood` is not on PATH' in done.stderr and logged(home) == []
    done = call(checkout / 'bloodline-cli', ['doctor'], checkout, env, expect=1)
    assert 'FAIL  blood' in done.stdout and 'Install Blood' in done.stdout, done.stdout


def test_no_verb_plans_git_or_publishing(home):
    battery = {'repository': [['new', '../api'], ['new', '../api', '--source', '.'], ['dev'], ['dev', '--once'],
                              ['add', 'feature', 'notes'], ['add', 'route', 'projects', 'create'],
                              ['add', 'slice', 'finance/invoices'], ['add', 'command', 'finance/invoices', 'approve'],
                              ['inspect', 'finance/invoices'], ['routes', 'finance/invoices'],
                              ['test', 'finance/invoices'],
                              ['routes'],
                              ['openapi'], ['test'], ['test', 'a', 'b'], ['bench'], ['bench', '--build',
                              '--summary', '--scale']],
               'starter': [['dev'], ['add', 'feature', 'notes'], ['add', 'slice', 'finance/invoices'], ['routes'],
                           ['routes', 'finance/invoices'], ['inspect'], ['openapi'], ['test'],
                           ['test', '--', '--release']]}
    allowed = {'blood', 'sh', 'python', 'python3'}
    for kind, lines in battery.items():
        checkout, home, env = setup(home, kind)
        for args in lines:
            for argv in plans(call(checkout / 'bloodline-cli', ['--dry-run'] + args, checkout, env)):
                first = Path(argv[0]).name
                assert first in allowed or first.startswith('python'), argv
                joined = ' '.join(argv).lower()
                for word in ['commit', 'push', 'publish', 'deploy', 'registry', 'git', 'sudo', 'origin']:
                    assert word not in joined, (args, argv)
                # Anything the wrapper runs is a script inside the checkout it came from.
                for token in argv[1:]:
                    if token.startswith('/') and token.endswith(('.py', '.sh')):
                        assert Path(token).is_relative_to(checkout), (args, argv)
    source = CLI.read_text()
    for forbidden in ['shell=True', 'os.system', 'subprocess.call', 'popen', 'check_output']:
        assert forbidden.lower() not in source.lower(), forbidden


def test_diagnostic_commands(home):
    checkout, home, env = setup(home)
    for name in ['policy', 'explain', 'openapi_diff', 'contract_cases', 'model', 'smoke', 'size']:
        write(checkout / 'tools' / (name + '.py'), RECORDER, exe=True)
    for args, tool in [(['routes', '--explain'], 'explain'), (['inspect','GET','/users/42'], 'explain'),
                       (['policy','check'], 'policy'), (['openapi','diff','old.json'], 'openapi_diff'),
                       (['test','--contracts'], 'contract_cases'), (['size','--json'], 'size'),
                       (['model','--name','Thing'], 'model'), (['bench','--smoke'], 'smoke')]:
        result = call(checkout / 'bloodline-cli', args + ['--dry-run'], checkout, env)
        assert tool + '.py' in result.stdout, result
    assert logged(home) == []
    call(checkout / 'bloodline-cli', ['openapi', 'diff'], checkout, env, 2)
    call(checkout / 'bloodline-cli', ['test','--contracts','extra'], checkout, env, 2)


def run(names):
    failures = 0
    for name in names:
        with tempfile.TemporaryDirectory(prefix='bloodline-cli-') as scratch:
            try:
                globals()[name](Path(scratch).resolve())
                print(f'ok    {name}')
            except Skip as reason:
                print(f'skip  {name}: {reason}')
            except Exception as error:
                failures += 1
                print(f'FAIL  {name}: {type(error).__name__}: {error}')
    print(f'cli_test: {len(names) - failures} of {len(names)} checks passed')
    return 1 if failures else 0


if __name__ == '__main__':
    sys.exit(run([name for name in sorted(globals()) if name.startswith('test_')]))
