"""Check skills/bloodline/scripts/dev.py against a stub toolchain.

Runs without Blood installed. Every assertion rests on what the runner chose to
run, what it skipped and what it exited with, as recorded by a fake `blood`.

    python3 -B tests/dev_test.py
"""

import importlib.util
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from io import StringIO
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
SCRIPT = ROOT / "skills" / "bloodline" / "scripts" / "dev.py"

spec = importlib.util.spec_from_file_location("bloodline_dev", str(SCRIPT))
dev = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dev)

FAKE_BLOOD = r'''#!/usr/bin/env python3
import json, os, re, sys, time
from pathlib import Path

argv = ["blood"] + [str(a) for a in sys.argv[1:]]
root = Path(os.getcwd())
with open(os.environ["FAKE_BLOOD_LOG"], "a") as handle:
    handle.write(json.dumps({"argv": argv, "cwd": str(root)}) + "\n")

def declared(directory):
    total = 0
    for path in sorted(Path(directory).rglob("*.blood")):
        total += len(re.findall(r'^\s*test\s+"', path.read_text(errors="replace"), re.M))
    return total

def packages(base):
    found = {}
    for manifest in sorted(base.rglob("package.blood")):
        named = re.search(r'name:\s*"([^"]+)"', manifest.read_text(errors="replace"))
        if named:
            found[named.group(1)] = manifest.parent
    return found

if len(argv) < 2 or argv[1] == "--version":
    print(os.environ.get("FAKE_BLOOD_VERSION", "blood 0.0.25 (store vintage #fake)"))
    sys.exit(0)

verb = argv[1]
delay = float(os.environ.get("FAKE_BLOOD_DELAY", "0"))
if delay:
    time.sleep(delay)
if verb in [x for x in os.environ.get("FAKE_BLOOD_FAIL", "").split(",") if x]:
    print("[check] rejected unbound_name: planted failure at %s:1:1" % verb)
    sys.exit(1)

if verb == "test":
    if "--all-reaching" in argv and os.environ.get("FAKE_BLOOD_REFUSE") == "1":
        print("refused : no matching tests")
        print("listed=0 picked=0 executed=0 passed=0 failed=0 skipped=0 refused=1")
        sys.exit(2)
    known = packages(root)
    targets = [a for a in argv[2:] if not a.startswith("-") and a in known]
    if targets:
        picked = sum(declared(known[name]) for name in targets)
    else:
        picked = sum(declared(d) for d in known.values())
    print("ok listed=0 picked=%d executed=%d passed=%d failed=0 skipped=0 refused=0 cached=1"
          % (picked, picked, picked))
    sys.exit(0)

if verb == "pkg":
    print("ok: fetch")
    sys.exit(0)

if verb == "build":
    out = argv[argv.index("-o") + 1] if "-o" in argv else str(root / "artifact")
    Path(out).parent.mkdir(parents=True, exist_ok=True)
    Path(out).write_bytes(b"stub binary")
    os.chmod(out, 0o755)
    print("ok: build")
    sys.exit(0)

print("ok: " + verb)
sys.exit(0)
'''

WORKSPACE = 'Workspace {\n    toolchain: "0.0.25"\n    members: ["lib", "app", "solo", "bare"]\n}\n'
MANIFEST = 'Package {\n    name: "%s"\n    version: "0.1.0"\n%s}\n'
DEPS = '    deps: [\n%s    ]\n'
ENTRY = '    entry: "%s.main"\n'
DEP = '        Dep { name: "%s" }\n'
TESTS = 'namespace %s\n\ntest "one %s" {\n    assert 1 == 1\n}\n\ntest "two %s" {\n    assert 2 == 2\n}\n'
PLAIN = 'namespace %s\n\npub fn value() -> u64 { 41 }\n'
STUB_ENV = ("FAKE_BLOOD_FAIL", "FAKE_BLOOD_REFUSE", "FAKE_BLOOD_DELAY", "FAKE_BLOOD_VERSION")


class Harness(object):
    """One temp workspace, one stub toolchain, one state directory."""

    def __init__(self, layout="workspace"):
        self.tmp = Path(tempfile.mkdtemp(prefix="bloodline-dev-test-"))
        self.root = self.tmp / ("framework" if layout == "framework" else "ws")
        self.root.mkdir()
        self.blood = self.tmp / "blood"
        self.blood.write_text(FAKE_BLOOD, encoding="utf-8")
        os.chmod(str(self.blood), 0o755)
        self.state = self.tmp / "state"
        self.log = self.tmp / "calls.jsonl"
        getattr(self, layout + "_layout")()

    def workspace_layout(self):
        self.write("workspace.blood", WORKSPACE)
        self.write("package.lock", "Lock {\n  deps: []\n}\n")
        self.write("lib/package.blood", MANIFEST % ("lib", '    deps: []\n'))
        self.write("lib/core.blood", TESTS % ("lib", "lib", "lib"))
        self.write("app/package.blood", MANIFEST % ("app", (ENTRY % "app") + (DEPS % (DEP % "lib"))))
        self.write("app/main.blood", PLAIN % "app")
        self.write("app/tests.blood", TESTS % ("app", "app", "app"))
        self.write("solo/package.blood", MANIFEST % ("solo", '    deps: []\n'))
        self.write("solo/only.blood", TESTS % ("solo", "solo", "solo"))
        self.write("bare/package.blood", MANIFEST % ("bare", (ENTRY % "bare") + (DEPS % (DEP % "lib"))))
        self.write("bare/main.blood", PLAIN % "bare")

    def framework_layout(self):
        self.write("workspace.blood",
                   'Workspace {\n    toolchain: "0.0.25"\n    members: ["bloodline", "sample"]\n}\n')
        self.write("package.lock", "Lock {\n  deps: []\n}\n")
        self.write("LICENSE", "MIT\n")
        self.write("bloodline/package.blood", MANIFEST % ("bloodline", '    deps: []\n'))
        for name in ("main", "input", "observe", "groups", "pair"):
            body = TESTS % ("bloodline", name, name) if name in ("main", "groups") else \
                PLAIN.replace("namespace bare", "namespace bloodline")
            self.write("bloodline/%s.blood" % name, body)
        self.write("sample/package.blood", MANIFEST % ("sample", (ENTRY % "sample") +
                                                       (DEPS % (DEP % "bloodline"))))
        self.write("sample/main.blood", PLAIN % "sample")
        self.write("sample/tests.blood", TESTS % ("sample", "sample", "sample"))
        self.write("tests/verify.sh", "#!/bin/sh\nexit 0\n")

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")
        return path

    def touch(self, rel, marker=None):
        path = self.root / rel
        path.write_text(path.read_text(encoding="utf-8") +
                        "\n// " + (marker or str(time.monotonic_ns())) + "\n", encoding="utf-8")
        return path

    def calls(self, verbs=None):
        """Stub invocations recorded since the last scope(), optionally filtered by verb."""
        if not self.log.is_file():
            return []
        found = [json.loads(line) for line in self.log.read_text(encoding="utf-8").splitlines()
                 if line.strip()]
        if verbs:
            wanted = [verbs] if isinstance(verbs, str) else list(verbs)
            found = [call for call in found if call["argv"][1:2] and call["argv"][1] in wanted]
        return found

    def verbs(self):
        return [call["argv"][1] for call in self.calls()]

    def test_calls(self):
        return [call["argv"] for call in self.calls("test")]

    def scope(self, *args, **kwargs):
        """Call main() with the stub environment applied for this call only."""
        env = dict(kwargs.pop("fake", {}))
        env["FAKE_BLOOD_LOG"] = str(self.log)
        keep = kwargs.pop("keep", False)
        before = dict(os.environ)
        for key in STUB_ENV:
            os.environ.pop(key, None)
        os.environ.update(env)
        stream = StringIO()
        argv = ["--workspace", str(self.root), "--blood", str(self.blood), "--state", str(self.state)]
        argv += [str(a) for a in args]
        if not keep and self.log.is_file():
            self.log.unlink()
        try:
            try:
                code = dev.main(argv, stream=stream)
            except SystemExit as usage:
                code = usage.code
                stream.write("argparse exited {}\n".format(code))
            except BaseException as exc:
                raise AssertionError("dev.py raised {}: {}\noutput: {}".format(
                    type(exc).__name__, exc, stream.getvalue()))
        finally:
            os.environ.clear()
            os.environ.update(before)
        return code, stream.getvalue()

    def close(self):
        shutil.rmtree(str(self.tmp), ignore_errors=True)


class Probe(dev.Dev):
    """A Dev with enough wired to ask the scoping rules, and nothing more."""

    def __init__(self, root, out, mode="package", limit=8):
        args = dev.build_parser().parse_args([])
        args.workspace = root
        args.scope = mode
        args.max_targets = limit
        args.focus = []
        args.cohort = True
        args.state_dir = Path(root).parent / "probe-state"
        args.blood_label = "blood 0.0.25 (probe)"
        dev.Dev.__init__(self, args, out)


def test_discovery():
    harness = Harness()
    try:
        root = harness.root.resolve()
        loose = harness.root / "scratch"
        loose.mkdir()
        note = loose / "note.blood"
        note.write_text("// nothing\n", encoding="utf-8")
        assert dev.discover(loose) == root, dev.discover(loose)
        assert dev.discover(note) == root, dev.discover(note)
        assert dev.discover(harness.root / "app") == root, "a member is not its own workspace"
        stray = harness.tmp / "nowhere"
        stray.mkdir()
        try:
            dev.discover(stray)
        except dev.UserError as exc:
            assert "no workspace.blood" in str(exc), exc
        else:
            raise AssertionError("discovery accepted a directory with no manifest")
        assert dev.TOOLCHAIN == "0.0.25"
    finally:
        harness.close()


def test_manifest_model():
    harness = Harness()
    try:
        ws = dev.Workspace(harness.root).load()
        assert ws.root == harness.root.resolve(), ws.root
        assert ws.toolchain == "0.0.25"
        assert ws.members == ["lib", "app", "solo", "bare"]
        assert set(ws.packages) == {"lib", "app", "solo", "bare"}
        assert ws.packages["app"].deps == {"lib"}
        assert ws.packages["app"].entry == "app.main"
        assert ws.problems == [], ws.problems
        assert ws.package_of("lib/core.blood") == "lib"
        assert ws.package_of(str(harness.root / "app" / "main.blood")) == "app"
        assert ws.package_of(str(harness.tmp / "elsewhere.blood")) is None
        assert ws.dependents("lib") == {"app", "bare"}
        assert ws.dependents("solo") == set()
        assert ws.packages["lib"].test_count == 2
        assert ws.packages["bare"].test_count == 0
        assert len(ws.sources()) == 11, len(ws.sources())  # 9 .blood incl. manifests + lock + workspace
        assert ws.rel("solo/only.blood") == "solo/only.blood", ws.rel("solo/only.blood")
        assert ws.rel(harness.tmp / "elsewhere.blood") is None
    finally:
        harness.close()


def test_scoping():
    harness = Harness()
    try:
        out = dev.Printer(StringIO(), "never", False)
        runner = Probe(harness.root, out)
        leaf = runner.test_scope(["app/main.blood"])
        assert leaf.argv == ["blood", "test", "app"], leaf.argv
        assert leaf.note == "targets app", leaf.note
        widen = runner.test_scope(["lib/core.blood"])
        assert widen.argv == ["blood", "test", "app", "lib"], widen.argv
        silent = runner.test_scope(["bare/main.blood"])
        assert silent.skip == "packages bare declare no test blocks", silent.skip
        for rel in ("package.lock", "workspace.blood", "lib/package.blood", "blood-lint.json"):
            full = runner.test_scope([rel])
            assert full.argv == ["blood", "test"], (rel, full.argv)
            assert "manifest" in full.note, full.note
        outside = runner.test_scope(["../elsewhere.blood"])
        assert outside.argv == ["blood", "test"] and "outside" in outside.note, outside.note
        many = Probe(harness.root, out, limit=3).test_scope(
            ["app/%s.blood" % n for n in "abcdefgh"])
        assert many.argv == ["blood", "test"] and "max-targets" in many.note, many.note
        reach = Probe(harness.root, out, mode="reach").test_scope(["app/main.blood"])
        assert reach.argv == ["blood", "test", "--all-reaching", "app/main.blood"], reach.argv
        assert reach.retry.argv == ["blood", "test", "app"], reach.retry.argv
        assert reach.retry.note == "package targets", reach.retry.note
        gone = Probe(harness.root, out, mode="reach").test_scope(["app/gone.blood"])
        assert gone.argv == ["blood", "test", "app"], gone.argv
        whole = runner.test_scope(["app/main.blood", "solo/only.blood", "lib/core.blood"])
        assert whole.argv == ["blood", "test"] and "every package" in whole.note, whole.note
        assert Probe(harness.root, out, mode="full").test_scope(["app/main.blood"]).note == "scope=full"
    finally:
        harness.close()


def test_unparsable_manifest_widens():
    harness = Harness()
    try:
        harness.write("lib/package.blood", 'Package {\n    version: "0.1.0"\n}\n')
        code, text = harness.scope("--once", "--no-starter", "--fresh")
        assert code == 0, text
        assert "declares no package name" in text, text
        assert "using the full workspace test scope" in text, text
        assert harness.test_calls() == [["blood", "test"]], harness.test_calls()
    finally:
        harness.close()


def test_missing_member_is_reported():
    harness = Harness()
    try:
        shutil.rmtree(str(harness.root / "solo"))
        code, text = harness.scope("--once", "--no-starter", "--fresh")
        assert code == 0, text
        assert "member solo has no package.blood" in text, text
        assert harness.test_calls() == [["blood", "test"]], harness.test_calls()
    finally:
        harness.close()


def test_single_package_workspace():
    harness = Harness()
    try:
        lonely = harness.tmp / "lonely"
        lonely.mkdir()
        lonely.joinpath("package.blood").write_text(MANIFEST % ("lonely", '    deps: []\n'))
        lonely.joinpath("lonely.blood").write_text(TESTS % ("lonely", "a", "b"))
        code, text = harness.scope("--workspace", lonely, "--once", "--no-starter", "--fresh")
        assert code == 0, text
        assert "members [.]" in text, text
        assert "packages [lonely]" in text, text
        assert harness.test_calls() == [["blood", "test"]], harness.test_calls()
    finally:
        harness.close()


def test_full_pass_and_cache():
    harness = Harness()
    try:
        code, text = harness.scope("--once", "--no-starter", "--fresh")
        assert code == 0, text
        assert harness.verbs() == ["--version", "check", "lint", "test"], harness.verbs()
        assert "6 test(s) · 6 passed" in text, text
        assert "→ pass · 3 lane(s)" in text, text
        again, text = harness.scope("--once", "--no-starter")
        assert again == 0, text
        assert harness.verbs() == ["--version"], harness.verbs()
        assert "up to date" in text, text
        assert text.count("inputs unchanged") == 3, text
    finally:
        harness.close()


def test_lane_flags_and_failure_blocking():
    harness = Harness()
    try:
        code, text = harness.scope("--once", "--no-starter", "--fresh", "--no-check", "--no-lint",
                                   fake={"FAKE_BLOOD_FAIL": "test"})
        assert code == 1, text
        assert harness.verbs() == ["--version", "test"], harness.verbs()
        assert "planted failure" in text, text
        assert "→ FAIL test" in text, text
        code, text = harness.scope("--once", "--no-starter", "--fresh",
                                   fake={"FAKE_BLOOD_FAIL": "check"})
        assert code == 1, text
        assert harness.verbs() == ["--version", "check"], harness.verbs()
        assert "check failed" in text, text
        code, text = harness.scope("--once", "--no-starter", "--fresh", "--no-test",
                                   fake={"FAKE_BLOOD_FAIL": "lint"})
        assert code == 1 and harness.verbs() == ["--version", "check", "lint"], harness.verbs()
    finally:
        harness.close()


def test_failure_is_never_cached():
    harness = Harness()
    try:
        assert harness.scope("--once", "--no-starter", "--fresh", "--no-check", "--no-lint")[0] == 0
        code, text = harness.scope("--once", "--no-starter", "--no-check", "--no-lint")
        assert code == 0 and harness.test_calls() == [], (code, harness.test_calls())
        assert "inputs unchanged" in text, text
        harness.touch("solo/only.blood")
        code, _ = harness.scope("--once", "--no-starter", "--no-check", "--no-lint",
                                fake={"FAKE_BLOOD_FAIL": "test"})
        assert code == 1 and harness.test_calls() == [["blood", "test"]], \
            "changed inputs must re-run a lane that passed before: {}".format(harness.test_calls())
        code, text = harness.scope("--once", "--no-starter", "--no-check", "--no-lint")
        assert code == 0 and harness.test_calls() == [["blood", "test"]], \
            "a lane that failed must never be trusted from cache: {} {}".format(
                harness.test_calls(), text)
        code, text = harness.scope("--once", "--no-starter", "--no-check", "--no-lint")
        assert code == 0 and harness.test_calls() == [], harness.test_calls()
        assert "inputs unchanged" in text, text
    finally:
        harness.close()


def test_incremental_scoping_after_edit():
    harness = Harness()
    try:
        harness.scope("--once", "--no-starter", "--fresh")
        harness.touch("solo/only.blood")
        code, text = harness.scope("--once", "--no-starter", "solo/only.blood")
        assert code == 0, text
        assert harness.test_calls() == [["blood", "test", "solo"]], harness.test_calls()
        assert "2 test(s)" in text, text
        assert "solo/only.blood" in text, text
        code, text = harness.scope("--once", "--no-starter", "bare/main.blood")
        assert code == 0, text
        assert "declare no test blocks" in text, text
        assert harness.test_calls() == [], harness.test_calls()
        code, text = harness.scope("--once", "--no-starter", "bare/package.blood")
        assert code == 0, text
        assert harness.test_calls() == [["blood", "test"]], harness.test_calls()
    finally:
        harness.close()


def test_reach_fallback_to_package_targets():
    harness = Harness()
    try:
        code, text = harness.scope("--once", "--no-starter", "--fresh", "--no-check", "--no-lint",
                                   "--scope", "reach", "app/main.blood",
                                   fake={"FAKE_BLOOD_REFUSE": "1"})
        assert code == 0, text
        assert harness.test_calls() == [["blood", "test", "--all-reaching", "app/main.blood"],
                                        ["blood", "test", "app"]], harness.test_calls()
        assert "falling back to package targets" in text, text
    finally:
        harness.close()


def test_build_lane():
    harness = Harness()
    try:
        code, text = harness.scope("--once", "--no-starter", "--fresh", "--no-check", "--no-lint",
                                   "--no-test", "--build", "app.main")
        assert code == 0, text
        assert harness.verbs() == ["--version", "build"], harness.verbs()
        argv = harness.calls("build")[0]["argv"]
        assert argv[1:4] == ["build", "app.main", "--dev"], argv
        assert "-o" in argv and str(harness.state / "bin") in " ".join(argv), argv
        assert (harness.state / "bin" / "app.main").is_file(), text
    finally:
        harness.close()


def test_timeout_handling():
    harness = Harness()
    try:
        started = time.time()
        code, text = harness.scope("--once", "--no-starter", "--fresh", "--no-check", "--no-lint",
                                   "--timeout", "0.4", fake={"FAKE_BLOOD_DELAY": "30"})
        assert code == 1, text
        assert "timed out after 0.4s" in text, text
        assert time.time() - started < 15, "the timeout did not bound the pass"
    finally:
        harness.close()


def test_missing_binary_is_reported():
    harness = Harness()
    try:
        code, text = harness.scope("--once", "--no-starter", "--blood", str(harness.tmp / "absent"))
        assert code == 3, (code, text)
        assert "cannot launch" in text and "install Blood 0.0.25" in text, text
        assert "Traceback" not in text, text
    finally:
        harness.close()


def test_toolchain_drift_is_warned():
    harness = Harness()
    try:
        code, text = harness.scope("--once", "--no-starter", "--fresh",
                                   fake={"FAKE_BLOOD_VERSION": "blood 0.0.23 (store vintage #old)"})
        assert code == 0, text
        assert "blood reports 0.0.23" in text, text
        harness.write("workspace.blood", WORKSPACE.replace("0.0.25", "0.1.0"))
        code, text = harness.scope("--once", "--no-starter", "--fresh")
        assert code == 0, text
        assert "this runner targets 0.0.25" in text, text
    finally:
        harness.close()


def test_bad_arguments_are_reported():
    harness = Harness()
    try:
        stray = harness.tmp / "stray.blood"
        stray.write_text("// outside\n", encoding="utf-8")
        code, text = harness.scope("--once", "--no-starter", str(stray))
        assert code == 3 and "outside the workspace" in text, (code, text)
        code, text = harness.scope("--once", "--no-starter", "gone.blood")
        assert code == 3 and "no such path" in text, (code, text)
        blocked = harness.tmp / "blocked"
        blocked.write_text("not a directory\n", encoding="utf-8")
        code, text = harness.scope("--once", "--no-starter", "--state", str(blocked / "nested"))
        assert code == 3 and "cannot create state directory" in text, (code, text)
        code, text = harness.scope("--once", "--no-starter", "--workspace", str(harness.tmp / "void"))
        assert code == 3 and "no such directory" in text, (code, text)
        code, text = harness.scope("--once", "--no-starter", "--starter", "--no-starter")
        assert code == 2, (code, text)
        assert "argparse exited 2" in text and "Traceback" not in text, text
        code, text = harness.scope("--version")
        assert code == 0 and "bloodline-dev" in text and harness.calls() == [], text
    finally:
        harness.close()


def test_corrupt_state_is_ignored():
    harness = Harness()
    try:
        harness.state.mkdir(parents=True)
        (harness.state / "state.json").write_text("{not json at all", encoding="utf-8")
        code, text = harness.scope("--once", "--no-starter")
        assert code == 0, text
        (harness.state / "state.json").write_text(
            json.dumps({"root": "/somewhere/else", "lanes": {"check": {"key": "x", "ok": True}}}),
            encoding="utf-8")
        code, text = harness.scope("--once", "--no-starter")
        assert code == 0 and "check" in harness.verbs(), harness.verbs()
        assert (harness.state / "state.json").is_file()
        stored = json.loads((harness.state / "state.json").read_text(encoding="utf-8"))
        assert stored["root"] == str(harness.root.resolve()), stored["root"]
        assert set(stored["lanes"]) == {"check", "lint", "test"}, stored["lanes"]
        assert all(record["ok"] for record in stored["lanes"].values()), stored["lanes"]
    finally:
        harness.close()


def test_quiet_and_dry_run():
    harness = Harness()
    try:
        code, text = harness.scope("--once", "--no-starter", "--fresh", "--dry-run")
        assert code == 0, text
        assert harness.verbs() == ["--version"], harness.verbs()
        assert "plan      {} check".format(harness.blood) in text, text
        assert "plan      {} test".format(harness.blood) in text, text
        assert "dry run" in text, text
        assert not (harness.state / "state.json").is_file(), "a dry run must not write verdicts"
        code, text = harness.scope("--once", "--no-starter", "--fresh", "--quiet")
        assert code == 0 and "→ pass" in text, text
        assert "dev ·" not in text and "check" not in text, text
        harness.write("app/tests.blood", TESTS % ("app", "x", "y"))
        code, text = harness.scope("--once", "--no-starter", "--quiet", "--tail", "1",
                                   fake={"FAKE_BLOOD_FAIL": "test"})
        assert code == 1 and "planted failure" in text, text
        assert "dev ·" not in text, text
    finally:
        harness.close()


def test_starter_lane_generates_and_checks():
    harness = Harness(layout="framework")
    try:
        code, text = harness.scope("--once", "--starter", "--fresh", "--no-check", "--no-lint")
        assert code == 0, text
        generated = harness.state / "starter"
        assert (generated / "workspace.blood").is_file(), text
        assert (generated / "api" / "main.blood").is_file(), "the template was not copied"
        assert (generated / "bloodline" / "main.blood").is_file(), "the library was not snapshotted"
        assert (generated / "bloodline" / "groups.blood").is_file(), "new tests were not snapshotted"
        assert (generated / "package.lock").is_file(), text
        order = [call["argv"] for call in harness.calls() if call["cwd"] == str(generated.resolve())]
        assert order == [["blood", "pkg", "fetch"], ["blood", "test"], ["blood", "check"],
                         ["blood", "lint"]], order
        assert "starter" in text, text
        code, text = harness.scope("--once", "--starter", "sample/main.blood")
        assert code == 0 and "unrelated changes" in text, (code, text)
        assert harness.test_calls()[-1] == ["blood", "test", "sample"], harness.test_calls()
        harness.touch("bloodline/groups.blood")
        code, text = harness.scope("--once", "--starter", "bloodline/groups.blood")
        assert code == 0, text
        assert [call for call in harness.calls()
                if call["cwd"] == str(generated.resolve())], harness.calls()
    finally:
        harness.close()


def test_starter_lane_reports_failure():
    harness = Harness(layout="framework")
    try:
        code, text = harness.scope("--once", "--starter", "--fresh", "--no-check", "--no-lint",
                                   "--no-test", fake={"FAKE_BLOOD_FAIL": "lint"})
        assert code == 1, text
        assert "FAIL exit 1 at lint" in text, text
        assert "planted failure" in text, text
        code, text = harness.scope("--once", "--starter", "--fresh", "--no-check", "--no-lint",
                                   "--no-test", fake={"FAKE_BLOOD_FAIL": "pkg"})
        assert code == 1 and "FAIL exit 1 at fetch" in text, (code, text)
    finally:
        harness.close()


def test_starter_lane_auto_detection():
    harness = Harness(layout="framework")
    try:
        code, text = harness.scope("--once", "--fresh", "--dry-run")
        assert code == 0 and "plan" in text, text
        assert "starter" in text, text
        code, text = harness.scope("--once", "--dry-run", "--no-starter")
        assert code == 0 and "starter" not in text, text
        plain = Harness()
        try:
            code, text = plain.scope("--once", "--dry-run", "--fresh")
            assert code == 0 and "starter" not in text, text
        finally:
            plain.close()
    finally:
        harness.close()


def test_watch_loop_and_shutdown():
    harness = Harness()
    try:
        output = harness.tmp / "watch.out"
        env = dict(os.environ)
        env["FAKE_BLOOD_LOG"] = str(harness.log)
        for key in STUB_ENV:
            env.pop(key, None)
        handle = open(str(output), "w")
        child = subprocess.Popen(
            [sys.executable, "-B", str(SCRIPT), "--workspace", str(harness.root),
             "--blood", str(harness.blood), "--state", str(harness.state),
             "--no-starter", "--interval", "60", "--debounce", "400", "--color", "never"],
            stdout=handle, stderr=subprocess.STDOUT, env=env, cwd=str(harness.root))
        try:
            def waited(count):
                calls = []
                deadline = time.time() + 30
                while time.time() < deadline:
                    calls = harness.test_calls()
                    if len(calls) >= count:
                        return calls
                    time.sleep(0.05)
                raise AssertionError("only {} test lane(s) ran: {}\n{}".format(
                    len(calls), calls, read(output)))

            assert waited(1) == [["blood", "test"]], harness.test_calls()
            harness.touch("app/main.blood")
            assert waited(2)[-1] == ["blood", "test", "app"], harness.test_calls()
            harness.touch("lib/core.blood")
            harness.touch("app/main.blood", "batched")
            calls = waited(3)
            assert calls[-1] == ["blood", "test", "app", "lib"], calls
            assert len(calls) == 3, "two edits inside one quiet window should be one pass: {}".format(calls)
            text = read(output)
            assert text.count("changed ·") == 2, text
            assert "changed · app/main.blood" in text, text
            assert "initial pass" in text, text
        finally:
            child.send_signal(signal.SIGTERM)
            try:
                code = child.wait(timeout=20)
            except subprocess.TimeoutExpired:
                child.kill()
                child.wait()
                raise AssertionError("the runner did not stop on SIGTERM")
            handle.close()
        assert code in (0, 130, -int(signal.SIGTERM)), code
        assert "→ pass" in read(output), read(output)
        running = subprocess.run(["ps", "-eo", "args"], capture_output=True, text=True).stdout
        assert "--blood {}".format(harness.blood) not in running, "the runner survived SIGTERM"
    finally:
        harness.close()


def read(path):
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return ""


def checks():
    return [
        test_discovery,
        test_manifest_model,
        test_scoping,
        test_unparsable_manifest_widens,
        test_missing_member_is_reported,
        test_single_package_workspace,
        test_full_pass_and_cache,
        test_lane_flags_and_failure_blocking,
        test_failure_is_never_cached,
        test_incremental_scoping_after_edit,
        test_reach_fallback_to_package_targets,
        test_build_lane,
        test_timeout_handling,
        test_missing_binary_is_reported,
        test_toolchain_drift_is_warned,
        test_bad_arguments_are_reported,
        test_corrupt_state_is_ignored,
        test_quiet_and_dry_run,
        test_starter_lane_generates_and_checks,
        test_starter_lane_reports_failure,
        test_starter_lane_auto_detection,
        test_watch_loop_and_shutdown,
    ]


def main():
    failed = []
    started = time.time()
    for check in checks():
        try:
            check()
        except AssertionError as exc:
            failed.append(check.__name__)
            print("FAIL {}\n     {}".format(check.__name__, exc))
        except Exception as exc:
            failed.append(check.__name__)
            print("ERROR {}\n     {}: {}".format(check.__name__, type(exc).__name__, exc))
        else:
            print("ok   {}".format(check.__name__))
    print("{} check(s) in {:.1f}s, {} failed{}".format(
        len(checks()), time.time() - started, len(failed),
        ": " + ", ".join(failed) if failed else ""))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
