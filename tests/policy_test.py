#!/usr/bin/env python3
"""Tests for tools/policy.py. Standard library only.

Run:  python3 -B tests/policy_test.py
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

HERE = os.path.dirname(os.path.abspath(__file__))
POLICY = os.path.join(os.path.dirname(HERE), "tools", "policy.py")


def _load():
    spec = importlib.util.spec_from_file_location("bloodline_policy", POLICY)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


policy = _load()


# --- document builders mirroring bloodline/schema.blood output -------------------------------

def public():
    return {"x-bloodline-guarded": False, "responses": {"2XX": {"description": "Success"}}}


def guarded():
    return {"x-bloodline-guarded": True, "responses": {"403": {"description": "Denied"}}}


def marker(value):
    return {"x-bloodline-guarded": value, "responses": {}}


def unmarked():
    return {"responses": {}}


def doc(paths, version="3.1.0"):
    return {"openapi": version, "info": {"title": "Bloodline API", "version": "1"}, "paths": paths}


def analyze(document, allowlist_text):
    allow, allow_errors = policy.parse_allowlist(allowlist_text)
    return policy.build_report(document, allow, allow_errors, "test-openapi", "test-allowlist")


def codes(report):
    return [(f["code"], f["method"], f["path"]) for f in report["findings"]]


class AllowlistParse(unittest.TestCase):
    def test_comments_blank_and_case_normalization(self):
        entries, errors = policy.parse_allowlist(
            "# reviewed\n\nget /health\n  POST /users  \nGET /orders/{id}\n")
        self.assertEqual(errors, [])
        self.assertEqual(entries, {("GET", "/health"), ("POST", "/users"), ("GET", "/orders/{id}")})

    def test_wrong_field_count(self):
        _, errors = policy.parse_allowlist("GET /a extra\nOnlyOne")
        self.assertEqual([e["line"] for e in errors], [1, 2])
        self.assertIn("field(s)", errors[0]["reason"])

    def test_unknown_method(self):
        _, errors = policy.parse_allowlist("FETCH /a")
        self.assertEqual(errors[0]["reason"], "unknown method 'FETCH'")

    def test_path_requires_leading_slash(self):
        _, errors = policy.parse_allowlist("GET health")
        self.assertEqual(errors[0]["reason"], "path must start with '/'")

    def test_duplicate_entry_flagged(self):
        entries, errors = policy.parse_allowlist("GET /a\nget /a")
        self.assertEqual(entries, {("GET", "/a")})
        self.assertIn("duplicate of line 1", errors[0]["reason"])


class OpenapiParse(unittest.TestCase):
    def test_happy_marks_guarded_flags(self):
        document = doc({"/health": {"get": public()}, "/orders/{id}": {"get": guarded()}})
        operations, invalid, errors = policy.parse_openapi(document)
        self.assertEqual(errors, [])
        self.assertEqual(invalid, set())
        self.assertEqual(operations, {("GET", "/health"): False, ("GET", "/orders/{id}"): True})

    def test_missing_marker_is_ambiguous(self):
        operations, invalid, errors = policy.parse_openapi(doc({"/x": {"post": unmarked()}}))
        self.assertEqual(operations, {})
        self.assertEqual(invalid, {("POST", "/x")})
        self.assertEqual(errors[0]["code"], "access_metadata")
        self.assertIn(policy.GUARD_KEY, errors[0]["detail"])

    def test_non_boolean_marker_variants(self):
        for bad in ("false", 1, 0, None, [True]):
            with self.subTest(value=bad):
                operations, invalid, errors = policy.parse_openapi(doc({"/x": {"get": marker(bad)}}))
                self.assertEqual(operations, {})
                self.assertEqual(invalid, {("GET", "/x")})
                self.assertIn("boolean", errors[0]["detail"])

    def test_operation_not_object(self):
        _, invalid, errors = policy.parse_openapi(doc({"/x": {"get": "nope"}}))
        self.assertEqual(invalid, {("GET", "/x")})
        self.assertEqual(errors[0]["code"], "access_metadata")

    def test_reserved_and_extension_keys_are_not_operations(self):
        document = doc({"/x": {"get": public(), "summary": "read", "description": "d",
                                "servers": [], "parameters": [], "$ref": "#/a", "x-custom": {}}})
        operations, invalid, errors = policy.parse_openapi(document)
        self.assertEqual(operations, {("GET", "/x"): False})
        self.assertEqual((invalid, errors), (set(), []))

    def test_unknown_method_key_is_structure_error(self):
        _, _, errors = policy.parse_openapi(doc({"/x": {"foo": public()}}))
        self.assertEqual(errors[0]["code"], "openapi_structure")
        self.assertIn("not an HTTP method", errors[0]["detail"])

    def test_non_template_path_key(self):
        _, _, errors = policy.parse_openapi(doc({"x": {"get": public()}}))
        self.assertEqual(errors[0]["code"], "openapi_structure")

    def test_path_item_not_object(self):
        _, _, errors = policy.parse_openapi(doc({"/x": "oops"}))
        self.assertEqual(errors[0]["code"], "openapi_structure")

    def test_missing_paths(self):
        self.assertEqual(policy.parse_openapi({"openapi": "3.1.0"})[2][0]["detail"],
                         "document has no 'paths' object")

    def test_paths_not_object(self):
        self.assertEqual(policy.parse_openapi({"openapi": "3.1.0", "paths": []})[2][0]["detail"],
                         "'paths' is not a JSON object")

    def test_root_not_object(self):
        _, _, errors = policy.parse_openapi([1, 2, 3])
        self.assertEqual(errors[0]["detail"], "document root is not a JSON object")


class PolicyEvaluate(unittest.TestCase):
    def test_clean_allowlist_passes(self):
        document = doc({"/health": {"get": public()}, "/orders/{id}": {"get": guarded(), "post": guarded()}})
        report = analyze(document, "GET /health\n")
        self.assertTrue(report["ok"], codes(report))
        self.assertEqual(report["findings"], [])
        self.assertEqual(report["counts"]["public"], 1)
        self.assertEqual(report["counts"]["guarded"], 2)

    def test_guarded_route_not_in_allowlist_is_fine(self):
        document = doc({"/private": {"post": guarded()}})
        report = analyze(document, "")
        self.assertTrue(report["ok"], codes(report))

    def test_unreviewed_public_path(self):
        document = doc({"/health": {"get": public()}, "/admin": {"get": public()}})
        report = analyze(document, "GET /health\n")
        self.assertIn(("public_unlisted", "GET", "/admin"), codes(report))

    def test_method_drift_on_reviewed_path(self):
        document = doc({"/users": {"get": public(), "post": public(), "delete": public()}})
        report = analyze(document, "GET /users\nPOST /users\n")
        self.assertEqual(codes(report), [("method_drift", "DELETE", "/users")])

    def test_stale_exception_removed_route(self):
        document = doc({"/health": {"get": public()}})
        report = analyze(document, "GET /health\nGET /gone\nDELETE /renamed/{id}\n")
        self.assertEqual(sorted(codes(report)),
                         sorted([("stale_exception", "GET", "/gone"),
                                 ("stale_exception", "DELETE", "/renamed/{id}")]))

    def test_stale_exception_now_guarded(self):
        document = doc({"/orders/{id}": {"get": guarded()}})
        report = analyze(document, "GET /orders/{id}\n")
        self.assertFalse(report["ok"])
        finding = report["findings"][0]
        self.assertEqual(finding["code"], "stale_exception")
        self.assertTrue(finding["guarded"])
        self.assertIn("guarded", finding["detail"])

    def test_ambiguous_metadata_never_counted_as_public(self):
        document = doc({"/x": {"get": unmarked()}, "/y": {"get": marker("true")}})
        report = analyze(document, "")
        self.assertEqual(report["counts"]["public"], 0)
        self.assertEqual(report["counts"]["ambiguous_metadata"], 2)
        self.assertEqual({c for c, _, _ in codes(report)}, {"access_metadata"})

    def test_allowlist_entry_on_ambiguous_route_not_doubled(self):
        document = doc({"/x": {"get": unmarked()}})
        report = analyze(document, "GET /x\n")
        self.assertEqual([c for c, _, _ in codes(report)], ["access_metadata"])
        row = [r for r in report["operations"] if r["path"] == "/x"][0]
        self.assertEqual((row["status"], row["reviewed"]), ("ambiguous", True))

    def test_allowlist_invalid_surfaces(self):
        document = doc({"/health": {"get": public()}})
        report = analyze(document, "GET /health\nBADLINE\n")
        self.assertEqual(codes(report), [("allowlist_invalid", "", "")])

    def test_deterministic_ordering(self):
        document = doc({"/b": {"get": public()}, "/a": {"get": public()},
                        "/c": {"get": public()}})
        report = analyze(document, "")
        self.assertEqual(codes(report), [("public_unlisted", "GET", "/a"),
                                         ("public_unlisted", "GET", "/b"),
                                         ("public_unlisted", "GET", "/c")])
        self.assertEqual([r["path"] for r in report["operations"]], ["/a", "/b", "/c"])

    def test_operations_rows_cover_all_three_sources(self):
        document = doc({"/x": {"get": public(), "post": guarded()}, "/y": {"get": unmarked()}})
        report = analyze(document, "GET /x\nPOST /x\nDELETE /gone\n")
        rows = {(r["method"], r["path"]): r["status"] for r in report["operations"]}
        self.assertEqual(rows[("GET", "/x")], "reviewed-public")
        self.assertEqual(rows[("POST", "/x")], "guarded-stale")
        self.assertEqual(rows[("GET", "/y")], "ambiguous")
        self.assertEqual(rows[("DELETE", "/gone")], "stale-exception")

    def test_empty_document_and_allowlist_pass(self):
        report = analyze(doc({}), "")
        self.assertTrue(report["ok"], codes(report))
        self.assertEqual(report["counts"]["operations"], 0)

    def test_count_consistency(self):
        document = doc({"/h": {"get": public()}, "/g": {"post": guarded()}, "/d": {"delete": public()}})
        report = analyze(document, "GET /h\n")
        counts = report["counts"]
        self.assertEqual(counts["total_findings"], sum(counts["by_code"].values()))
        self.assertEqual(counts["operations"], counts["public"] + counts["guarded"])
        self.assertEqual(counts["public"], 2)


class RenderText(unittest.TestCase):
    def test_text_report_has_verdict_and_lines(self):
        document = doc({"/health": {"get": public()}, "/admin": {"post": public()}})
        report = analyze(document, "GET /health\n")
        text = policy.render_text(report)
        self.assertIn("bloodline-policy: FAIL", text)
        self.assertIn("[public_unlisted] POST /admin", text)
        self.assertIn("reviewed entries", text)


class CommandLine(unittest.TestCase):
    def _run(self, argv, stdin=None):
        return subprocess.run([sys.executable, "-B", POLICY] + argv, input=stdin,
                              capture_output=True, text=True)

    def _write(self, name, content):
        handle = open(os.path.join(self.tmp, name), "w", encoding="utf-8")
        handle.write(content)
        handle.close()
        return os.path.join(self.tmp, name)

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="bloodline-policy-")

    def test_exit_zero_and_json_report(self):
        api = self._write("api.json", json.dumps(doc({"/health": {"get": public()}})))
        allow = self._write("allow.txt", "GET /health\n")
        result = self._run(["--openapi", api, "--allowlist", allow])
        self.assertEqual(result.returncode, 0, result.stderr)
        report = json.loads(result.stdout)
        self.assertTrue(report["ok"])
        self.assertEqual(report["schema"], policy.REPORT_SCHEMA)

    def test_exit_one_on_findings(self):
        api = self._write("api.json", json.dumps(doc({"/admin": {"get": public()}})))
        allow = self._write("allow.txt", "")
        result = self._run(["--openapi", api, "--allowlist", allow])
        self.assertEqual(result.returncode, 1)
        self.assertEqual(json.loads(result.stdout)["findings"][0]["code"], "public_unlisted")

    def test_reads_document_from_stdin_dash(self):
        allow = self._write("allow.txt", "GET /health\n")
        result = self._run(["--openapi", "-", "--allowlist", allow],
                           stdin=json.dumps(doc({"/health": {"get": public()}})))
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_indent_zero_is_single_line(self):
        api = self._write("api.json", json.dumps(doc({"/health": {"get": public()}})))
        allow = self._write("allow.txt", "GET /health\n")
        result = self._run(["--openapi", api, "--allowlist", allow, "--indent", "0"])
        self.assertEqual(len(result.stdout.strip().splitlines()), 1)

    def test_text_format_flag(self):
        api = self._write("api.json", json.dumps(doc({"/health": {"get": public()}})))
        allow = self._write("allow.txt", "GET /health\n")
        result = self._run(["--openapi", api, "--allowlist", allow, "--format", "text"])
        self.assertIn("bloodline-policy: PASS", result.stdout)

    def test_unparseable_document_is_usage_error(self):
        api = self._write("api.json", "{not json")
        allow = self._write("allow.txt", "GET /health\n")
        result = self._run(["--openapi", api, "--allowlist", allow])
        self.assertEqual(result.returncode, 2)
        self.assertEqual(json.loads(result.stdout)["error"]["kind"], "usage")

    def test_missing_allowlist_file_is_usage_error(self):
        api = self._write("api.json", json.dumps(doc({})))
        result = self._run(["--openapi", api, "--allowlist", os.path.join(self.tmp, "nope.txt")])
        self.assertEqual(result.returncode, 2)
        self.assertIn("cannot read allowlist", json.loads(result.stdout)["error"]["detail"])

    def test_missing_required_argument_exits_two(self):
        result = self._run(["--openapi", "-"])
        self.assertEqual(result.returncode, 2)


class MainInProcess(unittest.TestCase):
    def _capture(self, argv):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = policy.main(argv)
        return code, out.getvalue()

    def test_returns_exit_one_with_findings(self):
        with tempfile.TemporaryDirectory() as tmp:
            api = os.path.join(tmp, "a.json")
            allow = os.path.join(tmp, "a.txt")
            open(api, "w").write(json.dumps(doc({"/admin": {"get": public()}})))
            open(allow, "w").write("")
            code, text = self._capture(["--openapi", api, "--allowlist", allow])
            self.assertEqual(code, 1)
            self.assertFalse(json.loads(text)["ok"])

    def test_returns_exit_zero_when_clean(self):
        with tempfile.TemporaryDirectory() as tmp:
            api = os.path.join(tmp, "a.json")
            allow = os.path.join(tmp, "a.txt")
            open(api, "w").write(json.dumps(doc({"/health": {"get": public()}})))
            open(allow, "w").write("GET /health\n")
            code, text = self._capture(["--openapi", api, "--allowlist", allow])
            self.assertEqual(code, 0)
            self.assertTrue(json.loads(text)["ok"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
