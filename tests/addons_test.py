"""Build the same release entry with no add-ons, unused add-ons, then one actual call.

Run: python3 -B tests/addons_test.py

Each add-on is typechecked on its own, then every add-on is installed as unreferenced source,
where the release must be indistinguishable from the release built without them.
"""
import hashlib
import re
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / 'bloodline-cli'
NAMES = ['sensitive', 'weighted-quota', 'receipts', 'webhooks',
         'proxy', 'compression', 'cache', 'observability']
# Names a release must never carry unless the application calls the add-on that owns them.
FROZEN = (b'[redacted]', b'outcome_unknown', b'.receive_once', b'.charge$')
NAMESPACE = re.compile(r'^namespace[ \t]+([A-Za-z0-9_.]+)', re.M)
DECLARED = re.compile(r'^pub[ \t]+(?:(?:linear|opaque|sealed|extern|unsafe)[ \t]+)*'
                      r'(?:fn|service|layer|struct|enum|trait|const|type)[ \t]+'
                      r'([A-Za-z_][A-Za-z0-9_]*)(?:[ \t]*\.[ \t]*([A-Za-z_][A-Za-z0-9_]*))?', re.M)
QUOTED = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
TESTED = re.compile(r'^[ \t]*test[ \t]+"((?:[^"\\]|\\.)*)"', re.M)
PRINTABLE = re.compile(rb'[\x20-\x7e]{8,}')
CALLED = re.compile(r'^callers of (\S+?)(?:: none| \([0-9]+ direct\):)$')
SOURCE_AT = re.compile(r'(\S+\.blood):[0-9]+[ \t]*$')
ADD_ON_SOURCE = re.compile(r'^bloodline/addon_[a-z0-9_]+\.blood$')
OWNED_TEXT = re.compile(r'[ _$/\[{.-]')


def run(root, *argv, error=None):
    result = subprocess.run(argv, cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if error is None and result.returncode == 0:
        return result.stdout
    if error and result.returncode and error in result.stdout:
        return result.stdout
    raise RuntimeError(f'{argv} exited {result.returncode}\n{result.stdout}')


def declared(source):
    """Every public symbol a file introduces, spelled the way the compiler names it."""
    match = NAMESPACE.search(source)
    base = match.group(1) if match else ''
    found = set()
    for head, tail in DECLARED.findall(source):
        found.add(f'{base}.{head}')
        if tail:
            found.add(f'{base}.{head}.{tail}')
    return found


def code(files):
    """Sources without whole-line documentation, so only live text is scanned."""
    return '\n'.join('\n'.join(line for line in path.read_text().splitlines()
                               if not line.strip().startswith('//')) for path in files)


def add_on(name):
    folder = ROOT / 'addons' / name
    sources = {path.name: path.read_text() for path in sorted(folder.glob('*.blood'))}
    assert sources, f'No add-on sources in {folder}'
    tests = {title for source in sources.values() for title in TESTED.findall(source)}
    assert tests, f'{name} ships no tests'
    symbols = {symbol for source in sources.values() for symbol in declared(source)}
    # Sentences and keyed names read as add-on owned; a bare dictionary word could belong to anyone.
    data = {text for source in sources.values() for text in QUOTED.findall(source)
            if len(text) >= 8 and '\\' not in text and OWNED_TEXT.search(text)}
    return {'files': sorted(sources), 'tests': sorted(tests), 'symbols': symbols, 'data': sorted(data)}


def release(app):
    run(app, 'blood', 'build', 'api.main', '--release', '-o', 'server')
    return (app / 'server').read_bytes()


def shards(app, out):
    run(app, 'blood', 'build', 'api.main', '--release', '--emit', 'ir', '-o', out)
    state = {path.name: path.read_bytes() for path in (app / out).glob('*.ll')}
    assert state, f'{out} held no IR shards'
    return state


def forbid(markers, label, state):
    for name, data in sorted(state.items()):
        for marker in markers:
            assert marker not in data, (label, name, marker)


def verify(tmp):
    app = tmp / 'app'
    run(tmp, CLI, 'new', app)
    lib = app / 'bloodline'
    assert not list(lib.glob('addon_*.blood'))
    run(app, 'blood', 'pkg', 'fetch')

    assert sorted(p.name for p in (ROOT / 'addons').iterdir() if p.is_dir()) == sorted(NAMES)
    mods = {name: add_on(name) for name in NAMES}
    core = [path for path in sorted(lib.glob('*.blood')) if not path.name.startswith('addon_')]
    core_symbols = set()
    for path in core:
        core_symbols.update(declared(path.read_text()))
    core_code = code(core)
    assert 'bloodline/addon_' not in core_code, 'Core names an installed add-on file'
    # An anchor is a symbol the add-on owns outright, so core can neither declare nor name it.
    # Names core already owns, such as the types an add-on extends, stay out of the scan.
    anchors = {name: sorted(mods[name]['symbols'] - core_symbols) for name in NAMES}
    for name, owned in anchors.items():
        assert owned, f'{name} declares no core-exclusive symbol to anchor the purity scan'
        for symbol in owned:
            assert symbol not in core_code, f'Core references the {name} add-on symbol {symbol}'

    listing = run(app, CLI, 'addons', 'list')
    assert listing.count(': disabled') == len(NAMES)
    registered = dict(re.findall(r'(?m)^([a-z0-9-]+): (enabled|disabled)', listing))
    assert sorted(registered) == sorted(NAMES), sorted(registered)
    requires = dict(re.findall(r'(?m)^([a-z0-9-]+): \w+[ \t]*\(requires ([a-z0-9-]+)\)', listing))
    assert all(need in NAMES and need != name for name, need in requires.items()), requires

    def selection(name):
        chain = [name]
        for _ in NAMES:
            behind = [requires[step] for step in chain if step in requires and requires[step] not in chain]
            if not behind:
                break
            chain += behind
        assert len(set(chain)) == len(chain), f'{name} has a dependency cycle: {chain}'
        return chain

    def installed(*names):
        return sum(len(mods[name]['files']) for name in names)

    for name, need in sorted(requires.items()):
        run(app, CLI, 'addons', 'enable', name, error=f'requires {need}')
    run(app, CLI, 'addons', 'enable', 'unknown', error='Unknown add-on')
    for name in sorted(requires):
        run(tmp, CLI, 'new', f'bad-{name}', '--with', name, error=f'requires {requires[name]}')
        assert not (tmp / f'bad-{name}').exists()
    assert not list(lib.glob('addon_*.blood'))

    probe = app / 'api' / 'probe.blood'
    source = '''namespace api.probe

pub fn main() fails { std.sys.IoError } {
    let secret = bloodline.sensitive("demo")
    let safe = secret.redacted()
    secret.discard()
    provide { std.sys.Host } { std.sys.Stdio.write_out(safe)? }
}
'''
    probe.write_text(source)
    run(app, 'blood', 'check', 'api/probe.blood', error='sensitive')
    probe.unlink()

    bare = release(app)
    core_shards = shards(app, 'ir-core')
    # Text the core release already carries came from the framework or the standard library, so it
    # cannot show an add-on leaked; the shard and text parity below is what catches a changed release.
    markers = list(FROZEN)
    for name in NAMES:
        owned = [symbol.encode() for symbol in anchors[name]]
        owned += [text.encode() for text in mods[name]['data'] if text not in core_code]
        owned = [marker for marker in owned
                 if marker not in bare and not any(marker in data for data in core_shards.values())]
        assert owned, f'{name} shares every symbol and string with the core release'
        markers += owned

    # Scoped checks keep each add-on isolated; a whole-workspace typecheck per name would cost more
    # than every other step in this lane together.
    for name in NAMES:
        selected = selection(name)
        run(app, CLI, 'addons', 'enable', *selected)
        paths = [f'bloodline/{filename}' for step in selected for filename in mods[step]['files']]
        for path in paths:
            assert (app / path).is_file(), (name, path)
        assert len(list(lib.glob('addon_*.blood'))) == installed(*selected)
        run(app, 'blood', 'check', *paths)
        run(app, CLI, 'addons', 'disable', *selected)
        assert not list(lib.glob('addon_*.blood'))

    run(app, CLI, 'addons', 'enable', *NAMES)
    for name, need in sorted(requires.items()):
        run(app, CLI, 'addons', 'disable', need, error='requires')
    run(app, CLI, 'addons', 'enable', *NAMES)
    run(app, 'blood', 'check')

    for name in NAMES:
        report = run(app, 'blood', 'show', *anchors[name], '--callers')
        asked, answered, stray = set(anchors[name]), set(), []
        for line in report.splitlines():
            head = CALLED.match(line)
            if head:
                answered.add(head.group(1))
                continue
            where = SOURCE_AT.search(line)
            if where and not ADD_ON_SOURCE.match(where.group(1)):
                stray.append((line.strip(), where.group(1)))
        assert answered == set(anchors[name]), f'{name} symbols the compiler cannot answer: {anchors[name]}'
        assert not stray, f'Non add-on code references {name}: {stray}'

    # The root and starter lanes already exercise their suites. Select every
    # installed add-on test by exact title, checking collection before execution.
    titles = [title for name in NAMES for title in mods[name]['tests']]
    assert len(titles) == len(set(titles)), "duplicate add-on test title"
    args = ['blood', 'test', '--exact']
    for title in titles:
        args.extend(['-k', title])
    listed = run(app, *args, '--list')
    collected = len(titles)
    assert set(re.findall(r'^bloodline\.(.+) \(depth ', listed, re.M)) == set(titles), listed
    verdict = {key: int(value) for key, value in re.findall(r'(\w+)=(-?[0-9]+)', run(app, *args))}
    assert verdict['failed'] == 0 and verdict['skipped'] == 0 and verdict['refused'] == 0, verdict
    assert verdict['picked'] == collected, (verdict, collected)
    assert verdict['executed'] + verdict.get('cached', 0) == verdict['passed'] == collected, verdict
    print(run(app, 'blood', 'lint').strip())
    print(f'Tests {verdict} collected={collected} add_on={sum(len(mods[n]["tests"]) for n in NAMES)}')

    unused = release(app)
    unused_shards = shards(app, 'ir-unused')
    print(f'Release bytes core={len(bare)} unused={len(unused)} identical={bare == unused}')
    print('Core SHA256', hashlib.sha256(bare).hexdigest())
    print('Unused SHA256', hashlib.sha256(unused).hexdigest())
    if len(bare) != len(unused):
        raise AssertionError("Unused add-ons changed the release binary size")
    forbid(markers, 'core release', core_shards)
    forbid(markers, 'core release binary', {'server': bare})
    forbid(markers, 'unused release', unused_shards)
    forbid(markers, 'unused release binary', {'server': unused})
    assert sorted(core_shards) == sorted(unused_shards), (sorted(core_shards), sorted(unused_shards))
    for name, data in core_shards.items():
        assert data == unused_shards[name], f'Unused add-ons changed release IR in {name}'
    assert set(PRINTABLE.findall(bare)) == set(PRINTABLE.findall(unused)), 'Unused add-ons changed release text'

    probe.write_text(source)
    run(app, 'blood', 'build', 'api.probe.main', '--release', '-o', 'probe')
    assert run(app, './probe') == '[redacted]'
    # Control for the scans above: a called add-on does leave its mark on a release artifact.
    assert b'[redacted]' in (app / 'probe').read_bytes()
    probe.unlink()

    touched = {}
    for name in NAMES:
        for filename in mods[name]['files']:
            target = lib / filename
            touched[target] = target.read_bytes()
            target.write_bytes(touched[target] + b'\n// local edit\n')
    run(app, CLI, 'addons', 'disable', *NAMES, error='modified')
    assert len(list(lib.glob('addon_*.blood'))) == installed(*NAMES)
    for target, data in touched.items():
        target.write_bytes(data)
    run(app, CLI, 'addons', 'disable', *NAMES)
    assert not list(lib.glob('addon_*.blood'))
    run(tmp, CLI, 'new', 'selected', *[arg for name in NAMES for arg in ('--with', name)])
    assert len(list((tmp / 'selected/bloodline').glob('addon_*.blood'))) == installed(*NAMES)
    print('Verified isolated add-ons, dependency checks, release reachability and removal')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as folder:
        verify(Path(folder))
