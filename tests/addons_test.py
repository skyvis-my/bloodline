"""Build the same release entry with no add-ons, unused add-ons, then one actual call."""
import hashlib
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLI = ROOT / 'bloodline-cli'
NAMES = ['sensitive', 'approvals', 'transitions', 'weighted-quota', 'receipts', 'webhooks']


def run(root, *argv, error=None):
    result = subprocess.run(argv, cwd=root, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if error is None and result.returncode == 0:
        return result.stdout
    if error and result.returncode and error in result.stdout:
        return result.stdout
    raise RuntimeError(f'{argv} exited {result.returncode}\n{result.stdout}')


def release(app):
    run(app, 'blood', 'build', 'api.main', '--release', '-o', 'server')
    return (app / 'server').read_bytes()


def verify(tmp):
    app = tmp / 'app'
    run(tmp, CLI, 'new', app)
    lib = app / 'bloodline'
    assert not list(lib.glob('addon_*.blood'))
    run(app, 'blood', 'pkg', 'fetch')
    bare = release(app)
    assert run(app, CLI, 'addons', 'list').count(': disabled') == len(NAMES)
    run(app, CLI, 'addons', 'enable', 'webhooks', error='requires receipts')
    run(app, CLI, 'addons', 'enable', 'unknown', error='Unknown add-on')
    run(tmp, CLI, 'new', 'bad', '--with', 'webhooks', error='requires receipts')
    assert not (tmp / 'bad').exists() and not list(lib.glob('addon_*.blood'))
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
    run(app, 'blood', 'check', error='sensitive')
    probe.unlink()
    for name in NAMES:
        selected = ['receipts', name] if name == 'webhooks' else [name]
        run(app, CLI, 'addons', 'enable', *selected)
        assert len(list(lib.glob('addon_*.blood'))) == 2 * len(selected)
        run(app, 'blood', 'check')
        run(app, CLI, 'addons', 'disable', *selected)
    run(app, CLI, 'addons', 'enable', *NAMES)
    run(app, CLI, 'addons', 'disable', 'receipts', error='requires receipts')
    run(app, CLI, 'addons', 'enable', *NAMES)
    print(run(app, 'blood', 'test').strip())
    print(run(app, 'blood', 'lint').strip())
    unused = release(app)
    print(f'Release bytes core={len(bare)} unused={len(unused)} identical={bare == unused}')
    print('Core SHA256', hashlib.sha256(bare).hexdigest())
    print('Unused SHA256', hashlib.sha256(unused).hexdigest())
    if len(bare) != len(unused):
        raise AssertionError("Unused add-ons changed the release binary size")
    # Compare release IR independently of platform-specific executable metadata.
    run(app, 'blood', 'build', 'api.main', '--release', '--emit', 'ir', '-o', 'ir')
    shards = list((app / 'ir').glob('*.ll'))
    assert shards
    markers = (b'[redacted]', b'outcome_unknown', b'.receive_once', b'.Reviews.', b'.transition_', b'.charge$')
    for shard in shards:
        data = shard.read_bytes()
        for marker in markers:
            assert marker not in data, (shard.name, marker)
    probe.write_text(source)
    run(app, 'blood', 'build', 'api.probe.main', '--release', '-o', 'probe')
    assert run(app, './probe') == '[redacted]'
    probe.unlink()
    local = lib / 'addon_sensitive.blood'
    original = local.read_bytes()
    local.write_bytes(original + b'\n// local edit\n')
    run(app, CLI, 'addons', 'disable', *NAMES, error='modified')
    assert len(list(lib.glob('addon_*.blood'))) == 2 * len(NAMES)
    local.write_bytes(original)
    run(app, CLI, 'addons', 'disable', *NAMES)
    assert not list(lib.glob('addon_*.blood'))
    run(tmp, CLI, 'new', 'selected', '--with', 'receipts', '--with', 'webhooks')
    assert len(list((tmp / 'selected/bloodline').glob('addon_*.blood'))) == 4
    print('Verified isolated add-ons, dependency checks, release reachability and removal')


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as folder:
        verify(Path(folder))
