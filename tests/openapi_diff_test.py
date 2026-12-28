#!/usr/bin/env python3
"""Tests for tools/openapi_diff.py. Standard library only, no network, no Blood build.

Run:  python3 -B tests/openapi_diff_test.py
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
DIFF = os.path.join(os.path.dirname(HERE), "tools", "openapi_diff.py")


def _load():
    spec = importlib.util.spec_from_file_location("bloodline_openapi_diff", DIFF)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


diff = _load()


# --- document builders mirroring bloodline/schema.blood output -------------------------------

def operation(guarded=False, parameters=None, body=None, responses=None, protected=False, **extra):
    row = {"x-bloodline-guarded": guarded, "x-bloodline-verified": guarded,
           "x-bloodline-protected": protected, "x-bloodline-owner": "sample",
           "x-bloodline-max-body": 65536,
           "x-bloodline-contract": {"versioned": False, "commands": False, "actions": 0,
                                   "arguments": len(parameters or [])},
           "x-bloodline-middleware": {"checks": {"app": 0, "feature": 0, "route": 0},
                                      "hooks": {"app": 0, "feature": 0, "route": 0}},
           "parameters": list(parameters or [])}
    row["responses"] = responses if responses is not None else plain_replies()
    if body is not None:
        row["requestBody"] = body
    row.update(extra)
    return row


def parameter(name, location="query", required=True, **schema):
    return {"name": name, "in": location, "required": required, "schema": schema}


def body(schema, required=True, media="application/json"):
    return {"required": required, "content": {media: {"schema": schema}}}


def shape(**members):
    """Closed object schema as Shape.schema emits it, with every declared member required."""
    return {"type": "object", "properties": dict(members),
            "required": sorted(members), "additionalProperties": False}


def open_shape(**members):
    """allow_unknown variant: no additionalProperties key at all."""
    return {"type": "object", "properties": dict(members), "required": sorted(members)}


def text(minimum=1, maximum=64):
    return {"type": "string", "minLength": minimum, "maxLength": maximum}


def success(schema=None, description="Success"):
    """One Response Object; no schema means the route answers without a body."""
    row = {"description": description}
    if schema is not None:
        row["content"] = {"application/json": {"schema": schema}}
    return row


def plain_replies(guarded=False, versioned=False, commands=False, reply=None):
    """The responses map schema.blood writes: 2XX plus the fixed error set."""
    rows = {"2XX": success(reply)}
    if commands:
        rows["415"] = {"description": "Expected JSON"}
    if versioned:
        rows.update({"400": {"description": "Malformed revision"},
                     "409": {"description": "Conflict"},
                     "412": {"description": "Stale revision"},
                     "428": {"description": "Revision required"},
                     "503": {"description": "Unavailable"}})
    if guarded:
        rows["403"] = {"description": "Denied"}
    rows.update({"404": {"description": "Missing"}, "405": {"description": "Method not allowed"},
                 "413": {"description": "Too large"}, "422": {"description": "Invalid"},
                 "500": {"description": "Internal"}})
    return rows


def doc(paths, version="3.1.0"):
    return {"openapi": version, "info": {"title": "Bloodline API", "version": "1"}, "paths": paths}


def gets(op, path="/o"):
    return doc({path: {"get": op}})


def posts(op, path="/o"):
    return doc({path: {"post": op}})


def replies(rows, **kwargs):
    return operation(responses=rows, **kwargs)


def changes(old, new, code=None, severity=None):
    """Rows from an in-process diff, optionally filtered by code and severity."""
    report = diff.build_report(old, new, "old.json", "new.json")
    return [row for row in report["changes"]
            if (code is None or row["code"] == code)
            and (severity is None or row["severity"] == severity)]


def codes(old, new):
    rows = diff.build_report(old, new, "old.json", "new.json")["changes"]
    return [(row["code"], row["severity"], row["method"], row["path"], row["where"]) for row in rows]


def one(old, new, code):
    found = changes(old, new, code)
    assert len(found) == 1, "expected exactly one {0}, got {1}".format(code, found)
    return found[0]


class CleanComparisons(unittest.TestCase):
    def test_identical_documents_report_nothing(self):
        api = doc({"/orders/{id}": {"get": operation(guarded=True,
                                                     parameters=[parameter("id", "path")])}})
        report = diff.build_report(api, json.loads(json.dumps(api)), "old", "new")
        self.assertTrue(report["ok"])
        self.assertEqual(report["changes"], [])
        self.assertEqual(report["counts"]["breaking"], 0)
        self.assertEqual(report["counts"]["errors"], 0)

    def test_description_only_edits_are_ignored(self):
        old = gets(replies({"2XX": success(text(), description="Success"),
                            "404": {"description": "Missing"}}))
        newer = gets(replies({"2XX": success(text(), description="OK now"),
                             "404": {"description": "Gone"}}))
        self.assertEqual(codes(old, newer), [])

    def test_metadata_block_change_is_a_notice_not_a_break(self):
        middleware = {"checks": {"app": 2, "feature": 0, "route": 0},
                      "hooks": {"app": 0, "feature": 0, "route": 0}}
        contract = {"versioned": True, "commands": False, "actions": 0, "arguments": 0}
        old = gets(operation())
        newer = gets(operation(**{"x-bloodline-middleware": middleware,
                                 "x-bloodline-contract": contract}))
        report = diff.build_report(old, newer, "old", "new")
        self.assertTrue(report["ok"])
        self.assertEqual([row["code"] for row in report["changes"]],
                         ["contract_changed", "middleware_changed"])
        self.assertTrue(all(row["severity"] == diff.NOTICE for row in report["changes"]))

    def test_owner_change_is_a_notice(self):
        old = gets(operation())
        newer = gets(operation(**{"x-bloodline-owner": "billing"}))
        self.assertEqual([(row["code"], row["severity"]) for row in changes(old, newer)],
                         [("owner_changed", "notice")])


class AccessChanges(unittest.TestCase):
    def test_public_route_becoming_guarded_is_breaking(self):
        row = one(gets(operation()), gets(operation(guarded=True)), "guard_required")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual((row["old"], row["new"]), (False, True))

    def test_guarded_route_becoming_public_is_a_notice(self):
        old = gets(operation(guarded=True))
        newer = gets(operation(guarded=False))
        self.assertEqual(one(old, newer, "guard_relaxed")["severity"], "notice")

    def test_protection_flip_follows_the_request_rule(self):
        old = gets(operation())
        newer = gets(operation(**{"x-bloodline-protected": True}))
        self.assertEqual(one(old, newer, "protected_required")["severity"], "breaking")

    def test_conflicting_access_markers_are_an_error(self):
        broken = {"x-bloodline-guarded": True, "x-bloodline-verified": False,
                  "parameters": [], "responses": {}}
        report = diff.build_report(gets(broken), gets(operation(guarded=True)), "old", "new")
        self.assertFalse(report["ok"])
        self.assertEqual(report["counts"]["breaking"], 0)
        self.assertIn("x-bloodline-verified", report["errors"][0]["detail"])
        self.assertEqual(report["changes"], [])

    def test_missing_marker_is_reported_per_side(self):
        stale = {"parameters": [], "responses": {}}
        report = diff.build_report(gets(stale), gets(operation()), "old", "new")
        self.assertEqual([err["side"] for err in report["errors"]], ["old"])
        self.assertIn("x-bloodline-guarded", report["errors"][0]["detail"])

    def test_non_boolean_marker_is_an_error(self):
        stale = {"x-bloodline-guarded": "true", "parameters": [], "responses": {}}
        report = diff.build_report(gets(stale), gets(operation()), "old", "new")
        self.assertEqual(report["errors"][0]["detail"],
                         "operation has no x-bloodline-guarded boolean")

    def test_legacy_document_without_the_honest_key_still_diffs(self):
        legacy = {"x-bloodline-guarded": False, "x-bloodline-max-body": 65536,
                  "parameters": [], "responses": plain_replies()}
        newer = gets(operation(guarded=True))
        report = diff.build_report(doc({"paths": {}} if False else {"/o": {"get": legacy}}),
                                   newer, "old", "new")
        self.assertEqual(report["counts"]["errors"], 0)
        self.assertEqual(one(doc({"/o": {"get": legacy}}), newer, "guard_required")["severity"],
                         "breaking")


class OperationInventory(unittest.TestCase):
    def test_removed_operation_is_breaking_and_carries_a_digest(self):
        old = doc({"/orders": {"get": operation(guarded=True, parameters=[parameter("q")]),
                               "post": operation(body=body(shape(name=text())))}})
        newer = doc({"/orders": {"post": operation(body=body(shape(name=text())))}})
        row = one(old, newer, "operation_removed")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual(row["method"], "GET")
        self.assertEqual(row["old"]["guarded"], True)
        self.assertEqual(row["old"]["parameters"], 1)
        self.assertFalse(row["old"]["requestBody"])
        self.assertIn("2XX", row["old"]["responses"])

    def test_added_operation_is_a_notice(self):
        old = doc({"/orders": {"get": operation()}})
        newer = doc({"/orders": {"get": operation(), "post": operation()}})
        self.assertEqual(one(old, newer, "operation_added")["severity"], "notice")

    def test_path_template_rename_reads_as_removal_then_addition(self):
        old = doc({"/orders/{id}": {"get": operation(parameters=[parameter("id", "path")])}})
        newer = doc({"/orders/{order_id}": {"get": operation(parameters=[
            parameter("order_id", "path")])}})
        self.assertEqual([(row["code"], row["severity"]) for row in changes(old, newer)],
                         [("operation_removed", "breaking"), ("operation_added", "notice")])

    def test_query_method_is_an_operation_like_any_other(self):
        old = doc({"/rpc": {"query": operation()}})
        newer = doc({"/rpc": {"query": operation(guarded=True)}})
        self.assertEqual(one(old, newer, "guard_required")["method"], "QUERY")

    def test_extensions_are_not_operations(self):
        old = doc({"/a": {"get": operation(), "x-internal": {"x-bloodline-guarded": False}}})
        newer = doc({"/a": {"get": operation(), "x-internal": {"x-bloodline-guarded": True}}})
        self.assertEqual(codes(old, newer), [])


class BodyLimitChanges(unittest.TestCase):
    def test_timeout_override_is_reported_on_add_change_and_removal(self):
        default = gets(operation())
        long = gets(operation(**{"x-bloodline-timeout-ms": 500}))
        short = gets(operation(**{"x-bloodline-timeout-ms": 80}))
        for old, new in [(default, long), (long, short), (short, default)]:
            self.assertEqual([r[0] for r in codes(old, new)], ["timeout_changed"])


    def test_lowered_ceiling_is_breaking(self):
        old = gets(operation(**{"x-bloodline-max-body": 1048576}))
        newer = gets(operation(**{"x-bloodline-max-body": 24}))
        row = one(old, newer, "body_limit_lowered")
        self.assertEqual(row["severity"], "breaking")
        self.assertIn("1048576 -> 24 bytes", row["detail"])

    def test_raised_ceiling_is_a_notice(self):
        old = gets(operation(**{"x-bloodline-max-body": 24}))
        newer = gets(operation(**{"x-bloodline-max-body": 1048576}))
        self.assertEqual(one(old, newer, "body_limit_raised")["severity"], "notice")


class ParameterChanges(unittest.TestCase):
    def test_new_required_argument_is_breaking(self):
        old = doc({"/o": {"get": operation(parameters=[parameter("id", "path")])}})
        newer = doc({"/o": {"get": operation(parameters=[
            parameter("id", "path"), parameter("trace", "header")])}})
        row = one(old, newer, "parameter_required_added")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual(row["where"], "param header trace")

    def test_new_optional_argument_is_a_notice(self):
        old = gets(operation())
        newer = gets(operation(parameters=[parameter("page", "query", required=False,
                                                   type="integer")]))
        self.assertEqual(one(old, newer, "parameter_added")["severity"], "notice")

    def test_optional_argument_becoming_required_is_breaking(self):
        old = gets(operation(parameters=[parameter("page", "query", required=False,
                                                 type="integer")]))
        newer = gets(operation(parameters=[parameter("page", "query", required=True,
                                                  type="integer")]))
        self.assertEqual(one(old, newer, "parameter_required")["severity"], "breaking")

    def test_required_argument_relaxing_is_a_notice(self):
        old = gets(operation(parameters=[parameter("q")]))
        newer = gets(operation(parameters=[parameter("q", required=False)]))
        self.assertEqual(one(old, newer, "parameter_optional")["severity"], "notice")

    def test_dropped_argument_is_a_notice(self):
        old = gets(operation(parameters=[parameter("q")]))
        newer = gets(operation())
        self.assertEqual(one(old, newer, "parameter_removed")["severity"], "notice")

    def test_relocated_argument_is_breaking(self):
        old = gets(operation(parameters=[parameter("token", "query")]))
        newer = gets(operation(parameters=[parameter("token", "header")]))
        row = one(old, newer, "parameter_moved")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual(row["where"], "param header token")

    def test_revision_locking_adds_two_required_headers(self):
        # Mirrors the versioned branch of schema.blood: If-Match plus Idempotency-Key.
        contract = {"versioned": True, "commands": False, "actions": 0, "arguments": 3}
        old = doc({"/orders/{id}": {"patch": operation(
            parameters=[parameter("id", "path")], responses=plain_replies())}})
        newer = doc({"/orders/{id}": {"patch": operation(
            parameters=[parameter("id", "path"), parameter("If-Match", "header"),
                        parameter("Idempotency-Key", "header", minLength=1, maxLength=128)],
            responses=plain_replies(versioned=True),
            **{"x-bloodline-contract": contract})}})
        found = [row for row in changes(old, newer, severity="breaking")
                 if row["code"] == "parameter_required_added"]
        self.assertEqual(sorted(row["where"] for row in found),
                         ["param header Idempotency-Key", "param header If-Match"])
        self.assertTrue(all(row["method"] == "PATCH" for row in found))

    def test_request_bound_tightening_is_breaking(self):
        old = gets(operation(parameters=[parameter("q", maxLength=200)]))
        newer = gets(operation(parameters=[parameter("q", maxLength=32)]))
        row = one(old, newer, "bound_tightened")
        self.assertEqual(row["severity"], "breaking")
        self.assertIn("maxLength 200 -> 32", row["detail"])

    def test_request_bound_relaxing_is_a_notice(self):
        old = gets(operation(parameters=[parameter("n", "query", type="integer", minimum=1,
                                                maximum=10)]))
        newer = gets(operation(parameters=[parameter("n", "query", type="integer", minimum=0,
                                                 maximum=10)]))
        self.assertEqual(one(old, newer, "bound_relaxed")["severity"], "notice")

    def test_open_bound_becoming_declared_is_breaking(self):
        old = gets(operation(parameters=[parameter("q", type="string")]))
        newer = gets(operation(parameters=[parameter("q", type="string", minLength=4)]))
        row = one(old, newer, "bound_tightened")
        self.assertEqual(row["severity"], "breaking")
        self.assertIn("minLength open -> 4", row["detail"])


class RequestBodyChanges(unittest.TestCase):
    def test_dropped_body_is_breaking(self):
        old = posts(operation(body=body(shape(name=text()))))
        newer = posts(operation())
        self.assertEqual(one(old, newer, "request_body_removed")["severity"], "breaking")

    def test_new_required_body_is_breaking(self):
        old = posts(operation())
        newer = posts(operation(body=body(shape(name=text()))))
        self.assertEqual(one(old, newer, "request_body_added")["severity"], "breaking")

    def test_new_optional_body_is_a_notice(self):
        old = posts(operation())
        newer = posts(operation(body=body(shape(name=text()), required=False)))
        self.assertEqual(one(old, newer, "request_body_added")["severity"], "notice")

    def test_body_becoming_mandatory_is_breaking(self):
        old = posts(operation(body=body(shape(name=text()), required=False)))
        newer = posts(operation(body=body(shape(name=text()))))
        self.assertEqual(one(old, newer, "body_required")["severity"], "breaking")

    def test_dropped_media_type_is_breaking(self):
        old = posts(operation(body=body(shape(name=text()))))
        other = {"schema": shape(name=text())}
        newer = posts(operation(body={"required": True, "content": {"application/x-msgpack": other}}))
        removed = one(old, newer, "content_type_removed")
        self.assertEqual(removed["severity"], "breaking")
        self.assertEqual(removed["where"], "body")

    def test_new_required_member_is_breaking(self):
        old = posts(operation(body=body(shape(name=text()))))
        newer = posts(operation(body=body(shape(name=text(), coupon=text()))))
        row = one(old, newer, "property_required")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual(row["where"], "body.coupon")

    def test_new_optional_member_is_a_notice(self):
        old = posts(operation(body=body(shape(name=text()))))
        newer = posts(operation(body=body({"type": "object", "properties": {"name": text(),
                                                                          "coupon": text()},
                                          "required": ["name"], "additionalProperties": False})))
        self.assertEqual(one(old, newer, "property_added")["severity"], "notice")

    def test_member_dropped_from_a_closed_request_is_breaking(self):
        old = posts(operation(body=body(shape(name=text(), coupon=text()))))
        newer = posts(operation(body=body(shape(name=text()))))
        row = one(old, newer, "property_removed")
        self.assertEqual(row["severity"], "breaking")
        self.assertIn("closed request object", row["detail"])

    def test_member_dropped_from_an_open_request_is_a_notice(self):
        old = posts(operation(body=body(open_shape(name=text(), coupon=text()))))
        newer = posts(operation(body=body(open_shape(name=text()))))
        self.assertEqual(one(old, newer, "property_removed")["severity"], "notice")

    def test_closing_a_request_object_is_breaking(self):
        old = posts(operation(body=body(open_shape(name=text()))))
        newer = posts(operation(body=body(shape(name=text()))))
        self.assertEqual(one(old, newer, "schema_closed")["severity"], "breaking")

    def test_opening_a_request_object_is_a_notice(self):
        old = posts(operation(body=body(shape(name=text()))))
        newer = posts(operation(body=body(open_shape(name=text()))))
        self.assertEqual(one(old, newer, "schema_opened")["severity"], "notice")

    def test_type_change_is_breaking_both_ways(self):
        old = posts(operation(body=body(shape(count={"type": "integer"}))))
        newer = posts(operation(body=body(shape(count=text()))))
        self.assertEqual(one(old, newer, "type_changed")["severity"], "breaking")
        self.assertEqual(one(newer, old, "type_changed")["severity"], "breaking")

    def test_nested_shape_changes_reach_the_report(self):
        old = posts(operation(body=body(shape(billing=shape(postcode=text(6, 6))))))
        newer = posts(operation(body=body(shape(billing=shape(postcode=text(6, 8))))))
        row = one(old, newer, "bound_relaxed")
        self.assertEqual(row["where"], "body.billing.postcode")
        self.assertEqual(row["severity"], "notice")

    def test_array_element_bounds_are_compared(self):
        old = posts(operation(body=body(shape(phones={"type": "array", "items": text(),
                                                     "minItems": 1, "maxItems": 3}))))
        newer = posts(operation(body=body(shape(phones={"type": "array", "items": text(),
                                                      "minItems": 2, "maxItems": 3}))))
        row = one(old, newer, "bound_tightened")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual(row["where"], "body.phones")


class CommandInventoryChanges(unittest.TestCase):
    """command_schema emits a oneOf over closed {action, data} variants."""

    @staticmethod
    def variant(action, data):
        return {"type": "object", "properties": {"action": {"const": action}, "data": data},
                "required": ["action", "data"], "additionalProperties": False}

    def body_of(self, *variants):
        return body({"oneOf": list(variants)})

    def test_command_removed_is_breaking(self):
        pay = self.variant("pay", shape(amount={"type": "integer"}))
        refund = self.variant("refund", shape(reason=text()))
        old = posts(operation(body=self.body_of(pay, refund)))
        newer = posts(operation(body=self.body_of(pay)))
        row = one(old, newer, "branch_removed")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual(row["where"], "body.refund")

    def test_command_added_is_a_notice(self):
        pay = self.variant("pay", shape(amount={"type": "integer"}))
        refund = self.variant("refund", shape(reason=text()))
        old = posts(operation(body=self.body_of(pay)))
        newer = posts(operation(body=self.body_of(pay, refund)))
        self.assertEqual(one(old, newer, "branch_added")["severity"], "notice")

    def test_command_payload_bound_tightening_is_breaking(self):
        old = posts(operation(body=self.body_of(
            self.variant("pay", shape(amount={"type": "integer", "minimum": 1})))))
        newer = posts(operation(body=self.body_of(
            self.variant("pay", shape(amount={"type": "integer", "minimum": 100})))))
        row = one(old, newer, "bound_tightened")
        self.assertEqual(row["severity"], "breaking")

    def test_switching_between_combinators_is_breaking(self):
        variant = self.variant("pay", shape())
        old = posts(operation(body=body({"oneOf": [variant]})))
        newer = posts(operation(body=body({"anyOf": [variant]})))
        self.assertEqual(one(old, newer, "schema_changed")["severity"], "breaking")

    def test_a_route_that_stops_taking_commands_is_breaking(self):
        old = posts(operation(body=self.body_of(self.variant("pay", shape()))))
        newer = posts(operation(body=body(shape(kind=text()))))
        self.assertEqual(one(old, newer, "schema_changed")["severity"], "breaking")

    def test_voided_shape_is_breaking(self):
        old = posts(operation(body=body(shape(kind=text()))))
        newer = posts(operation(body=body({"not": {}})))
        self.assertEqual(one(old, newer, "schema_changed")["severity"], "breaking")


class ResponseChanges(unittest.TestCase):
    def test_success_body_loss_is_breaking(self):
        old = gets(replies({"2XX": success(shape(name=text())),
                            "404": {"description": "Missing"}}))
        newer = gets(replies({"2XX": {"description": "Success"},
                             "404": {"description": "Missing"}}))
        self.assertEqual(one(old, newer, "response_body_removed")["severity"], "breaking")

    def test_success_body_gain_is_a_notice(self):
        old = gets(replies(plain_replies()))
        newer = gets(replies({"2XX": success(shape(name=text()))}))
        self.assertEqual(one(old, newer, "response_body_added")["severity"], "notice")

    def test_response_member_removal_is_breaking(self):
        old = gets(replies({"2XX": success(shape(name=text(), coupon=text()))}))
        newer = gets(replies({"2XX": success(shape(name=text()))}))
        row = one(old, newer, "property_removed")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual(row["where"], "response 2XX.coupon")

    def test_response_member_addition_is_a_notice_even_when_required(self):
        old = gets(replies({"2XX": success(shape(name=text()))}))
        newer = gets(replies({"2XX": success(shape(name=text(), coupon=text()))}))
        self.assertEqual(one(old, newer, "property_added")["severity"], "notice")

    def test_response_field_becoming_optional_is_breaking(self):
        strict = {"type": "object", "properties": {"name": text(), "coupon": text()},
                  "required": ["name", "coupon"], "additionalProperties": False}
        loose = {"type": "object", "properties": {"name": text(), "coupon": text()},
                 "required": ["name"], "additionalProperties": False}
        old = gets(replies({"2XX": success(strict)}))
        newer = gets(replies({"2XX": success(loose)}))
        self.assertEqual(one(old, newer, "property_optional")["severity"], "breaking")

    def test_response_bound_relaxation_is_breaking(self):
        old = gets(replies({"2XX": success(shape(name=text(maximum=32)))}))
        newer = gets(replies({"2XX": success(shape(name=text(maximum=256)))}))
        row = one(old, newer, "bound_relaxed")
        self.assertEqual(row["severity"], "breaking")
        self.assertEqual(row["where"], "response 2XX.name")

    def test_response_bound_tightening_is_a_notice(self):
        old = gets(replies({"2XX": success(shape(name=text(maximum=256)))}))
        newer = gets(replies({"2XX": success(shape(name=text(maximum=32)))}))
        self.assertEqual(one(old, newer, "bound_tightened")["severity"], "notice")

    def test_opening_a_response_object_is_breaking(self):
        old = gets(replies({"2XX": success(shape(name=text()))}))
        newer = gets(replies({"2XX": success(open_shape(name=text()))}))
        self.assertEqual(one(old, newer, "schema_opened")["severity"], "breaking")

    def test_closing_a_response_object_is_a_notice(self):
        old = gets(replies({"2XX": success(open_shape(name=text()))}))
        newer = gets(replies({"2XX": success(shape(name=text()))}))
        self.assertEqual(one(old, newer, "schema_closed")["severity"], "notice")

    def test_success_code_removal_is_breaking(self):
        old = gets(replies({"2XX": {"description": "Success"}, "204": {"description": "Gone"}}))
        newer = gets(replies({"2XX": {"description": "Success"}}))
        self.assertEqual(one(old, newer, "success_response_removed")["severity"], "breaking")

    def test_error_code_changes_are_notices(self):
        old = gets(replies({"2XX": {"description": "Success"}, "403": {"description": "Denied"},
                            "409": {"description": "Conflict"}}))
        newer = gets(replies({"2XX": {"description": "Success"}, "403": {"description": "Denied"},
                             "417": {"description": "Expectation Failed"}}))
        found = codes(old, newer)
        self.assertEqual(sorted(row[0] for row in found),
                         ["error_response_added", "error_response_removed"])
        self.assertTrue(all(row[1] == "notice" for row in found))

    def test_reply_becoming_unconstrained_is_breaking(self):
        old = gets(replies({"2XX": success(shape(kind=text()))}))
        newer = gets(replies({"2XX": success({})}))
        self.assertEqual(one(old, newer, "schema_replaced")["severity"], "breaking")

    def test_reply_narrowing_from_unconstrained_is_a_notice(self):
        old = gets(replies({"2XX": success({})}))
        newer = gets(replies({"2XX": success(shape(kind=text()))}))
        self.assertEqual(one(old, newer, "schema_replaced")["severity"], "notice")

    def test_request_becoming_unconstrained_is_a_notice(self):
        old = posts(operation(body=body(shape(kind=text()))))
        newer = posts(operation(body=body({})))
        self.assertEqual(one(old, newer, "schema_replaced")["severity"], "notice")

    def test_new_reply_branch_is_breaking(self):
        paid = {"type": "object", "properties": {"kind": {"const": "paid"}},
                "required": ["kind"], "additionalProperties": False}
        refunded = {"type": "object", "properties": {"kind": {"const": "refunded"}},
                    "required": ["kind"], "additionalProperties": False}
        old = posts(operation(responses={"2XX": success({"anyOf": [paid]})}))
        newer = posts(operation(responses={"2XX": success({"anyOf": [paid, refunded]})}))
        self.assertEqual(one(old, newer, "branch_added")["severity"], "breaking")


class ReportNoise(unittest.TestCase):
    def test_dropped_member_reports_exactly_one_row(self):
        old = posts(operation(body=body(shape(name=text(), coupon=text()))))
        newer = posts(operation(body=body(shape(name=text()))))
        report = diff.build_report(old, newer, "old", "new")
        self.assertEqual([row["code"] for row in report["changes"]], ["property_removed"])

    def test_added_member_reports_exactly_one_row(self):
        old = posts(operation(body=body(shape(name=text()))))
        newer = posts(operation(body=body(shape(name=text(), coupon=text()))))
        self.assertEqual([row["code"] for row in changes(old, newer)], ["property_required"])

    def test_whole_error_set_moves_in_one_row(self):
        old = gets(replies(plain_replies()))
        newer = gets(replies(plain_replies(guarded=True, versioned=True)))
        rows = changes(old, newer, "error_response_added")
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["new"], ["400", "403", "409", "412", "428", "503"])
        self.assertIn("400, 403, 409, 412, 428, 503", rows[0]["detail"])

    def test_error_set_shrink_is_grouped_the_same_way(self):
        old = gets(replies(plain_replies(versioned=True)))
        newer = gets(replies(plain_replies()))
        row = one(old, newer, "error_response_removed")
        self.assertEqual(row["severity"], "notice")
        self.assertEqual(row["where"], "responses")

    def test_truncated_code_list_still_reports_every_code(self):
        many = {str(code): {"description": "x"} for code in range(400, 412)}
        many["2XX"] = {"description": "Success"}
        old = gets(replies({"2XX": {"description": "Success"}}))
        newer = gets(replies(many))
        row = one(old, newer, "error_response_added")
        self.assertEqual(len(row["new"]), 12)  # the detail truncates, the row does not
        self.assertIn("(12 total)", row["detail"])


class EnumChanges(unittest.TestCase):
    @staticmethod
    def state(*values):
        return shape(state={"type": "string", "enum": list(values)})

    def test_request_enum_shrinking_is_breaking(self):
        old = posts(operation(body=body(self.state("new", "paid", "void"))))
        newer = posts(operation(body=body(self.state("new", "paid"))))
        self.assertEqual(one(old, newer, "values_reduced")["severity"], "breaking")

    def test_request_enum_growing_is_a_notice(self):
        old = posts(operation(body=body(self.state("new", "paid"))))
        newer = posts(operation(body=body(self.state("new", "paid", "void"))))
        self.assertEqual(one(old, newer, "values_widened")["severity"], "notice")

    def test_response_enum_growing_is_breaking(self):
        old = gets(replies({"2XX": success(self.state("new"))}))
        newer = gets(replies({"2XX": success(self.state("new", "void"))}))
        self.assertEqual(one(old, newer, "values_widened")["severity"], "breaking")

    def test_enum_replacement_is_always_breaking(self):
        old = posts(operation(body=body(self.state("new", "paid"))))
        newer = posts(operation(body=body(self.state("paid", "void"))))
        self.assertEqual(one(old, newer, "values_changed")["severity"], "breaking")

    def test_opaque_keywords_are_conservative(self):
        old = posts(operation(body=body(shape(code={"type": "string", "pattern": "^[A-Z]+$"}))))
        newer = posts(operation(body=body(shape(code={"type": "string",
                                                  "pattern": "^[A-Z0-9]+$"}))))
        self.assertEqual(one(old, newer, "schema_changed")["severity"], "breaking")


class StructureErrors(unittest.TestCase):
    def test_root_not_an_object(self):
        report = diff.build_report([], [], "old", "new")
        self.assertEqual(len(report["errors"]), 2)
        self.assertEqual(report["errors"][0]["detail"], "document root is not a JSON object")

    def test_missing_paths_object(self):
        report = diff.build_report({"openapi": "3.1.0"}, doc({}), "old", "new")
        self.assertEqual(report["errors"][0]["detail"], "document has no 'paths' object")

    def test_paths_must_be_templates(self):
        broken = {"openapi": "3.1.0", "paths": {"orders": {"get": operation()}}}
        report = diff.build_report(broken, doc({}), "old", "new")
        self.assertEqual(report["errors"][0]["path"], "orders")

    def test_unknown_method_key(self):
        broken = doc({"/a": {"frobnicate": operation()}})
        report = diff.build_report(broken, doc({"/a": {"get": operation()}}), "old", "new")
        self.assertEqual(report["errors"][0]["detail"], "path item key is not an HTTP method")

    def test_malformed_parameter_and_response_sections(self):
        broken = operation(parameters=[{"name": "x"}], responses={"2XX": "ok"})
        report = diff.build_report(gets(broken), gets(operation()), "old", "new")
        self.assertEqual(sorted(err["detail"] for err in report["errors"]),
                         ["parameter needs both 'name' and 'in'",
                          "response '2XX' is not a JSON object"])

    def test_duplicate_parameter_is_an_error(self):
        twice = operation(parameters=[parameter("q"), parameter("q", required=False)])
        report = diff.build_report(gets(twice), gets(operation()), "old", "new")
        self.assertIn("declared twice", report["errors"][0]["detail"])

    def test_errors_suppress_operation_diffing(self):
        old = doc({"/a": {"get": operation()}, "/gone": {"delete": operation()}})
        newer = doc({"/a": {"get": {"parameters": [], "responses": {}}}})
        report = diff.build_report(old, newer, "old", "new")
        self.assertEqual(report["changes"], [])
        self.assertTrue(report["errors"])

    def test_empty_paths_on_both_sides_is_clean(self):
        report = diff.build_report(doc({}), doc({}), "old", "new")
        self.assertTrue(report["ok"])


class ReportShape(unittest.TestCase):
    def test_counts_and_schema_fields(self):
        old = doc({"/a": {"get": operation()}, "/b": {"post": operation()}})
        newer = doc({"/a": {"get": operation(guarded=True)}, "/c": {"get": operation()}})
        report = diff.build_report(old, newer, "reviewed.json", "build.json")
        self.assertEqual(report["schema"], diff.REPORT_SCHEMA)
        self.assertEqual(report["sources"], {"old": "reviewed.json", "new": "build.json"})
        self.assertEqual(report["openapi"], {"old": "3.1.0", "new": "3.1.0"})
        self.assertEqual(report["counts"]["operations"], {"old": 2, "new": 2})
        self.assertEqual(report["counts"]["removed"], 1)
        self.assertEqual(report["counts"]["added"], 1)
        self.assertEqual(report["counts"]["compared"], 1)
        self.assertEqual(report["counts"]["breaking"], 2)  # guard_required plus operation_removed
        self.assertFalse(report["ok"])

    def test_rows_sort_by_path_method_where_code(self):
        old = doc({"/z": {"get": operation()},
                   "/a": {"get": operation(parameters=[parameter("q", maxLength=100)]),
                          "post": operation()}})
        newer = doc({"/z": {"get": operation(guarded=True)},
                     "/a": {"get": operation(parameters=[parameter("q", maxLength=8)]),
                            "post": operation(guarded=True)}})
        report = diff.build_report(old, newer, "old", "new")
        keys = [(row["path"], row["method"], row["where"], row["code"]) for row in report["changes"]]
        self.assertEqual(keys, sorted(keys))
        self.assertEqual(keys[0][0], "/a")

    def test_repeated_runs_are_identical(self):
        old = doc({"/a": {"post": operation(body=body(shape(name=text(), tag=text())))}})
        newer = doc({"/a": {"post": operation(guarded=True,
                                             body=body(shape(name=text(minimum=2))))}})
        first = json.dumps(diff.build_report(old, newer, "old", "new"), sort_keys=True)
        second = json.dumps(diff.build_report(old, newer, "old", "new"), sort_keys=True)
        self.assertEqual(first, second)

    def test_report_is_json_serializable(self):
        old = gets(operation(guarded=False, parameters=[parameter("q", maxLength=100)]))
        newer = gets(operation(guarded=True, parameters=[parameter("q", maxLength=8)]))
        report = diff.build_report(old, newer, "old", "new")
        self.assertIn("bound_tightened", json.dumps(report, sort_keys=True))

    def test_text_render_lists_every_row(self):
        old = gets(operation())
        newer = gets(operation(guarded=True))
        rendered = diff.render_text(diff.build_report(old, newer, "old.json", "new.json"))
        self.assertIn("[breaking] GET /o guard guard_required", rendered)
        self.assertIn("1 breaking, 0 notices", rendered)


class CommandLine(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="bloodline-openapi-diff-")

    def _write(self, name, payload):
        path = os.path.join(self.tmp, name)
        handle = open(path, "w", encoding="utf-8")
        handle.write(payload if isinstance(payload, str) else json.dumps(payload))
        handle.close()
        return path

    def _run(self, argv, stdin=""):
        return subprocess.run([sys.executable, "-B", DIFF] + argv, input=stdin,
                              capture_output=True, text=True)

    def test_clean_pair_exits_zero(self):
        api = self._write("api.json", doc({"/health": {"get": operation()}}))
        result = self._run([api, api])
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("0 breaking, 0 notices", result.stdout)

    def test_breaking_change_exits_one(self):
        old = self._write("old.json", gets(operation()))
        newer = self._write("new.json", gets(operation(guarded=True)))
        result = self._run([old, newer])
        self.assertEqual(result.returncode, 1)
        self.assertIn("guard_required", result.stdout)

    def test_notice_only_change_exits_zero(self):
        old = self._write("old.json", gets(operation(guarded=True)))
        newer = self._write("new.json", gets(operation(guarded=False)))
        result = self._run([old, newer, "--json"])
        self.assertEqual(result.returncode, 0)
        report = json.loads(result.stdout)
        self.assertTrue(report["ok"])
        self.assertEqual(report["counts"]["notices"], 1)

    def test_json_flag_writes_the_report(self):
        old = self._write("old.json", doc({"/health": {"get": operation()}}))
        newer = self._write("new.json", doc({"/gone": {"get": operation()}}))
        result = self._run([old, newer, "--json"])
        self.assertEqual(result.returncode, 1)
        report = json.loads(result.stdout)
        self.assertEqual(report["schema"], diff.REPORT_SCHEMA)
        self.assertEqual(sorted(row["code"] for row in report["changes"]),
                         ["operation_added", "operation_removed"])

    def test_dash_reads_either_side_from_stdin(self):
        api = doc({"/health": {"get": operation()}})
        path = self._write("api.json", api)
        self.assertEqual(self._run(["-", path], stdin=json.dumps(api)).returncode, 0)
        self.assertEqual(self._run([path, "-"], stdin=json.dumps(api)).returncode, 0)

    def test_both_sides_from_stdin_is_refused(self):
        payload = json.dumps(gets(operation())) + json.dumps(gets(operation(guarded=True)))
        result = self._run(["-", "-"], stdin=payload)
        self.assertEqual(result.returncode, 2)
        self.assertIn("only one side may be", json.loads(result.stdout)["error"]["detail"])

    def test_unparseable_document_exits_two(self):
        good = self._write("api.json", gets(operation()))
        junk = self._write("junk.json", "{not json")
        self.assertEqual(self._run([junk, good]).returncode, 2)
        self.assertEqual(self._run([good, junk]).returncode, 2)

    def test_missing_file_exits_two(self):
        good = self._write("api.json", gets(operation()))
        result = self._run([os.path.join(self.tmp, "absent.json"), good])
        self.assertEqual(result.returncode, 2)
        self.assertIn("cannot read", json.loads(result.stdout)["error"]["detail"])

    def test_unreadable_marker_exits_two(self):
        stale = self._write("stale.json", gets({"parameters": [], "responses": {}}))
        good = self._write("api.json", gets(operation()))
        result = self._run([stale, good, "--json"])
        self.assertEqual(result.returncode, 2)
        report = json.loads(result.stdout)
        self.assertEqual(report["counts"]["errors"], 1)
        self.assertFalse(report["ok"])

    def test_usage_errors_exit_two(self):
        self.assertEqual(self._run([]).returncode, 2)
        self.assertEqual(self._run([self._write("a.json", doc({}))]).returncode, 2)

    def test_in_process_main_matches_cli_severity(self):
        old = self._write("old.json", gets(operation()))
        newer = self._write("new.json", gets(operation(guarded=True)))
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = diff.main([old, newer, "--json"])
        self.assertEqual(code, 1)
        self.assertFalse(json.loads(out.getvalue())["ok"])


class WholeDocumentScenarios(unittest.TestCase):
    """End-to-end pairs shaped like a real release moving between two builds."""

    def test_a_release_that_only_adds_routes_passes(self):
        old = doc({"/health": {"get": operation()},
                   "/orders/{id}": {"get": operation(guarded=True,
                                                     parameters=[parameter("id", "path")])}})
        newer = doc({"/health": {"get": operation()},
                     "/orders/{id}": {"get": operation(guarded=True,
                                                       parameters=[parameter("id", "path")])},
                     "/orders": {"get": operation(guarded=True)}})
        report = diff.build_report(old, newer, "old", "new")
        self.assertTrue(report["ok"])
        self.assertEqual(report["counts"]["breaking"], 0)
        self.assertEqual(report["counts"]["notices"], 1)

    def test_locking_a_route_down_reports_every_client_visible_break(self):
        old = posts(operation(parameters=[parameter("id", "path")],
                              body=body(shape(quantity={"type": "integer", "minimum": 1,
                                                      "maximum": 100})),
                              responses={"2XX": success(shape(total={"type": "integer"}))}))
        newer = posts(operation(guarded=True, parameters=[parameter("id", "path"),
                                                         parameter("If-Match", "header")],
                                body=body(shape(quantity={"type": "integer", "minimum": 10,
                                                         "maximum": 20})),
                                responses={"2XX": {"description": "Success"}},
                                **{"x-bloodline-max-body": 1024}))
        report = diff.build_report(old, newer, "v1.json", "v2.json")
        found = sorted(row["code"] for row in report["changes"]
                       if row["severity"] == "breaking")
        self.assertEqual(found, ["body_limit_lowered", "bound_tightened", "bound_tightened",
                                "guard_required", "parameter_required_added",
                                "response_body_removed"])
        self.assertEqual(report["counts"]["breaking"], 6)
        self.assertFalse(report["ok"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
