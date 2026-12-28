#!/usr/bin/env python3
"""Tests for tools/explain.py. Standard library only, no network, no compiled Blood.

Run:  python3 -B tests/explain_test.py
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
EXPLAIN = os.path.join(os.path.dirname(HERE), "tools", "explain.py")


def _load():
    spec = importlib.util.spec_from_file_location("bloodline_explain", EXPLAIN)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


explain = _load()


def param(name, where="path", **extra):
    entry = {"name": name, "in": where}
    if where == "path":
        entry["required"] = True
    entry["schema"] = extra.pop("schema", {"type": "string"})
    entry.update(extra)
    return entry


def operation(guarded=False, parameters=(), **fields):
    entries = list(parameters) if isinstance(parameters, (list, tuple)) else parameters
    node = {"x-bloodline-guarded": guarded, "parameters": entries,
            "responses": {"2XX": {"description": "Success"}}}
    if guarded:
        node["responses"]["403"] = {"description": "Denied"}
    node.update(fields)
    return node


def document(paths, version="3.1.0"):
    return {"openapi": version, "info": {"title": "Bloodline API", "version": "1"}, "paths": paths}


def report(doc, method=None, path=None):
    return explain.explain(doc, method, path, "test")


def first(doc, method=None, path=None):
    result = report(doc, method, path)
    if len(result["matches"]) != 1:  # raised, not asserted: the suite must hold under -O
        raise AssertionError("expected one match, got {0!r}".format(result))
    return result["matches"][0]


# Mirrors what bloodline/schema.blood writes for a sample that mounts a public post_uint on /w and a
# guarded post_uint on /locked/{id}: the marker, the body cap, inline path parameters, and the standard
# response set. Serialized form is used for the command-line tests.
BLOODLINE_DOC = document({
    "/w": {"post": operation(False, **{"x-bloodline-max-body": 1024,
                                       "requestBody": {"required": True, "content": {
                                           "application/json": {"schema": {
                                               "type": "object", "required": ["n"],
                                               "properties": {"n": {"type": "integer", "minimum": 2,
                                                                     "maximum": 3}}}}}},
                                       "responses": {"2XX": {"description": "Success"},
                                                     "404": {"description": "Missing"},
                                                     "413": {"description": "Too large"},
                                                     "422": {"description": "Invalid"}}})},
    "/locked/{id}": {"post": operation(True, [param("id")], **{
        "x-bloodline-max-body": 4096,
        "requestBody": {"required": True, "content": {"application/json": {"schema": {
            "type": "object", "required": ["count"],
            "properties": {"count": {"type": "integer", "minimum": 1, "maximum": 2}}}}}},
        "responses": {"2XX": {"description": "Success"}, "403": {"description": "Denied"},
                      "404": {"description": "Missing"}, "422": {"description": "Invalid"}}})},
})
BLOODLINE_JSON = json.dumps(BLOODLINE_DOC, separators=(",", ":"))


def parsed(text):
    return json.loads(text)


class GeneratedDocument(unittest.TestCase):
    """The tool must read a real serializer output without warnings."""

    def setUp(self):
        self.doc = parsed(BLOODLINE_JSON)

    def test_index_explains_every_operation_cleanly(self):
        result = report(self.doc)
        self.assertTrue(result["ok"])
        self.assertEqual([m["path"] for m in result["matches"]], ["/locked/{id}", "/w"])
        self.assertEqual(result["operations"], 2)

    def test_marker_and_max_body_become_policy_and_cap(self):
        locked = first(self.doc, "POST", "/locked/42")
        self.assertEqual(locked["policy"], "guarded")
        self.assertEqual(locked["cap"], 4096)
        self.assertEqual(locked["params"],
                         [{"name": "id", "in": "path", "required": True, "type": "string"}])
        self.assertEqual(locked["problems"], [])

    def test_fields_the_serializer_does_not_emit_are_omitted(self):
        self.assertEqual(first(self.doc, "POST", "/w"),
                         {"method": "POST", "path": "/w", "params": [], "policy": "public", "cap": 1024,
                          "problems": []})

    def test_resolves_a_concrete_request_to_the_template(self):
        result = report(self.doc, "post", "/locked/17")
        self.assertTrue(result["ok"])
        self.assertEqual(result["query"],
                         {"method": "POST", "path": "/locked/17", "via": "concrete",
                          "captured": {"id": "17"}})
        self.assertEqual(result["matches"][0]["path"], "/locked/{id}")

    def test_public_route_is_not_reported_as_guarded(self):
        self.assertEqual(first(self.doc, "POST", "/w")["policy"], "public")

    def test_registered_template_rejects_an_unregistered_method(self):
        result = report(self.doc, "GET", "/w")
        self.assertEqual(result["error"]["kind"], "method_not_allowed")
        self.assertEqual(result["error"]["allowed"], ["POST"])
        self.assertEqual(result["matches"], [])


class FieldReading(unittest.TestCase):
    def summary(self, **fields):
        return first(document({"/x": {"get": operation(**fields)}}), "GET", "/x")

    def test_owner_is_read_from_the_extension(self):
        self.assertEqual(self.summary(**{"x-bloodline-owner": "billing"})["owner"], "billing")

    def test_empty_owner_is_kept_as_declared(self):
        self.assertEqual(self.summary(**{"x-bloodline-owner": ""})["owner"], "")

    def test_hooks_accepts_a_count(self):
        self.assertEqual(self.summary(**{"x-bloodline-hooks": 3})["hooks"], 3)

    def test_hooks_accepts_a_list_of_names(self):
        self.assertEqual(self.summary(**{"x-bloodline-hooks": ["audit", "sign"]})["hooks"],
                         ["audit", "sign"])

    def test_features_normalize_a_string_to_a_list(self):
        self.assertEqual(self.summary(**{"x-bloodline-features": "audit"})["features"], ["audit"])

    def test_features_keep_a_list_verbatim(self):
        self.assertEqual(self.summary(**{"x-bloodline-features": ["b", "a"]})["features"], ["b", "a"])

    def test_policy_string_wins_over_the_guard_marker(self):
        summary = self.summary(**{"x-bloodline-guarded": True, "x-bloodline-policy": "public"})
        self.assertEqual(summary["policy"], "public")

    def test_policy_string_is_case_insensitive(self):
        self.assertEqual(self.summary(**{"x-bloodline-policy": "Guarded"})["policy"], "guarded")

    def test_cap_alias_is_read_when_max_body_is_absent(self):
        self.assertEqual(self.summary(**{"x-bloodline-cap": 128})["cap"], 128)

    def test_max_body_alias_wins_over_cap(self):
        summary = self.summary(**{"x-bloodline-max-body": 4096, "x-bloodline-cap": 128})
        self.assertEqual(summary["cap"], 4096)

    def test_unreadable_owner_is_reported_not_invented(self):
        summary = self.summary(**{"x-bloodline-owner": 7})
        self.assertNotIn("owner", summary)
        self.assertIn("x-bloodline-owner is not a JSON string; owner omitted", summary["problems"])

    def test_unreadable_policy_is_reported(self):
        summary = self.summary(**{"x-bloodline-guarded": "true"})
        self.assertNotIn("policy", summary)
        self.assertIn("x-bloodline-guarded is not a JSON boolean; policy omitted", summary["problems"])

    def test_unknown_policy_value_is_reported(self):
        summary = self.summary(**{"x-bloodline-policy": "admin-only"})
        self.assertNotIn("policy", summary)
        self.assertIn("x-bloodline-policy is not 'guarded' or 'public'; policy omitted",
                      summary["problems"])

    def test_negative_cap_is_reported(self):
        summary = self.summary(**{"x-bloodline-max-body": -1})
        self.assertNotIn("cap", summary)
        self.assertIn("x-bloodline-max-body is not a non-negative JSON integer; cap omitted",
                      summary["problems"])

    def test_boolean_cap_is_not_read_as_one(self):
        self.assertNotIn("cap", self.summary(**{"x-bloodline-max-body": True}))

    def test_unreadable_hooks_and_features_are_reported(self):
        summary = self.summary(**{"x-bloodline-hooks": {"app": -1}, "x-bloodline-features": 5})
        self.assertEqual(len(summary["problems"]), 2)

    def test_hooks_accepts_a_level_breakdown(self):
        summary = self.summary(**{"x-bloodline-hooks": {"app": 0, "feature": 1, "route": 2}})
        self.assertEqual(summary["hooks"], {"app": 0, "feature": 1, "route": 2})

    def test_hooks_fall_back_to_the_middleware_block(self):
        summary = self.summary(**{"x-bloodline-middleware":
                                  {"checks": {"app": 0, "route": 1}, "hooks": {"app": 2, "route": 0}}})
        self.assertEqual(summary["hooks"], {"app": 2, "route": 0})

    def test_a_declared_but_unreadable_middleware_block_is_reported(self):
        summary = self.summary(**{"x-bloodline-middleware": {"hooks": "many"}})
        self.assertNotIn("hooks", summary)
        self.assertIn("x-bloodline-middleware hooks is neither a count, a list of names, nor a level "
                      "breakdown; hooks omitted", summary["problems"])

    def test_hooks_key_wins_over_the_middleware_block(self):
        summary = self.summary(**{"x-bloodline-hooks": 1,
                                  "x-bloodline-middleware": {"hooks": {"app": 9}}})
        self.assertEqual(summary["hooks"], 1)

    def test_an_empty_hook_list_means_no_hooks(self):
        summary = self.summary(**{"x-bloodline-hooks": []})
        self.assertEqual(summary["hooks"], [])

    def test_missing_marker_leaves_policy_unknown(self):
        node = operation()
        del node["x-bloodline-guarded"]
        summary = first(document({"/x": {"get": node}}), "GET", "/x")
        self.assertNotIn("policy", summary)
        self.assertEqual(summary["problems"],
                         ["operation has no x-bloodline-guarded or x-bloodline-policy marker; "
                          "policy unknown"])

    def test_other_extensions_pass_through(self):
        summary = self.summary(**{"x-bloodline-alias": "/y", "x-bloodline-revision": {"locked": True}})
        self.assertEqual(summary["extensions"],
                         {"x-bloodline-alias": "/y", "x-bloodline-revision": {"locked": True}})

    def test_non_bloodline_extensions_are_ignored(self):
        summary = self.summary(**{"x-internal": "keep-out", "operationId": "get_x"})
        self.assertNotIn("extensions", summary)

    def test_unreadable_metadata_flips_the_report(self):
        result = report(document({"/x": {"get": operation(**{"x-bloodline-owner": 1})}}), "GET", "/x")
        self.assertFalse(result["ok"])


class CurrentSerializerOutput(unittest.TestCase):
    """The metadata block ``bloodline/schema.blood`` writes today, end to end."""

    def setUp(self):
        node = operation(True, [param("id")], **{
            "x-bloodline-verified": True, "x-bloodline-protected": False,
            "x-bloodline-owner": "orders", "x-bloodline-max-body": 4096, "x-bloodline-field": "count",
            "x-bloodline-timeout-ms": 250,
            "x-bloodline-contract": {"versioned": True, "commands": False, "actions": 0, "arguments": 1},
            "x-bloodline-middleware": {"checks": {"app": 0, "feature": 1, "route": 2},
                                       "hooks": {"app": 0, "feature": 1, "route": 0}},
        })
        self.doc = document({"/orders/{id}": {"get": node, "post": operation(
            False, [], **{"x-bloodline-owner": "orders", "x-bloodline-max-body": 1024,
                          "x-bloodline-field": None})}})

    def test_owner_policy_and_cap_come_from_the_markers(self):
        summary = first(self.doc, "GET", "/orders/7")
        self.assertEqual((summary["owner"], summary["policy"], summary["cap"]),
                         ("orders", "guarded", 4096))
        self.assertEqual(summary["problems"], [])

    def test_hooks_are_read_from_the_middleware_breakdown(self):
        self.assertEqual(first(self.doc, "GET", "/orders/7")["hooks"],
                         {"app": 0, "feature": 1, "route": 0})

    def test_the_rest_of_the_block_is_passed_through(self):
        extensions = first(self.doc, "GET", "/orders/7")["extensions"]
        self.assertEqual(sorted(extensions), ["x-bloodline-contract", "x-bloodline-field",
                                             "x-bloodline-middleware", "x-bloodline-protected",
                                             "x-bloodline-timeout-ms", "x-bloodline-verified"])
        self.assertEqual(extensions["x-bloodline-timeout-ms"], 250)

    def test_hooks_do_not_leak_into_the_public_operation(self):
        summary = first(self.doc, "POST", "/orders/7")
        self.assertEqual((summary["owner"], summary["policy"], summary["cap"]), ("orders", "public", 1024))
        self.assertNotIn("hooks", summary)
        self.assertEqual(summary["extensions"]["x-bloodline-field"], None)

    def test_text_line_reads_like_the_inventory(self):
        text = explain.render_text(report(self.doc, "GET", "/orders/7")).splitlines()
        self.assertIn("  GET /orders/{id} orders guarded hooks={app=0,feature=1,route=0} timeout=250ms cap=4096 "
                      "params=id", "\n".join(text))


class Parameters(unittest.TestCase):
    def test_declared_order_is_kept(self):
        node = operation(parameters=[param("z", "query"), param("a", "header")])
        summary = first(document({"/x": {"get": node}}), "GET", "/x")
        self.assertEqual([p["name"] for p in summary["params"]], ["z", "a"])

    def test_path_parameters_default_to_required(self):
        node = operation(parameters=[{"name": "id", "in": "path", "schema": {"type": "string"}}])
        summary = first(document({"/x/{id}": {"get": node}}), "GET", "/x/1")
        self.assertTrue(summary["params"][0]["required"])

    def test_query_parameters_default_to_optional(self):
        summary = first(document({"/x": {"get": operation(parameters=[
            {"name": "page", "in": "query", "schema": {"type": "integer"}}])}}), "GET", "/x")
        self.assertEqual(summary["params"],
                         [{"name": "page", "in": "query", "required": False, "type": "integer"}])

    def test_union_types_are_rendered_with_a_bar(self):
        summary = first(document({"/x": {"get": operation(parameters=[
            param("v", "query", schema={"type": ["string", "null"]})])}}), "GET", "/x")
        self.assertEqual(summary["params"][0]["type"], "string|null")

    def test_enum_values_are_carried(self):
        summary = first(document({"/x": {"get": operation(parameters=[
            param("kind", "query", schema={"type": "string", "enum": ["a", "b"]})])}}), "GET", "/x")
        self.assertEqual(summary["params"][0]["enum"], ["a", "b"])

    def test_path_item_parameters_apply_below_operation_parameters(self):
        item = {"parameters": [param("X-Trace", "header"), param("shared", "query")],
                "get": operation(parameters=[param("id")])}
        summary = first(document({"/x/{id}": item}), "GET", "/x/9")
        self.assertEqual([p["name"] for p in summary["params"]], ["X-Trace", "shared", "id"])

    def test_operation_parameter_replaces_the_path_item_one(self):
        item = {"parameters": [param("id", "path", required=False)], "get": operation(
            parameters=[param("id", "path", schema={"type": "integer"})])}
        summary = first(document({"/x/{id}": item}), "GET", "/x/9")
        self.assertEqual(summary["params"],
                         [{"name": "id", "in": "path", "required": True, "type": "integer"}])

    def test_local_ref_parameters_are_resolved(self):
        doc = document({"/x/{id}": {"get": operation(
            parameters=[{"$ref": "#/components/parameters/Page"}, param("id")])}})
        doc["components"] = {"parameters": {"Page": {"name": "page", "in": "query",
                                                     "schema": {"type": "integer"}}}}
        summary = first(doc, "GET", "/x/9")
        self.assertEqual([p["name"] for p in summary["params"]], ["page", "id"])

    def test_remote_ref_is_reported_and_skipped(self):
        node = operation(parameters=[{"$ref": "other.json#/x"}, param("id")])
        summary = first(document({"/x/{id}": {"get": node}}), "GET", "/x/1")
        self.assertEqual([p["name"] for p in summary["params"]], ["id"])
        self.assertIn("is not a local reference", " ".join(summary["problems"]))

    def test_unresolvable_ref_is_reported(self):
        node = operation(parameters=[{"$ref": "#/components/parameters/Gone"}, param("id")])
        summary = first(document({"/x/{id}": {"get": node}}), "GET", "/x/1")
        self.assertEqual([p["name"] for p in summary["params"]], ["id"])
        self.assertIn("operation parameter 0: cannot resolve $ref '#/components/parameters/Gone'",
                      summary["problems"])

    def test_nameless_parameter_is_skipped(self):
        node = operation(parameters=[{"in": "query"}, param("id")])
        summary = first(document({"/x/{id}": {"get": node}}), "GET", "/x/1")
        self.assertEqual([p["name"] for p in summary["params"]], ["id"])
        self.assertIn("operation parameter 0 has no name; skipped", summary["problems"])

    def test_unknown_location_is_kept_with_a_note(self):
        node = operation(parameters=[{"name": "q", "in": "body"}])
        summary = first(document({"/x": {"get": node}}), "GET", "/x")
        self.assertEqual(summary["params"][0]["in"], "body")
        self.assertIn("not one of cookie, header, path, query", summary["problems"][0])

    def test_non_boolean_required_flag_is_coerced_with_a_note(self):
        node = operation(parameters=[{"name": "page", "in": "query", "required": "yes"}])
        summary = first(document({"/x": {"get": node}}), "GET", "/x")
        self.assertTrue(summary["params"][0]["required"])
        self.assertIn("non-boolean required flag; read as true", summary["problems"][0])

    def test_parameters_that_are_not_an_array_are_reported(self):
        summary = first(document({"/x": {"get": operation(parameters=None)}}), "GET", "/x")
        self.assertEqual(summary["params"], [])
        node = {"x-bloodline-guarded": False, "parameters": {"name": "id"}, "responses": {}}
        summary = first(document({"/x": {"get": node}}), "GET", "/x")
        self.assertIn("parameters is not a JSON array", summary["problems"][0])


class Matching(unittest.TestCase):
    def test_exact_template_wins_over_a_wildcard(self):
        paths = {"/a/{x}": {"get": operation()}, "/a/b": {"get": operation(guarded=True)}}
        summary = first(document(paths), "GET", "/a/b")
        self.assertEqual(summary["path"], "/a/b")
        self.assertEqual(summary["policy"], "guarded")

    def test_fewest_wildcards_wins(self):
        paths = {"/{one}/{two}": {"get": operation()}, "/fixed/{two}": {"get": operation(guarded=True)}}
        summary = first(document(paths), "GET", "/fixed/9")
        self.assertEqual(summary["path"], "/fixed/{two}")
        self.assertEqual(report(document(paths), "GET", "/fixed/9")["query"]["captured"], {"two": "9"})

    def test_equal_wildcard_counts_are_ambiguous(self):
        paths = {"/a/{x}/c": {"get": operation()}, "/a/{y}/c": {"get": operation()}}
        result = report(document(paths), "GET", "/a/b/c")
        self.assertEqual(result["error"]["kind"], "ambiguous")
        self.assertEqual(result["error"]["candidates"], ["/a/{x}/c", "/a/{y}/c"])
        self.assertEqual(result["matches"], [])

    def test_a_repeated_placeholder_must_capture_the_same_value(self):
        paths = {"/a/{x}/b/{x}": {"get": operation()}}
        self.assertEqual(report(document(paths), "GET", "/a/1/b/1")["ok"], True)
        self.assertEqual(report(document(paths), "GET", "/a/1/b/2")["error"]["kind"], "no_match")

    def test_an_empty_brace_is_a_literal_segment(self):
        paths = {"/a/{}": {"get": operation()}}
        self.assertEqual(report(document(paths), "GET", "/a/{}")["error"], None)
        self.assertEqual(report(document(paths), "GET", "/a/b")["error"]["kind"], "no_match")

    def test_trailing_slash_is_a_different_path(self):
        paths = {"/users": {"get": operation()}, "/users/": {"post": operation()}}
        self.assertEqual(first(document(paths), "POST", "/users/")["path"], "/users/")
        self.assertEqual(report(document(paths), "GET", "/users/")["error"]["kind"], "method_not_allowed")

    def test_path_matching_is_case_sensitive_but_methods_are_not(self):
        paths = {"/Users": {"get": operation()}}
        self.assertEqual(report(document(paths), "get", "/Users")["ok"], True)
        self.assertEqual(report(document(paths), "GET", "/users")["error"]["kind"], "no_match")

    def test_segment_count_must_agree(self):
        paths = {"/a/b": {"get": operation()}}
        self.assertEqual(report(document(paths), "GET", "/a")["error"]["kind"], "no_match")
        self.assertEqual(report(document(paths), "GET", "/a/b/c")["error"]["kind"], "no_match")

    def test_root_path_resolves(self):
        paths = {"/": {"get": operation()}}
        self.assertEqual(first(document(paths), "GET", "/")["path"], "/")

    def test_method_not_allowed_lists_registered_methods(self):
        paths = {"/x/{id}": {"get": operation(), "post": operation(), "delete": operation()}}
        result = report(document(paths), "PUT", "/x/1")
        self.assertEqual(result["error"]["kind"], "method_not_allowed")
        self.assertEqual(result["error"]["allowed"], ["DELETE", "GET", "POST"])
        self.assertEqual(result["error"]["candidates"], ["/x/{id}"])

    def test_no_match_offers_templates_of_the_same_shape(self):
        paths = {"/a/b": {"get": operation()}, "/deep/{x}/here": {"get": operation()},
                 "/other/{x}": {"get": operation()}}
        result = report(document(paths), "GET", "/deep/9/gone")
        self.assertEqual(result["error"]["candidates"], ["/deep/{x}/here"])
        self.assertEqual(result["error"]["candidates_total"], 1)

    def test_no_match_falls_back_to_any_template(self):
        result = report(document({"/a/b": {"get": operation()}}), "GET", "/nope")
        self.assertEqual(result["error"]["candidates"], ["/a/b"])

    def test_candidate_list_is_capped(self):
        paths = {"/r/p" + str(index): {"get": operation()} for index in range(14)}
        result = report(document(paths), "GET", "/r/missing")
        self.assertEqual(len(result["error"]["candidates"]), explain.DETAIL_LIMIT)
        self.assertEqual(result["error"]["candidates_total"], 14)

    def test_query_and_connect_are_methods_like_any_other(self):
        paths = {"/q": {"query": operation(), "connect": operation()}}
        self.assertEqual(first(document(paths), "QUERY", "/q")["method"], "QUERY")
        self.assertEqual(first(document(paths), "CONNECT", "/q")["method"], "CONNECT")

    def test_an_unreachable_query_does_not_claim_a_match_route(self):
        result = report(document({"/x/{id}": {"get": operation()}}), "GET", "/nope")
        self.assertIsNone(result["query"]["via"])
        self.assertEqual(result["query"]["captured"], {})

    def test_a_document_with_no_operations_reports_no_match(self):
        result = report(document({}), "GET", "/x")
        self.assertEqual(result["error"]["kind"], "no_match")
        self.assertEqual(result["operations"], 0)


class DocumentStructure(unittest.TestCase):
    def test_path_key_without_a_leading_slash_is_a_problem(self):
        result = report({"openapi": "3.1.0", "paths": {"nope": {"get": operation()}}})
        self.assertEqual(result["problems"][0]["detail"],
                         "path key must be a template starting with '/'")
        self.assertFalse(result["ok"])

    def test_path_item_that_is_not_an_object_is_a_problem(self):
        result = report({"openapi": "3.1.0", "paths": {"/x": []}})
        self.assertEqual(result["problems"][0]["path"], "/x")

    def test_operation_that_is_not_an_object_is_a_problem(self):
        result = report({"openapi": "3.1.0", "paths": {"/x": {"get": "nope"}}})
        self.assertEqual(result["problems"][0]["method"], "GET")
        self.assertEqual(result["operations"], 0)

    def test_a_method_shaped_unknown_key_is_a_problem(self):
        result = report({"openapi": "3.1.0", "paths": {"/x": {"frobnicate": operation()}}})
        self.assertEqual(result["problems"][0]["detail"], "path item key is not an HTTP method")

    def test_extensions_and_shared_keys_are_not_operations(self):
        item = {"parameters": [], "summary": "s", "description": "d", "servers": [], "$ref": "#/x",
                "x-bloodline-group": "api", "get": operation()}
        result = report({"openapi": "3.1.0", "paths": {"/x": item}})
        self.assertEqual(result["operations"], 1)
        self.assertEqual(result["problems"], [])

    def test_a_missing_openapi_version_is_tolerated(self):
        result = report({"openapi": 3, "paths": {"/x": {"get": operation()}}})
        self.assertIsNone(result["openapi_version"])
        self.assertTrue(result["ok"])

    def test_uppercase_keys_are_not_operations(self):
        result = report({"openapi": "3.1.0", "paths": {"/x": {"GET": operation()}}})
        self.assertEqual(result["operations"], 0)


class Determinism(unittest.TestCase):
    def doc(self):
        return document({"/b/{id}": {"post": operation(guarded=True, **{"x-bloodline-owner": "api"}),
                                     "get": operation()},
                         "/a": {"delete": operation(), "get": operation(guarded=True)},
                         "/c": {"get": operation(parameters=[param("z", "query"),
                                                             param("a", "header")])}})

    def test_operations_sort_by_path_then_method(self):
        result = report(self.doc())
        self.assertEqual([(m["path"], m["method"]) for m in result["matches"]],
                         [("/a", "DELETE"), ("/a", "GET"), ("/b/{id}", "GET"), ("/b/{id}", "POST"),
                          ("/c", "GET")])

    def test_json_is_byte_identical_across_runs(self):
        first_text = json.dumps(report(self.doc()), sort_keys=True)
        second_text = json.dumps(report(self.doc()), sort_keys=True)
        self.assertEqual(first_text, second_text)

    def test_declaration_order_does_not_change_the_answer(self):
        shuffled = json.loads(json.dumps(self.doc()))
        shuffled["paths"] = dict(reversed(list(shuffled["paths"].items())))
        for item in shuffled["paths"].values():
            for key in list(item):
                item[key] = dict(reversed(list(item[key].items()))) if isinstance(item[key], dict) \
                    else item[key]
        self.assertEqual(json.dumps(report(shuffled), sort_keys=True),
                         json.dumps(report(self.doc()), sort_keys=True))
        self.assertEqual(explain.render_text(report(shuffled, "GET", "/a")),
                         explain.render_text(report(self.doc(), "GET", "/a")))

    def test_text_lines_are_stable(self):
        text = explain.render_text(report(self.doc()))
        self.assertEqual(text, explain.render_text(report(self.doc())))
        self.assertEqual(text.splitlines()[1], "  DELETE /a public")


class TextRendering(unittest.TestCase):
    def test_index_line_follows_the_inventory_shape(self):
        doc = document({"/locked/{id}": {"post": operation(
            True, parameters=[param("id")], **{"x-bloodline-owner": "api", "x-bloodline-hooks": 2,
                                               "x-bloodline-max-body": 1024})}})
        lines = explain.render_text(report(doc)).splitlines()
        self.assertEqual(lines[0], "bloodline-explain: 1 operations in test (openapi 3.1.0)")
        self.assertEqual(lines[1], "  POST /locked/{id} api guarded hooks=2 cap=1024 params=id")

    def test_index_line_shows_a_feature_hook_list(self):
        doc = document({"/x": {"get": operation(**{"x-bloodline-hooks": ["audit", "sign"]})}})
        self.assertIn("hooks=audit, sign", explain.render_text(report(doc)))

    def test_detail_block_labels_every_named_field(self):
        doc = document({"/x": {"get": operation(guarded=True, **{"x-bloodline-owner": "api",
                                                                "x-bloodline-features": "audit",
                                                                "x-bloodline-cap": 7})}})
        text = explain.render_text(report(doc, "GET", "/x"))
        for label in ("owner", "policy", "method", "cap", "hooks", "features"):
            self.assertIn("  {0} ".format(label), text)
        self.assertIn("features   audit", text)
        self.assertIn("cap        7", text)

    def test_absent_fields_render_as_a_dash(self):
        text = explain.render_text(report(document({"/x": {"get": operation()}}), "GET", "/x"))
        self.assertIn("owner      -", text)
        self.assertIn("params     none declared", text)

    def test_param_lines_show_location_requirement_and_type(self):
        doc = document({"/x/{id}": {"get": operation(parameters=[param("id"),
                                                                 param("page", "query",
                                                                      schema={"type": "integer"},
                                                                      required=False)])}})
        text = explain.render_text(report(doc, "GET", "/x/1"))
        self.assertIn("id (path, required, string)", text)
        self.assertIn("page (query, optional, integer)", text)

    def test_problem_notes_are_printed(self):
        doc = document({"/x": {"get": operation(**{"x-bloodline-owner": 7})}})
        text = explain.render_text(report(doc, "GET", "/x"))
        self.assertIn("! GET /x: x-bloodline-owner is not a JSON string; owner omitted", text)
        self.assertIn("issues=1", text)

    def test_resolution_arrow_shows_the_captured_values(self):
        doc = document({"/a/{one}/b/{two}": {"get": operation()}})
        text = explain.render_text(report(doc, "GET", "/a/x/b/y"))
        self.assertIn("GET /a/x/b/y -> /a/{one}/b/{two} {one=x, two=y}", text)

    def test_template_query_has_no_arrow_line(self):
        doc = document({"/a/{one}": {"get": operation()}})
        self.assertNotIn("->", explain.render_text(report(doc, "GET", "/a/{one}")))

    def test_error_block_names_the_kind_and_allowed_methods(self):
        doc = document({"/x": {"get": operation()}})
        text = explain.render_text(report(doc, "POST", "/x"))
        self.assertIn("bloodline-explain: method_not_allowed for POST /x", text)
        self.assertIn("allowed: GET", text)

    def test_error_block_reports_candidate_shapes(self):
        doc = document({"/x/{id}": {"get": operation()}, "/y/{id}": {"get": operation()}})
        text = explain.render_text(report(doc, "GET", "/z/1"))
        self.assertIn("no_match for GET /z/1", text)
        self.assertIn("candidates: /x/{id}, /y/{id}", text)
        self.assertIn("2 of 2 templates have this shape", text)


class CommandLine(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="bloodline-explain-")

    def tearDown(self):
        import shutil
        shutil.rmtree(self.tmp, ignore_errors=True)

    def write(self, name, content):
        path = os.path.join(self.tmp, name)
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(content)
        return path

    def run_cli(self, argv, stdin=None):
        return subprocess.run([sys.executable, "-B", EXPLAIN] + argv, input=stdin,
                              capture_output=True, text=True)

    def test_index_exit_zero_for_a_clean_document(self):
        spec = self.write("api.json", BLOODLINE_JSON)
        result = self.run_cli([spec])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("2 operations", result.stdout)

    def test_json_flag_writes_one_report_object(self):
        spec = self.write("api.json", BLOODLINE_JSON)
        result = self.run_cli([spec, "--json"])
        self.assertEqual(result.returncode, 0, result.stderr)
        body = parsed(result.stdout)
        self.assertEqual(body["schema"], explain.REPORT_SCHEMA)
        self.assertTrue(body["ok"])
        self.assertEqual(body["mode"], "index")

    def test_resolve_from_the_command_line(self):
        spec = self.write("api.json", BLOODLINE_JSON)
        result = self.run_cli([spec, "POST", "/locked/42", "--json"])
        body = parsed(result.stdout)
        self.assertEqual(body["mode"], "resolve")
        self.assertEqual(body["matches"][0]["cap"], 4096)
        self.assertEqual(body["query"]["via"], "concrete")

    def test_dash_reads_the_document_from_stdin(self):
        result = self.run_cli(["-", "post", "/w", "--json"], stdin=BLOODLINE_JSON)
        self.assertEqual(result.returncode, 0, result.stderr)
        body = parsed(result.stdout)
        self.assertEqual(body["source"], "<stdin>")
        self.assertEqual(body["matches"][0]["path"], "/w")

    def test_no_match_exits_one(self):
        result = self.run_cli(["-", "GET", "/nope"], stdin=BLOODLINE_JSON)
        self.assertEqual(result.returncode, 1)
        self.assertIn("no_match", result.stdout)

    def test_unreadable_metadata_exits_one(self):
        doc = json.dumps({"openapi": "3.1.0", "paths": {"/x": {"get": {"parameters": [],
                                                                      "x-bloodline-guarded": 1}}}})
        result = self.run_cli(["-", "--json"], stdin=doc)
        self.assertEqual(result.returncode, 1)
        self.assertFalse(parsed(result.stdout)["ok"])

    def test_unparseable_json_exits_two(self):
        result = self.run_cli(["-"], stdin="{not json")
        self.assertEqual(result.returncode, 2)
        self.assertEqual(parsed(result.stdout)["error"]["kind"], "usage")

    def test_missing_file_exits_two(self):
        result = self.run_cli([os.path.join(self.tmp, "gone.json")])
        self.assertEqual(result.returncode, 2)
        self.assertIn("cannot read", parsed(result.stdout)["error"]["detail"])

    def test_document_without_paths_exits_two(self):
        result = self.run_cli(["-"], stdin='{"openapi":"3.1.0"}')
        self.assertEqual(result.returncode, 2)
        self.assertIn("has no 'paths' object", parsed(result.stdout)["error"]["detail"])

    def test_lone_method_exits_two(self):
        result = self.run_cli(["-", "GET"], stdin=BLOODLINE_JSON)
        self.assertEqual(result.returncode, 2)
        self.assertIn("must be given together", parsed(result.stdout)["error"]["detail"])

    def test_unknown_method_exits_two(self):
        result = self.run_cli(["-", "FROB", "/x"], stdin=BLOODLINE_JSON)
        self.assertEqual(result.returncode, 2)
        self.assertIn("unknown method", parsed(result.stdout)["error"]["detail"])

    def test_path_without_a_leading_slash_exits_two(self):
        result = self.run_cli(["-", "GET", "locked/1"], stdin=BLOODLINE_JSON)
        self.assertEqual(result.returncode, 2)
        self.assertIn("path must start with '/'", parsed(result.stdout)["error"]["detail"])

    def test_help_exits_zero(self):
        result = self.run_cli(["--help"])
        self.assertEqual(result.returncode, 0, result.stderr)
        for token in ("SPEC", "METHOD", "PATH", "--json", "Exit codes"):
            self.assertIn(token, result.stdout)

    def test_an_unknown_flag_exits_two(self):
        result = self.run_cli(["-", "--nope"], stdin=BLOODLINE_JSON)
        self.assertEqual(result.returncode, 2)
        self.assertIn("unrecognized arguments", result.stderr)


class MainInProcess(unittest.TestCase):
    def capture(self, argv, stdin=None):
        out = io.StringIO()
        stream = io.StringIO(stdin) if stdin is not None else None
        with contextlib.redirect_stdout(out):
            if stream is None:
                code = explain.main(argv)
            else:
                previous = sys.stdin
                sys.stdin = stream
                try:
                    code = explain.main(argv)
                finally:
                    sys.stdin = previous
        return code, out.getvalue()

    def test_text_mode_and_exit_zero(self):
        with tempfile.TemporaryDirectory() as tmp:
            spec = os.path.join(tmp, "api.json")
            with open(spec, "w", encoding="utf-8") as handle:
                handle.write(BLOODLINE_JSON)
            code, text = self.capture([spec, "POST", "/w"])
            self.assertEqual(code, 0)
            self.assertIn("POST /w public cap=1024", text)

    def test_json_mode_is_parseable_and_sorted(self):
        code, text = self.capture(["-", "--json"], stdin=BLOODLINE_JSON)
        self.assertEqual(code, 0)
        self.assertEqual(text.splitlines()[1], '  "error": null,')

    def test_ambiguous_resolution_exits_one(self):
        doc = json.dumps({"openapi": "3.1.0", "paths": {"/a/{x}/c": {"get": {"parameters": []}},
                                                        "/a/{y}/c": {"get": {"parameters": []}}}})
        code, text = self.capture(["-", "GET", "/a/b/c", "--json"], stdin=doc)
        self.assertEqual(code, 1)
        self.assertEqual(parsed(text)["error"]["kind"], "ambiguous")


if __name__ == "__main__":
    unittest.main(verbosity=2)
