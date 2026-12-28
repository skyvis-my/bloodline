#!/usr/bin/env python3
"""Tests for skills/bloodline/scripts/inspect_slices.py. Standard library only, offline.

Run:  python3 -B tests/inspect_slices_test.py

Every case builds a throwaway workspace of slice manifests the way slice.py writes them
(.bloodline/slices/<slice>.json, the id spread across 1 to 3 directories) under a temporary
directory and calls main() directly, so no Blood toolchain, network or database is touched.
Accepted runs are checked for deterministic bytes and for leaving the workspace untouched;
rejected runs must say why on stderr, print nothing on stdout, and change nothing. One subprocess
run confirms the CLI contract.
"""

import contextlib
import importlib.util
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPT = HERE.parent / "skills" / "bloodline" / "scripts" / "inspect_slices.py"

spec = importlib.util.spec_from_file_location("bloodline_inspect_slices", SCRIPT)
inspect_slices = importlib.util.module_from_spec(spec)
spec.loader.exec_module(inspect_slices)

PARTS = ("rules", "handler", "contract", "routes", "tests")


def sources_for(stem):
    return ["api/{0}_{1}.blood".format(stem, part) for part in PARTS]


INVOICES = sources_for("finance_invoices")
HEALTH = sources_for("ops_health")[:1] + sources_for("ops_health")[-1:]
SOURCES = INVOICES + HEALTH


def invoices(**overrides):
    """A valid finance/invoices manifest as slice.py writes it, with fields replaced or deleted."""
    document = {"slice": "finance/invoices",
                "files": [INVOICES[1], INVOICES[0], INVOICES[4]],
                "commands": ["approve", "dispatch"],
                "routes": [{"method": "POST", "path": "/finance/invoices/{id}/approve"},
                           {"method": "GET", "path": "/finance/invoices"},
                           {"method": "POST", "path": "/finance/invoices"}],
                "test_filter": "finance invoices"}
    for key, value in overrides.items():
        if value is None:
            document.pop(key, None)
        else:
            document[key] = value
    return document


def health(**overrides):
    document = {"slice": "ops/health", "files": HEALTH, "commands": [],
                "routes": [{"method": "GET", "path": "/ops/health"}], "test_filter": "ops health",
                "namespace": "api.ops_health", "mount": "/ops/health", "contracts": True}
    document.update(overrides)
    return document


def build(tmp, documents, sources=SOURCES):
    """Lay out a workspace: api sources per slice, plus .bloodline/slices/<location> per document."""
    root = Path(tmp)
    for relative in sources:
        target = root / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("// " + relative + "\n", encoding="utf-8")
    for location, document in documents.items():
        path = root / inspect_slices.SLICES_DIR / location
        path.parent.mkdir(parents=True, exist_ok=True)
        text = document if isinstance(document, str) else json.dumps(document)
        path.write_text(text + "\n", encoding="utf-8")
    return root


def invoke(root, *argv):
    """Run main() with --root, returning (exit code, stdout, stderr) without printing anywhere."""
    out, err = io.StringIO(), io.StringIO()
    code = 0
    try:
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = inspect_slices.main(("--root", str(root)) + argv)
    except SystemExit as exit:
        code = exit.code
    return code, out.getvalue(), err.getvalue()


def state(root):
    return {path.relative_to(root).as_posix(): path.read_bytes()
            for path in sorted(root.rglob("*")) if path.is_file()}


def report(root, *argv):
    """An accepted run: fail unless stdout is one parseable inventory that changed no file."""
    before = state(root)
    code, out, err = invoke(root, *argv)
    assert code == 0, "exit {0}: {1}".format(code, err)
    assert state(root) == before, "a read changed the workspace"
    return json.loads(out)


class TempWorkspace(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)

    def workspace(self, documents, sources=SOURCES):
        return build(self.tmp.name, documents, sources)


class Inventory(TempWorkspace):
    def test_fields_of_one_slice(self):
        root = self.workspace({"finance/invoices.json": invoices(), "ops/health.json": health()})
        payload = report(root, "finance/invoices")
        self.assertEqual(payload["schema"], "bloodline-slices/1")
        self.assertEqual(payload["root"], str(Path(str(root)).resolve()))
        self.assertEqual(payload["slice_count"], 1)
        record, = payload["slices"]
        self.assertEqual(sorted(record), ["commands", "files", "manifest", "routes", "slice",
                                         "test_filter"])
        self.assertEqual(record["manifest"], ".bloodline/slices/finance/invoices.json")
        self.assertEqual(record["files"], ["api/finance_invoices_handler.blood",
                                          "api/finance_invoices_rules.blood",
                                          "api/finance_invoices_tests.blood"])
        self.assertEqual(record["commands"], ["approve", "dispatch"])
        self.assertEqual(record["test_filter"], "finance invoices")

    def test_optional_fields_are_carried_through(self):
        payload = report(self.workspace({"ops/health.json": health()}), "ops/health")
        record = payload["slices"][0]
        self.assertEqual((record["namespace"], record["mount"], record["contracts"]),
                         ("api.ops_health", "/ops/health", True))

    def test_every_slice_without_a_name(self):
        payload = report(self.workspace({"finance/invoices.json": invoices(),
                                        "ops/health.json": health()}))
        self.assertEqual(payload["slice_count"], 2)
        self.assertEqual([s["slice"] for s in payload["slices"]], ["finance/invoices", "ops/health"])

    def test_one_and_three_segment_ids_are_locations_too(self):
        eu = invoices(slice="finance/invoices/eu", routes=[{"method": "GET",
                                                           "path": "/finance/invoices/eu"}],
                      commands=[], test_filter="finance invoices eu",
                      files=sources_for("finance_invoices_eu")[:1])
        single = invoices(slice="billing", files=sources_for("billing")[:1], commands=[],
                          routes=[{"method": "GET", "path": "/billing"}], test_filter="billing")
        root = self.workspace({"finance/invoices/eu.json": eu, "billing.json": single},
                              sources=sources_for("finance_invoices_eu") + sources_for("billing"))
        payload = report(root)
        self.assertEqual([s["slice"] for s in payload["slices"]], ["billing", "finance/invoices/eu"])
        self.assertEqual(payload["slices"][1]["manifest"], ".bloodline/slices/finance/invoices/eu.json")
        self.assertEqual(report(root, "finance/invoices/eu")["slice_count"], 1)

    def test_routes_sorted_by_path_then_method(self):
        payload = report(self.workspace({"finance/invoices.json": invoices()}), "finance/invoices")
        self.assertEqual([(r["method"], r["path"]) for r in payload["slices"][0]["routes"]],
                         [("GET", "/finance/invoices"), ("POST", "/finance/invoices"),
                          ("POST", "/finance/invoices/{id}/approve")])

    def test_method_case_is_normalized(self):
        document = invoices(routes=[{"method": "post", "path": "/finance/invoices"}])
        payload = report(self.workspace({"finance/invoices.json": document}), "finance/invoices")
        self.assertEqual(payload["slices"][0]["routes"], [{"method": "POST", "path": "/finance/invoices"}])

    def test_bytes_are_identical_across_runs(self):
        root = self.workspace({"finance/invoices.json": invoices(), "ops/health.json": health()})
        self.assertEqual(invoke(root)[1], invoke(root)[1])

    def test_creation_order_does_not_change_output(self):
        with tempfile.TemporaryDirectory() as other:
            forward = self.workspace({"finance/invoices.json": invoices(), "ops/health.json": health()})
            reverse = build(other, {"ops/health.json": health(), "finance/invoices.json": invoices()})
            self.assertEqual(report(forward)["slices"], report(reverse)["slices"])

    def test_no_manifests_is_an_empty_inventory(self):
        payload = report(self.workspace({}))
        self.assertEqual((payload["slices"], payload["slice_count"]), ([], 0))

    def test_binary_sources_are_still_inventory(self):
        document = invoices(files=[INVOICES[0]])
        root = self.workspace({"finance/invoices.json": document}, sources=[INVOICES[0]])
        (root / INVOICES[0]).write_bytes(b"\xff\x00\xfe")
        self.assertEqual(report(root)["slice_count"], 1)

    def test_empty_lists_are_valid(self):
        document = invoices(files=[], routes=[], commands=[])
        payload = report(self.workspace({"finance/invoices.json": document}, sources=()))
        self.assertEqual(payload["slices"][0]["files"], [])
        self.assertEqual(payload["slices"][0]["routes"], [])
        self.assertEqual(payload["slices"][0]["commands"], [])

    def test_root_and_options_routes(self):
        document = invoices(routes=[{"method": "GET", "path": "/"},
                                    {"method": "OPTIONS", "path": "/finance/invoices"}])
        payload = report(self.workspace({"finance/invoices.json": document}), "finance/invoices")
        self.assertEqual(payload["slices"][0]["routes"],
                         [{"method": "GET", "path": "/"}, {"method": "OPTIONS", "path": "/finance/invoices"}])


class HumanReadable(TempWorkspace):
    def setUp(self):
        super().setUp()
        self.root = self.workspace({"finance/invoices.json": invoices(), "ops/health.json": health()})

    def test_routes_lines_name_the_slice(self):
        code, out, err = invoke(self.root, "--routes")
        self.assertEqual((code, err), (0, ""))
        self.assertEqual(out.splitlines(),
                         ["GET /finance/invoices  (finance/invoices)",
                          "POST /finance/invoices  (finance/invoices)",
                          "POST /finance/invoices/{id}/approve  (finance/invoices)",
                          "GET /ops/health  (ops/health)"])

    def test_routes_for_one_slice_only(self):
        code, out, _ = invoke(self.root, "ops/health", "--routes")
        self.assertEqual((code, out.splitlines()), (0, ["GET /ops/health  (ops/health)"]))

    def test_filter_prints_only_the_blood_test_keyword(self):
        code, out, _ = invoke(self.root, "finance/invoices", "--filter")
        self.assertEqual((code, out.splitlines()), (0, ["finance invoices"]))

    def test_filter_for_every_slice_one_per_line(self):
        code, out, _ = invoke(self.root, "--filter")
        self.assertEqual((code, out.splitlines()), (0, ["finance invoices", "ops health"]))

    def test_routes_and_filter_are_alternatives(self):
        code, out, err = invoke(self.root, "--routes", "--filter")
        self.assertEqual((code, out), (2, ""))
        self.assertIn("not allowed with argument", err)

    def test_slice_positional_may_follow_a_flag(self):
        code, out, _ = invoke(self.root, "--filter", "ops/health")
        self.assertEqual((code, out.splitlines()), (0, ["ops health"]))

    def test_relative_root(self):
        previous = os.getcwd()
        out, err = io.StringIO(), io.StringIO()
        try:
            os.chdir(self.root)
            with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
                code = inspect_slices.main(("--root", ".", "--filter"))
        finally:
            os.chdir(previous)
        self.assertEqual(err.getvalue(), "")
        self.assertEqual((code, out.getvalue().splitlines()), (0, ["finance invoices", "ops health"]))

    def test_empty_workspace_prints_nothing(self):
        with tempfile.TemporaryDirectory() as other:
            root = build(other, {})
            for argv in (("--routes",), ("--filter",)):
                with self.subTest(argv=argv):
                    self.assertEqual(invoke(root, *argv), (0, "", ""))


class BadUsage(TempWorkspace):
    def test_root_must_be_a_directory(self):
        root = self.workspace({"finance/invoices.json": invoices()})
        code, out, err = invoke(root / INVOICES[0], "--routes")
        self.assertEqual((code, out), (2, ""))
        self.assertIn("is not a directory", err)

    def test_missing_root(self):
        code, _, err = invoke(self.root / "nowhere")
        self.assertEqual(code, 2)
        self.assertIn("is not a directory", err)

    def test_slice_argument_shape(self):
        root = self.workspace({"finance/invoices.json": invoices()})
        for bad in ("invoices/extra/deeper/still", "Finance/invoices", "finance//x", "a/x",
                    "api/invoices", "guard", "", "finance/x y"):
            with self.subTest(slice=bad):
                code, out, err = invoke(root, bad)
                self.assertEqual((code, out), (2, ""))
                self.assertRegex(err, "path segments|reserved name|printable characters")

    def test_a_dot_instead_of_a_root_is_a_slice(self):
        root = self.workspace({"finance/invoices.json": invoices()})
        code, out, err = invoke(root, ".")
        self.assertEqual((code, out), (2, ""))
        self.assertIn("must be 1 to 3 path segments", err)

    def test_unknown_slice_is_a_failure_not_an_empty_inventory(self):
        root = self.workspace({"finance/invoices.json": invoices()})
        code, out, err = invoke(root, "finance/orders")
        self.assertEqual((code, out), (1, ""))
        self.assertIn("no manifest declares slice 'finance/orders'", err)


class Rejections(TempWorkspace):
    """One workspace per defect: it must be named on stderr, with no inventory and no writes."""

    def assert_rejected(self, documents, pattern, *argv, sources=SOURCES):
        root = self.workspace(documents, sources=sources)
        before = state(root)
        code, out, err = invoke(root, *argv)
        self.assertEqual(code, 1, "accepted: " + out)
        self.assertEqual(out, "")
        self.assertIn("inspect_slices.py: ", err)
        self.assertRegex(err, pattern)
        self.assertEqual(state(root), before, "a rejected run changed the workspace")

    def one(self, **overrides):
        return {"finance/invoices.json": invoices(**overrides)}

    def test_missing_field(self):
        for field in ("slice", "files", "commands", "routes", "test_filter"):
            with self.subTest(field=field):
                self.assert_rejected(self.one(**{field: None}),
                                     "must be slice files commands routes test_filter.*missing " + field)

    def test_unexpected_field(self):
        self.assert_rejected(self.one(owners=["team-a"]), "unexpected owners")

    def test_manifest_is_not_an_object(self):
        self.assert_rejected({"finance/invoices.json": "[1, 2]"}, "must be a JSON object")

    def test_manifest_is_not_json(self):
        self.assert_rejected({"finance/invoices.json": "slice = finance/invoices"},
                             "unreadable manifest")

    def test_slice_id_disagrees_with_its_location(self):
        self.assert_rejected(self.one(slice="finance/billing"), "ambiguous with the slice name")

    def test_slice_id_shape(self):
        for bad in ("finance/invoices/eu/x", "Finance/invoices", "finance/Invoices", "finance//x",
                    "a/b", "api/invoices", "guard"):
            with self.subTest(slice=bad):
                self.assert_rejected(self.one(slice=bad), "path segments|reserved name")

    def test_optional_fields_must_agree_with_the_slice(self):
        for field, bad in (("namespace", "api.invoices"), ("mount", "/invoices"), ("contracts", "yes")):
            with self.subTest(field=field):
                self.assert_rejected({"ops/health.json": health(**{field: bad})},
                                     field if field != "contracts" else "contracts must be true or false")

    def test_two_manifests_claim_one_slice(self):
        self.assert_rejected({"finance/invoices.json": invoices(), "finance/billing.json": invoices()},
                             r"both claim slice 'finance/invoices'")

    def test_two_slices_register_one_route(self):
        clash = health(routes=[{"method": "GET", "path": "/finance/invoices"}])
        self.assert_rejected({"finance/invoices.json": invoices(), "ops/health.json": clash},
                             "both register GET /finance/invoices")

    def test_a_broken_sibling_invalidates_a_named_read(self):
        broken = health(commands="blood check")
        self.assert_rejected({"finance/invoices.json": invoices(), "ops/health.json": broken},
                             "commands must be a list", "finance/invoices")

    def test_manifest_location_depth_and_case(self):
        for location in ("finance/inner/deeper/beyond.json", "Finance/invoices.json",
                         "finance/Invoices.json", "finance/x.bak.json"):
            with self.subTest(location=location):
                self.assert_rejected({location: invoices()}, "must be .bloodline/slices/")

    def test_symlinked_manifest_is_refused(self):
        root = self.workspace({}, sources=[INVOICES[0]])
        elsewhere = Path(self.tmp.name) / "elsewhere.json"
        elsewhere.write_text(json.dumps(invoices()) + "\n", encoding="utf-8")
        leaf = root / inspect_slices.SLICES_DIR / "finance"
        leaf.mkdir(parents=True, exist_ok=True)
        (leaf / "invoices.json").symlink_to(elsewhere)
        code, out, err = invoke(root)
        self.assertEqual((code, out), (1, ""))
        self.assertIn("a symlinked manifest is not a slice record", err)

    def test_missing_or_unusable_source_file(self):
        for bad in ("api/gone.blood", "api", "/etc/hosts", "../outside.blood", "./api/invoices.blood",
                    "api//invoices.blood", "api/invoices.blood/", "api\\invoices.blood",
                    "api/.hidden.blood", "api/in voices.blood"):
            with self.subTest(file=bad):
                self.assert_rejected(self.one(files=[bad]),
                                     "file path|not a regular file|relative to the workspace root")

    def test_file_entries_must_be_paths(self):
        self.assert_rejected(self.one(files=INVOICES[0]), "files must be a list")
        self.assert_rejected(self.one(files=[{"path": INVOICES[0]}]), "must be a string")
        self.assert_rejected(self.one(files=[INVOICES[0], INVOICES[0]]), "files repeats a path")

    def test_route_shapes(self):
        self.assert_rejected(self.one(routes={"GET": "/x"}), "routes must be a list")
        for bad in ("GET /x", {"method": "GET"}, {"method": "GET", "path": "/x", "handler": "index"},
                    [{"method": "GET", "path": "/x"}]):
            with self.subTest(route=bad):
                self.assert_rejected(self.one(routes=[bad]), "must be an object with exactly")

    def test_route_method(self):
        for bad in ("FETCH", "TRACE", "post ", 7, "", "P OST"):
            with self.subTest(method=bad):
                self.assert_rejected(self.one(routes=[{"method": bad, "path": "/finance/invoices"}]),
                                     "route method|must be a string|printable characters")

    def test_route_path(self):
        for bad in ("finance/invoices", "//", "/finance//invoices", "/finance/invoices/",
                    "/finance/{Id}", "/finance/{id", "/finance/a b", "/finance/invoices?x=1",
                    "/finance/invoices#top", "", "  "):
            with self.subTest(path=bad):
                self.assert_rejected(self.one(routes=[{"method": "GET", "path": bad}]),
                                     "route path|must be a string|printable characters")

    def test_duplicate_route(self):
        self.assert_rejected(self.one(routes=[{"method": "GET", "path": "/a"},
                                             {"method": "get", "path": "/a"}]),
                             "registers the same method and path twice")

    def test_commands_must_be_plain_steps(self):
        for bad in (["approve\ndispatch"], ["  approve"], [""], [7], ["approve", "approve"]):
            with self.subTest(commands=bad):
                self.assert_rejected(self.one(commands=bad), "command|repeats|printable")

    def test_test_filter_shape(self):
        for bad in ("", "-k", "  finance  ", "two\nlines", 4, True, "x" * 129):
            with self.subTest(test_filter=bad):
                self.assert_rejected(self.one(test_filter=bad), "test_filter|printable")

    def test_slices_path_is_not_a_directory(self):
        root = self.workspace({})
        (root / ".bloodline").mkdir()
        (root / inspect_slices.SLICES_DIR).write_text("not a directory\n", encoding="utf-8")
        code, out, err = invoke(root)
        self.assertEqual((code, out), (1, ""))
        self.assertIn("exists and is not a directory", err)


class ReadOnly(TempWorkspace):
    def test_nothing_is_written_for_any_mode(self):
        root = self.workspace({"finance/invoices.json": invoices(), "ops/health.json": health()})
        before = state(root)
        for argv in ((), ("--routes",), ("--filter",), ("finance/invoices",), ("finance/missing",),
                     ("finance/invoices", "--filter"), ("ops/health", "--routes")):
            invoke(root, *argv)
        self.assertEqual(state(root), before)


class CommandLine(TempWorkspace):
    def run_script(self, root, *argv):
        return subprocess.run([sys.executable, "-B", str(SCRIPT), "--root", str(root)] + list(argv),
                              capture_output=True, text=True)

    def test_exit_codes_and_streams_through_the_shell(self):
        root = self.workspace({"finance/invoices.json": invoices()})
        done = self.run_script(root, "--filter")
        self.assertEqual((done.returncode, done.stdout.splitlines(), done.stderr),
                         (0, ["finance invoices"], ""))

        (root / inspect_slices.SLICES_DIR / "finance" / "billing.json").write_text(
            json.dumps(invoices()) + "\n", encoding="utf-8")
        done = self.run_script(root)
        self.assertEqual((done.returncode, done.stdout), (1, ""))
        self.assertIn("both claim slice", done.stderr)

    def test_generated_manifest_shape(self):
        """The exact document slice.py writes, checked without running the Blood toolchain."""
        generated = {"slice": "finance/invoices", "files": INVOICES, "commands": ["approve"],
                     "routes": [{"method": "GET", "path": "/finance/invoices"},
                                {"method": "POST", "path": "/finance/invoices/{id}/approve"}],
                     "test_filter": "finance invoices", "namespace": "api.finance_invoices",
                     "mount": "/finance/invoices", "contracts": True}
        root = self.workspace({"finance/invoices.json": json.dumps(generated, indent=2)})
        record, = report(root)["slices"]
        self.assertEqual(record["files"], sorted(INVOICES))
        self.assertEqual(record["mount"], "/finance/invoices")

    def test_help_exits_zero(self):
        done = subprocess.run([sys.executable, "-B", str(SCRIPT), "--help"],
                              capture_output=True, text=True)
        self.assertEqual(done.returncode, 0)
        self.assertIn("--root ROOT", done.stdout)
        self.assertIn("--routes", done.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
