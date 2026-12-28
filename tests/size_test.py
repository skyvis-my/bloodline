#!/usr/bin/env python3
"""Tests for tools/size.py. Standard library only, fully offline: every build runs against a fake
`blood` shell script written into a temporary workspace, so no toolchain, network or repository
state is needed and no absolute path is baked in.

Run:  python3 -B tests/size_test.py
"""

import contextlib
import hashlib
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
import unittest.mock as mock
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
SIZE = os.path.join(os.path.dirname(HERE), "tools", "size.py")


def _load():
    spec = importlib.util.spec_from_file_location("bloodline_size", SIZE)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


size = _load()

FAKE_BLOOD = """#!/bin/sh
if [ "$1" = "--version" ]; then
    echo "blood {version} (store vintage #fake)"
    exit 0
fi
if [ "$1" != "build" ]; then
    echo "fake blood: unsupported $1" >&2
    exit 64
fi
shift
entry="$1"
shift
out=""
flags=""
while [ $# -gt 0 ]; do
    case "$1" in
        -o) shift; out="$1" ;;
        --release|--dev) flags="$flags $1" ;;
    esac
    shift
done
printf '%s%s\\n' "$entry" "$flags" >> "{log}"
{body}
"""

WRITE = 'head -c {count} /dev/zero > "$out"; echo "release ok"'
SILENT = "echo 'claiming success' "
BROKEN = "echo 'error: no such entry' >&2; exit 10"


def fake_compiler(folder, version="0.0.25", body=WRITE, count=4096, name="blood"):
    log = folder / "build-invocations.log"
    script = folder / name
    script.write_text(FAKE_BLOOD.format(version=version, log=log, body=body.format(count=count)))
    script.chmod(0o755)
    return str(script), log


def workspace(folder, members=("bloodline", "api"), toolchain="0.0.25", entry="api.main", addons=()):
    root = folder / "ws"
    for member in members:
        (root / member).mkdir(parents=True)
    (root / "workspace.blood").write_text(
        'Workspace {{\n    toolchain: "{0}"\n    members: [{1}]\n}}\n'.format(
            toolchain, ", ".join('"{0}"'.format(m) for m in members)))
    for member in members:
        if member != "bloodline":
            (root / member / "package.blood").write_text(
                'Package {{\n    name: "{0}"\n    entry: "{1}"\n}}\n'.format(member, entry))
    for name in addons:
        base = "addon_" + name.replace("-", "_")
        (root / "bloodline" / (base + ".blood")).write_text("namespace bloodline.{0}\n".format(name))
        (root / "bloodline" / (base + "_tests.blood")).write_text("namespace bloodline.{0}.tests\n".format(name))
    return root


def call(argv):
    out = io.StringIO()
    err = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = size.main(argv)
    return code, out.getvalue(), err.getvalue()


class Discover(unittest.TestCase):
    def test_walks_up_from_a_member_directory(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw))
            self.assertEqual(size.discover(root / "api"), root)

    def test_reports_when_no_workspace_exists(self):
        with tempfile.TemporaryDirectory() as raw:
            with self.assertRaises(size.SizeError) as caught:
                size.discover(Path(raw))
            self.assertIn("workspace.blood", str(caught.exception))

    def test_entry_comes_from_the_app_package(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw), entry="api.server")
            self.assertEqual(size.default_entry(root), "api.server")

    def test_entry_falls_back_when_no_member_declares_one(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw), members=("bloodline",))
            self.assertEqual(size.default_entry(root), "api.main")

    def test_pinned_toolchain_is_read_from_the_workspace(self):
        with tempfile.TemporaryDirectory() as raw:
            self.assertEqual(size.pinned_toolchain(workspace(Path(raw), toolchain="0.0.19")), "0.0.19")


class AddonScan(unittest.TestCase):
    def test_pairs_are_installed_and_absent_ones_disabled(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw), addons=("sensitive", "weighted-quota"))
            found = size.installed_addons(root)
            self.assertEqual(found["installed"], ["sensitive", "weighted-quota"])
            self.assertEqual(found["disabled"], ["cache", "compression", "observability", "proxy", "receipts", "webhooks"])
            self.assertEqual((found["incomplete"], found["unattributed"]), ([], []))

    def test_a_lone_source_file_is_reported_as_incomplete(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw))
            (root / "bloodline" / "addon_webhooks.blood").write_text("namespace bloodline.webhooks\n")
            found = size.installed_addons(root)
            self.assertEqual(found["incomplete"], ["webhooks"])
            self.assertNotIn("webhooks", found["installed"])

    def test_stray_addon_files_are_surfaced(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw))
            (root / "bloodline" / "addon_forgotten.blood").write_text("namespace x\n")
            self.assertEqual(size.installed_addons(root)["unattributed"], ["addon_forgotten.blood"])

    def test_catalog_directory_wins_over_the_built_in_names(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw))
            (root / "addons" / "audit").mkdir(parents=True)
            (root / "addons" / "zeta").mkdir()
            self.assertEqual(size.addon_universe(root), ("audit", "zeta"))


class MeasureAndGate(unittest.TestCase):
    def test_bytes_and_sha256_of_a_known_artifact(self):
        with tempfile.TemporaryDirectory() as raw:
            artifact = Path(raw) / "server"
            payload = b"bloodline\x00" * 37
            artifact.write_bytes(payload)
            found = size.measure(artifact)
            self.assertEqual(found["bytes"], len(payload))
            self.assertEqual(found["sha256"], hashlib.sha256(payload).hexdigest())

    def test_a_directory_is_not_an_artifact(self):
        with tempfile.TemporaryDirectory() as raw:
            with self.assertRaises(size.SizeError):
                size.measure(Path(raw))

    def test_gate_states(self):
        self.assertEqual(size.gate(1000, None)["status"], "unset")
        self.assertEqual(size.gate(1000, 1000), {"max_bytes": 1000, "status": "pass", "over_bytes": 0,
                                                 "used_percent": 100.0})
        self.assertEqual(size.gate(1500, 1000), {"max_bytes": 1000, "status": "fail", "over_bytes": 500,
                                                 "used_percent": 150.0})

    def test_human_size_scales(self):
        self.assertEqual((size.human_size(12), size.human_size(2048), size.human_size(5 * 1048576)),
                         ("12 B", "2.00 KiB", "5.00 MiB"))


class ToolchainProbe(unittest.TestCase):
    def test_active_version_and_pin_match(self):
        with tempfile.TemporaryDirectory() as raw:
            compiler, _ = fake_compiler(Path(raw), version="0.0.25")
            self.assertEqual(size.toolchain(compiler, "0.0.25")["matches"], True)

    def test_mismatch_is_reported_not_fatal(self):
        with tempfile.TemporaryDirectory() as raw:
            compiler, _ = fake_compiler(Path(raw), version="0.0.19")
            found = size.toolchain(compiler, "0.0.25")
            self.assertEqual((found["active"], found["matches"]), ("0.0.19", False))

    def test_a_compiler_that_names_no_version_is_fatal(self):
        with tempfile.TemporaryDirectory() as raw:
            script = Path(raw) / "blood"
            script.write_text("#!/bin/sh\necho 'some build tool'\n")
            script.chmod(0o755)
            with self.assertRaises(size.SizeError):
                size.toolchain(str(script), "")

    def test_a_missing_compiler_is_fatal(self):
        with tempfile.TemporaryDirectory() as raw:
            with self.assertRaises(size.SizeError):
                size.toolchain(os.path.join(raw, "nope"), "")


class RunsAReleaseBuild(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.root = Path(self._tmp.name)
        self.addCleanup(self._tmp.cleanup)

    def test_text_run_builds_release_and_reports_every_field(self):
        ws = workspace(self.root, addons=("sensitive",))
        compiler, log = fake_compiler(self.root)
        code, out, err = call(["--workspace", str(ws), "--blood", compiler, "--max-bytes", "8192"])
        self.assertEqual((code, err), (0, ""))
        self.assertIn("api.main", out)
        self.assertIn("sensitive", out)
        self.assertIn("PASS", out)
        self.assertIn("temp, removed", out)
        invoked = log.read_text().splitlines()
        self.assertEqual(invoked, ["api.main --release"])

    def test_json_run_carries_the_contract_a_parent_needs(self):
        ws = workspace(self.root, toolchain="0.0.25", entry="api.main")
        compiler, _ = fake_compiler(self.root, count=8192)
        code, out, _ = call(["--workspace", str(ws), "--blood", compiler, "--json", "--indent", "0"])
        self.assertEqual(code, 0)
        doc = json.loads(out.strip())
        self.assertEqual(doc["schema"], "bloodline-size/1")
        self.assertTrue(doc["ok"])
        self.assertEqual(doc["entry"], "api.main")
        self.assertTrue(doc["release"])
        self.assertEqual(doc["binary"]["bytes"], 8192)
        self.assertEqual(doc["binary"]["sha256"], hashlib.sha256(b"\0" * 8192).hexdigest())
        self.assertEqual(doc["toolchain"], {"active": "0.0.25", "pinned": "0.0.25", "matches": True,
                                           "reported": "blood 0.0.25 (store vintage #fake)"})
        self.assertEqual(doc["addons"]["installed"], [])
        self.assertEqual(doc["threshold"]["status"], "unset")
        self.assertFalse(doc["build"]["kept"])
        self.assertEqual(doc["build"]["command"][1:5], ["build", "api.main", "--release", "-o"])
        self.assertFalse(Path(doc["binary"]["path"]).exists(), "the temp output must be cleaned up")

    def test_over_budget_exits_one_and_names_the_overage(self):
        ws = workspace(self.root)
        compiler, _ = fake_compiler(self.root, count=4096)
        code, out, _ = call(["--workspace", str(ws), "--blood", compiler, "--json", "--max-bytes", "1024"])
        doc = json.loads(out)
        self.assertEqual(code, 1)
        self.assertFalse(doc["ok"])
        self.assertEqual((doc["threshold"]["status"], doc["threshold"]["over_bytes"]), ("fail", 3072))

    def test_named_binary_is_kept_and_reported_relative_to_the_workspace(self):
        ws = workspace(self.root)
        (ws / "bin").mkdir()
        compiler, _ = fake_compiler(self.root)
        code, out, _ = call(["--workspace", str(ws), "--blood", compiler, "--json", "--binary", "bin/server"])
        self.assertEqual(code, 0)
        doc = json.loads(out)
        self.assertTrue(doc["build"]["kept"])
        self.assertEqual(doc["binary"]["path"], os.path.join("bin", "server"))
        self.assertTrue((ws / "bin" / "server").is_file())

    def test_named_binary_in_a_missing_directory_is_refused(self):
        ws = workspace(self.root)
        compiler, _ = fake_compiler(self.root)
        code, _, err = call(["--workspace", str(ws), "--blood", compiler, "--binary", "nowhere/server"])
        self.assertEqual(code, 2)
        self.assertIn("cannot write the artifact", err)
        self.assertFalse((ws / "nowhere").exists())

    def test_build_failure_reports_the_compiler_line_and_cleans_up(self):
        ws = workspace(self.root)
        compiler, log = fake_compiler(self.root, body=BROKEN)
        scratch = self.root / "scratch"
        scratch.mkdir()
        real = tempfile.mkdtemp
        with mock.patch.object(size.tempfile, "mkdtemp",
                               lambda prefix=None: real(dir=str(scratch), prefix=prefix)):
            code, _, err = call(["--workspace", str(ws), "--blood", compiler])
        self.assertEqual(code, 2)
        self.assertIn("no such entry", err)
        self.assertEqual(list(scratch.iterdir()), [], "the failed build must not leave a scratch dir")
        self.assertTrue(log.is_file())

    def test_a_green_build_that_wrote_nothing_is_still_a_failure(self):
        ws = workspace(self.root)
        compiler, _ = fake_compiler(self.root, body=SILENT)
        code, out, err = call(["--workspace", str(ws), "--blood", compiler, "--json"])
        self.assertEqual(code, 2)
        self.assertIn("wrote no artifact", json.loads(out)["error"])
        self.assertEqual(err, "")

    def test_partial_addon_builds_are_flagged_in_text(self):
        ws = workspace(self.root)
        (ws / "bloodline" / "addon_receipts.blood").write_text("namespace bloodline.receipts\n")
        compiler, _ = fake_compiler(self.root)
        _, out, _ = call(["--workspace", str(ws), "--blood", compiler])
        self.assertIn("warning", out)
        self.assertIn("receipts", out)


class RunsFromAnywhere(unittest.TestCase):
    """The parent wires `bloodline-cli size` from the workspace root, and CI calls the script with a
    different cwd, so neither may depend on where the process started."""

    def test_entry_and_paths_resolve_without_being_told_the_workspace(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw), entry="sample.main", members=("bloodline", "sample"))
            compiler, _ = fake_compiler(Path(raw))
            previous = os.getcwd()
            try:
                os.chdir(root / "sample")
                code, out, _ = call(["--blood", compiler, "--json"])
            finally:
                os.chdir(previous)
            self.assertEqual(code, 0)
            doc = json.loads(out)
            self.assertEqual(doc["entry"], "sample.main")
            self.assertEqual(doc["workspace"], os.pardir, "reported relative to the calling directory")

    def test_the_script_runs_as_a_subprocess_against_a_temporary_workspace(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw))
            compiler, _ = fake_compiler(Path(raw))
            done = subprocess.run([sys.executable, "-B", SIZE, "--workspace", str(root),
                                   "--blood", compiler, "--json", "--max-bytes", "1048576"],
                                  cwd=str(Path(raw)), stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
            self.assertEqual((done.returncode, done.stderr), (0, ""))
            self.assertEqual(json.loads(done.stdout)["binary"]["bytes"], 4096)

    def test_negative_budget_and_missing_compiler_exit_two(self):
        with tempfile.TemporaryDirectory() as raw:
            root = workspace(Path(raw))
            compiler, _ = fake_compiler(Path(raw))
            code, _, err = call(["--workspace", str(root), "--blood", compiler, "--max-bytes", "-1"])
            self.assertEqual((code, "negative" in err), (2, True))
            code, _, err = call(["--workspace", str(root), "--blood", os.path.join(raw, "absent")])
            self.assertEqual((code, "could not run" in err), (2, True))

    def test_json_errors_keep_the_same_shape_as_json_success(self):
        with tempfile.TemporaryDirectory() as raw:
            compiler, _ = fake_compiler(Path(raw))
            code, out, err = call(["--workspace", os.path.join(raw, "nothing"), "--blood", compiler, "--json"])
            doc = json.loads(out)
            self.assertEqual(code, 2)
            self.assertEqual((doc["schema"], doc["ok"]), ("bloodline-size/1", False))
            self.assertIn("workspace.blood", doc["error"])
            self.assertIn("--workspace", doc["hint"])
            self.assertEqual(err, "")


if __name__ == "__main__":
    unittest.main(verbosity=2)
