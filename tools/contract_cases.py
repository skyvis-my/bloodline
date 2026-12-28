#!/usr/bin/env python3
"""Derive deterministic negative validation vectors from a Bloodline OpenAPI 3.1 document.

Three document shapes are covered: a plain object body, an action-tagged command body (the
``oneOf`` over closed ``{action, data}`` branches that ``bloodline/command_schema.blood``
emits), and the ``If-Match`` / ``Idempotency-Key`` header parameters a
``commands(...).versioned()`` route declares.

Every vector derived here expects a 4xx. Envelope and revision vectors necessarily carry a
body that is otherwise well formed, because the refusal under test happens after the
envelope gates, so the generator emits no case that asks a state-changing route to succeed.
"""

import argparse
import hashlib
import json
import sys

CATEGORIES = ("required", "malformed", "bounds", "extra", "denial")
KIND_ORDER = {
    "required": ("omit_required_member", "unknown_member_instead_of_required",
                 "command_action_omitted", "command_data_omitted", "command_no_branch_selected"),
    "malformed": ("member_type_string", "member_type_boolean", "member_type_null",
                  "member_type_decimal", "member_beyond_u64", "member_duplicate_key",
                  "member_escaped_alias", "root_array", "root_null", "root_number", "root_string",
                  "root_boolean", "truncated_json", "trailing_tokens", "empty_body",
                  "media_type_text_plain", "media_type_lookalike", "media_type_missing",
                  "command_action_type", "command_action_spacing", "command_action_overlong",
                  "command_action_unknown", "command_action_duplicate",
                  "command_action_escaped_alias", "command_data_type", "command_no_inventory",
                  "variant_member_type", "variant_duplicate_key",
                  "header_if_match_missing", "header_if_match_weak", "header_if_match_unquoted",
                  "header_if_match_wildcard", "header_if_match_list", "header_if_match_padded",
                  "header_if_match_overflow", "header_if_match_empty",
                  "header_idempotency_missing", "header_idempotency_empty",
                  "header_idempotency_spacing", "header_idempotency_del",
                  "header_idempotency_non_ascii", "header_idempotency_overlong",
                  "envelope_precedes_revision"),
    "bounds": ("below_minimum", "above_maximum", "far_above_maximum", "variant_below_minimum",
               "variant_above_maximum", "variant_far_above_maximum"),
    "extra": ("undeclared_member_closed", "undeclared_member_open", "undeclared_member_envelope",
              "undeclared_member_variant"),
    "denial": ("anonymous_denial", "anonymous_denial_precedes_validation"),
}
METHODS = ("get", "put", "post", "delete", "options", "head", "patch", "trace")
U64_MAX = 18446744073709551615
PATH_PARAM_VALUE = "1"
OPEN_OBJECT_NOTE = ("the object schema does not set additionalProperties:false, so an "
                    "undeclared member is contract-permitted")
OPEN_VECTOR_NOTE = ("additionalProperties is not false, so an undeclared member is "
                    "contract-permitted; the vector asserts the absence of a 4xx rather than any "
                    "specific success shape")
# The two members bloodline/envelope.blood accepts at the top level of a command body, and the
# longest action name its parser will carry.
ROOT_BODIES = [("root_array", "Body is a JSON array", "[]"),
                 ("root_null", "Body is null", "null"),
                 ("root_number", "Body is a bare number", "42"),
                 ("root_string", "Body is a bare string", "\"x\""),
                 ("root_boolean", "Body is a bare boolean", "true"),
                 ("truncated_json", "Body is truncated JSON", "{\"a\":"),
                 ("trailing_tokens", "Body has trailing tokens after one value", "{\"a\":1} true"),
                 ("empty_body", "Body is empty", "")]

COMMAND_MEMBERS = ("action", "data")
ENVELOPE_ACTION_LIMIT = 128
# The header pair bloodline/schema.blood emits for commands(...).versioned(). Their refusal
# statuses come from bloodline/revision.blood and bloodline/commands.blood, and no other header
# name has documented refusal semantics, so nothing else is derived from `in: header`.
IF_MATCH = "if-match"
IDEMPOTENCY_KEY = "idempotency-key"
STRONG_TAG = '"1"'
BODY_UNDERIVABLE_NOTE = ("the document describes no body for this refusal, so the vector asserts "
                         "the status and the protective headers only")
# Representative bodies for the media-type and empty-inventory vectors of a route whose schema
# accepts nothing, so the media gate is isolated rather than the parse gate.
EMPTY_INVENTORY_BODY = '{"action":"unlisted","data":{}}'
# Every If-Match spelling bloodline/revision.blood names as Precondition.Invalid, and the id of
# the refusal each one documents.
IF_MATCH_FAULTS = (
    ("header_if_match_weak", 'W/"1"', "a weak tag"),
    ("header_if_match_unquoted", "1", "an unquoted decimal"),
    ("header_if_match_wildcard", "*", "the wildcard"),
    ("header_if_match_list", '"1","2"', "a comma list"),
    ("header_if_match_padded", '"01"', "a decimal with a redundant leading zero"),
    ("header_if_match_overflow", '"%s"' % ("9" * 30), "a tag wider than the decimal bound"),
    ("header_if_match_empty", '""', "an empty tag"),
)
IDEMPOTENCY_FAULTS = (
    ("header_idempotency_empty", "", "an empty key"),
    ("header_idempotency_spacing", "ok 1", "an embedded space"),
    ("header_idempotency_del", "ok\x7f1", "the DEL byte"),
    ("header_idempotency_non_ascii", "ok\xe91", "a byte above 0x7f"),
)


class ContractDocumentError(Exception):
    """The document cannot support derived vectors."""


class _Warnings(list):
    def add(self, text):
        if text not in self:
            self.append(text)


def _rank(category, kind):
    order = KIND_ORDER.get(category, ())
    return order.index(kind) if kind in order else len(order)


def _token(part):
    return part.replace("~", "~0").replace("/", "~1")


def _pointer(path, method, *rest):
    return "/paths/%s/%s" % (_token(path), method) + "".join("/" + part for part in rest)


def _member(name):
    return json.dumps(name, ensure_ascii=False, separators=(",", ":"))


def _render(template, values):
    out = template
    for name in sorted(values, key=len, reverse=True):
        out = out.replace("{" + name + "}", values[name])
    return out


def _digest(*parts):
    return "blc-" + hashlib.sha256("\x00".join(parts).encode("utf-8")).hexdigest()[:12]


def load_document(text):
    try:
        doc = json.loads(text)
    except ValueError as exc:
        raise ContractDocumentError("document is not valid JSON: %s" % exc)
    if not isinstance(doc, dict):
        raise ContractDocumentError("document root must be a JSON object")
    version = doc.get("openapi")
    if not isinstance(version, str):
        raise ContractDocumentError("document is missing an openapi version string")
    if not version.startswith("3.1"):
        raise ContractDocumentError(
            "openapi %s is not supported; derived semantics assume 3.1" % version)
    if not isinstance(doc.get("paths"), dict):
        raise ContractDocumentError("document is missing a paths object")
    return doc


def _operations(doc):
    out = []
    for path in sorted(doc["paths"]):
        item = doc["paths"][path]
        if not isinstance(item, dict):
            raise ContractDocumentError("path %s is not an object" % path)
        for method in METHODS:
            if method not in item:
                continue
            if not isinstance(item[method], dict):
                raise ContractDocumentError(
                    "operation %s %s is not an object" % (method.upper(), path))
            out.append((path, method, item[method]))
    return out


def _guarded(operation, path, method, warnings):
    marker = operation.get("x-bloodline-guarded")
    responses = operation.get("responses")
    has_403 = isinstance(responses, dict) and "403" in responses
    if marker is True and not has_403:
        raise ContractDocumentError(
            "%s %s is marked guarded but advertises no 403 response" % (method.upper(), path))
    if marker is False and has_403:
        raise ContractDocumentError(
            "%s %s is marked public but advertises a 403 response" % (method.upper(), path))
    if marker is None:
        warnings.add("%s %s has no x-bloodline-guarded marker; guarded was inferred from the "
                     "advertised 403" % (method.upper(), path))
        return has_403
    return bool(marker)


def _path_parameters(operation, path):
    names = []
    for entry in operation.get("parameters") or []:
        if isinstance(entry, dict) and entry.get("in") == "path" and isinstance(
                entry.get("name"), str):
            names.append(entry["name"])
    params = [{"name": name, "value": PATH_PARAM_VALUE} for name in sorted(names)]
    values = dict((p["name"], p["value"]) for p in params)
    return params, _render(path, values)


def _integer(node):
    kind = node.get("type")
    return kind == "integer" or (isinstance(kind, list) and "integer" in kind)


def _limit(node, key, field, path, method, warnings):
    value = node.get(key)
    if value is None:
        return None
    if isinstance(value, bool) or not isinstance(value, int):
        warnings.add("member %s declares a non-integer %s; that bound is not derivable"
                     % (field, key))
        return None
    return value


def _schema_fields(schema, pointer, path, method, warnings):
    """One entry per required member the schema declares with a usable schema."""
    required = schema.get("required")
    if isinstance(required, list):
        required = sorted(r for r in required if isinstance(r, str))
    else:
        required = []
    properties = schema.get("properties")
    properties = properties if isinstance(properties, dict) else {}
    fields = []
    for name in required:
        node = properties.get(name)
        where = pointer + "/properties/" + _token(name)
        if not isinstance(node, dict):
            warnings.add("%s %s declares required member %s with no usable schema"
                         % (method.upper(), path, name))
            continue
        fields.append({"name": name, "integer": _integer(node), "pointer": where,
                       "minimum": _limit(node, "minimum", name, path, method, warnings),
                       "maximum": _limit(node, "maximum", name, path, method, warnings)})
        if not fields[-1]["integer"]:
            warnings.add("%s %s required member %s is not an integer; bounds cases are omitted"
                         % (method.upper(), path, name))
    return fields


def _refuses_all(schema):
    """The empty command inventory: `{"not":{}}`, the schema that accepts nothing."""
    return schema.get("not") == {}


def _valid_tag(tag):
    """Whether bloodline/envelope.blood would carry the tag at all."""
    if not tag.strip() or len(tag.encode("utf-8")) > ENVELOPE_ACTION_LIMIT:
        return False
    return all(ord(ch) >= 0x21 and ord(ch) != 0x7f for ch in tag)


def _declares_action(branch):
    """True for a branch written in the command envelope shape, even with an unusable tag."""
    if not isinstance(branch, dict):
        return False
    properties = branch.get("properties")
    return isinstance(properties, dict) and "action" in properties and "data" in properties


def _const_tag(branch):
    """The action a branch pins with a string const, or None."""
    properties = branch.get("properties")
    action = properties.get("action") if isinstance(properties, dict) else None
    if not isinstance(action, dict) or not isinstance(action.get("const"), str):
        return None
    return action["const"]


def _command_variants(schema, pointer, path, method, warnings):
    """Branches of an action-tagged `oneOf`, in declaration order, or nothing at all."""
    branches = schema.get("oneOf")
    if branches is None:
        return []
    if not isinstance(branches, list) or not branches:
        raise ContractDocumentError("%s %s declares oneOf that is not a non-empty list"
                                    % (method.upper(), path))
    envelope = [branch for branch in branches if _declares_action(branch)]
    if not envelope:
        warnings.add("%s %s declares oneOf alternatives that are not action-tagged command "
                     "envelopes; no vectors are derived from them" % (method.upper(), path))
        return []
    if len(envelope) != len(branches):
        raise ContractDocumentError(
            "%s %s mixes action-tagged oneOf branches with alternatives the envelope parser "
            "cannot select" % (method.upper(), path))
    where = pointer + "/oneOf"
    seen = {}
    out = []
    for index, branch in enumerate(envelope):
        at = "%s/%d" % (where, index)
        tag = _const_tag(branch)
        if tag is None:
            raise ContractDocumentError(
                "branch %s does not pin action with a string const; Bloodline emits a const for "
                "every command so a document cannot name one it does not dispatch" % at)
        if tag in seen:
            raise ContractDocumentError(
                "%s %s declares the action tag %s in branches %s and %s; a body that matches two "
                "branches is one oneOf refuses" % (method.upper(), path, tag, seen[tag], index))
        seen[tag] = index
        names = branch.get("required")
        names = sorted(n for n in names if isinstance(n, str)) if isinstance(names, list) else []
        if not set(COMMAND_MEMBERS) <= set(names):
            raise ContractDocumentError("branch %s does not require both action and data" % at)
        properties = branch["properties"]
        data = properties.get("data")
        if not isinstance(data, dict):
            raise ContractDocumentError("branch %s declares no data schema" % at)
        if not _valid_tag(tag):
            warnings.add("branch %s pins the action tag %r, which the envelope parser refuses; "
                         "no request can ever select it" % (at, tag))
        if branch.get("additionalProperties") is not False:
            warnings.add("branch %s leaves additionalProperties unset, so an extra envelope "
                         "member is contract-permitted; no envelope extra case is derived for it"
                         % at)
        data_at = "%s/properties/data" % at
        if data.get("additionalProperties") is not False:
            warnings.add("data for action %s leaves additionalProperties unset, so an undeclared "
                         "member inside it is contract-permitted and the command would run; no "
                         "extra case is derived for that envelope" % tag)
        out.append({"tag": tag, "pointer": at,
                    "action": "%s/properties/action/const" % at,
                    "required": "%s/required" % at,
                    "closed": branch.get("additionalProperties") is False,
                    "data": {"fields": _schema_fields(data, data_at, path, method, warnings),
                             "closed": data.get("additionalProperties") is False,
                             "pointer": data_at}})
    return out


def _field_value(field):
    """The smallest text that satisfies a declared member, matching `_valid_body`."""
    if not field["integer"]:
        return '"x"'
    return "%d" % (field["minimum"] if field["minimum"] is not None else 0)


def _other_value(field):
    """A second spelling of a declared member, so a repeated key is visibly a repeat."""
    if not field["integer"]:
        return '"y"'
    return "%d" % ((field["minimum"] if field["minimum"] is not None else 0) + 1)


def _add_member(text, extra):
    """Insert one member into the JSON object text `text`, which is at minimum `{}`."""
    return "{" + (text[1:-1] + "," if len(text) > 2 else "") + extra + "}"


def _unlisted(tags):
    taken = set(tags)
    name = "unlisted"
    while name in taken:
        name += "_"
    return name


def _header_parameters(operation, path, method, warnings):
    """The versioned header parameters a document declares, in declaration order."""
    out = []
    entries = operation.get("parameters") or []
    for position, entry in enumerate(entries if isinstance(entries, list) else []):
        if not isinstance(entry, dict) or entry.get("in") != "header":
            continue
        name = entry.get("name")
        if not isinstance(name, str) or name.lower() not in (IF_MATCH, IDEMPOTENCY_KEY):
            if isinstance(name, str) and entry.get("required") is True:
                warnings.add("%s %s requires the header %s, which is not one of Bloodline's "
                             "versioned headers; its refusal is not derivable, so no case names "
                             "it" % (method.upper(), path, name))
            continue
        schema = entry.get("schema") if isinstance(entry.get("schema"), dict) else {}
        maximum = schema.get("maxLength")
        limit = maximum if isinstance(maximum, int) and not isinstance(maximum, bool) else None
        out.append({"name": name.lower(), "declared": name,
                    "required": entry.get("required") is True,
                    "max_length": min(limit, ENVELOPE_ACTION_LIMIT) if limit is not None
                                    else ENVELOPE_ACTION_LIMIT,
                    "sample": STRONG_TAG if name.lower() == IF_MATCH else "contract-case",
                    "pointer": "/paths/%s/%s/parameters/%d" % (_token(path), method, position)})
    return out


def _request_body(operation, path, method, warnings):
    body = operation.get("requestBody")
    if body is None:
        return None
    if not isinstance(body, dict) or not isinstance(body.get("content"), dict):
        raise ContractDocumentError(
            "requestBody on %s %s has no content object" % (method.upper(), path))
    content = body["content"]
    if "application/json" in content:
        media = "application/json"
    elif len(content) == 1:
        media = sorted(content)[0]
        warnings.add("%s %s declares %s rather than application/json; vectors assume a JSON "
                     "decoder" % (method.upper(), path, media))
    else:
        raise ContractDocumentError("%s %s declares no application/json request body"
                                    % (method.upper(), path))
    if "$ref" in json.dumps(content[media]):
        raise ContractDocumentError("$ref on %s %s is not supported; Bloodline emits inline "
                                    "schemas" % (method.upper(), path))
    media_node = content[media]
    schema = media_node.get("schema") if isinstance(media_node, dict) else None
    pointer = _pointer(path, method, "requestBody", "content", _token(media), "schema")
    if not isinstance(schema, dict):
        raise ContractDocumentError("schema on %s %s is not an object" % (method.upper(), path))
    if _refuses_all(schema):
        warnings.add("%s %s declares the empty command inventory, whose schema accepts nothing; "
                     "every vector for it asserts a refusal" % (method.upper(), path))
        return {"fields": [], "variants": [], "refuses_all": True, "closed": True,
                "pointer": pointer}
    variants = _command_variants(schema, pointer, path, method, warnings)
    if variants:
        return {"fields": [], "variants": variants, "refuses_all": False,
                "closed": all(variant["closed"] for variant in variants), "pointer": pointer}
    fields = _schema_fields(schema, pointer, path, method, warnings)
    if "additionalProperties" not in schema:
        warnings.add("%s %s leaves additionalProperties unset; %s"
                     % (method.upper(), path, OPEN_OBJECT_NOTE))
    return {"fields": fields, "variants": [], "refuses_all": False,
            "closed": schema.get("additionalProperties") is False, "pointer": pointer}


def _valid_body(fields):
    parts = []
    for field in sorted(fields, key=lambda f: f["name"]):
        if not field["integer"]:
            parts.append('%s:"x"' % _member(field["name"]))
        else:
            parts.append("%s:%d" % (_member(field["name"]),
                                    field["minimum"] if field["minimum"] is not None else 0))
    return "{" + ",".join(parts) + "}"


def _with_member(fields, extra):
    return _add_member(_valid_body(fields), extra)


def _undeclared(fields):
    taken = set(f["name"] for f in fields)
    name = "undeclared"
    while name in taken:
        name += "_"
    return name


def _tag_text(tag):
    return json.dumps(tag, ensure_ascii=False, separators=(",", ":"))


def _envelope(tag, members):
    return '{"action":%s,"data":%s}' % (_tag_text(tag), members)



class _Operation:
    def __init__(self, doc, path, method, operation, guarded, params, rendered, body, headers,
                 warnings):
        self.doc = doc
        self.path = path
        self.method = method
        self.guarded = guarded
        self.params = params
        self.rendered = rendered
        self.body = body
        self.fields = body["fields"] if body else []
        self.variants = body["variants"] if body else []
        self.refuses_all = bool(body and body["refuses_all"])
        self.commands = bool(self.variants or self.refuses_all)
        self.declared = headers
        self.closed = bool(body and body["closed"])
        self.pointer = body["pointer"] if body else _pointer(path, method)
        self.responses = operation.get("responses") if isinstance(operation.get("responses"),
                                                                 dict) else {}
        self.valid_body = self._primary_body()
        self.warnings = warnings

    def _primary_body(self):
        """A body that clears every gate under test, so a vector isolates the one it names."""
        if self.variants:
            first = self.variants[0]
            return _envelope(first["tag"], _valid_body(first["data"]["fields"]))
        if self.refuses_all:
            return EMPTY_INVENTORY_BODY
        if self.fields:
            return _valid_body(self.fields)
        return None

    def json_headers(self, value="application/json"):
        return [{"name": "content-type", "value": value}]

    def versioned_headers(self, drop=None, replace=None):
        """The declared versioned headers, complete, minus or overriding one field."""
        out = self.json_headers()
        for entry in self.declared:
            if entry["name"] == drop:
                continue
            out.append({"name": entry["name"],
                        "value": (replace or {}).get(entry["name"], entry["sample"])})
        return out

    def advertises(self, code):
        return code in self.responses

    def case(self, category, kind, summary, body, where, headers=None, status=422,
             expect_body=None, advisory=None, credentials=None):
        credentials = credentials or ("credentialed" if self.guarded else "anonymous")
        if isinstance(status, int) and status >= 400:
            expect_headers = [
                {"name": "content-type", "match": "prefix", "value": "application/json"},
                {"name": "cache-control", "match": "exact", "value": "no-store"},
                {"name": "x-content-type-options", "match": "exact", "value": "nosniff"},
            ]
            if status != 422 and expect_body is None:
                advisory = advisory or BODY_UNDERIVABLE_NOTE
        else:
            expect_headers = []
        if status == 422:
            expect_body = {"error": "invalid"}
        parts = [self.path, self.method, category, kind, credentials, body or ""]
        if self.commands:
            parts.extend([where, json.dumps(headers, sort_keys=True)])
        record = {
            "id": _digest(*parts),
            "category": category,
            "kind": kind,
            "summary": summary,
            "guarded": self.guarded,
            "request": {
                "method": self.method.upper(),
                "path_template": self.path,
                "path": self.rendered,
                "path_parameters": self.params,
                "headers": self.json_headers() if headers is None else headers,
                "body": body,
                "credentials": credentials,
            },
            "expect": {"status": status, "body": expect_body, "headers": expect_headers},
            "provenance": {"pointer": where, "openapi": self.doc.get("openapi"),
                           "guarded": self.guarded},
        }
        if advisory:
            record["advisory"] = advisory
        return record

    def required_cases(self):
        if self.variants:
            return self.command_required_cases()
        out = []
        for target in self.fields:
            name = target["name"]
            kept = [f for f in self.fields if f["name"] != name]
            if kept:
                body = _valid_body(kept)
            else:
                body = "{}"
            out.append(self.case(
                "required", "omit_required_member",
                "Required member %s is absent" % name, body, target["pointer"] + "/required"))
            unknown = _undeclared(self.fields)
            out.append(self.case(
                "required", "unknown_member_instead_of_required",
                "Required member %s is replaced by the undeclared member %s" % (name, unknown),
                "{%s:0}" % _member(unknown), target["pointer"]))
        return out

    def command_required_cases(self):
        """Envelope-level omissions, taken on the primary branch every branch shares."""
        variant = self.variants[0]
        data = _valid_body(variant["data"]["fields"])
        unknown = _undeclared([{"name": name} for name in COMMAND_MEMBERS])
        return [
            self.case("required", "command_action_omitted",
                      "Envelope carries data but names no action",
                      '{"data":%s}' % data, variant["required"]),
            self.case("required", "command_data_omitted",
                      "Envelope names action %s and carries no data" % variant["tag"],
                      '{"action":%s}' % _tag_text(variant["tag"]), variant["required"]),
            self.case("required", "command_no_branch_selected",
                      "Body carries only the undeclared member %s, so it selects no branch"
                      % unknown, "{%s:0}" % _member(unknown), variant["pointer"]),
        ]

    def malformed_cases(self):
        out = []
        for field in self.fields:
            name = field["name"]
            if not field["integer"]:
                continue
            key = _member(name)
            low = field["minimum"] if field["minimum"] is not None else 0
            where = field["pointer"]
            out.append(self.case("malformed", "member_type_string",
                                 "Member %s is a JSON string" % name,
                                 "{%s:\"%d\"}" % (key, low), where + "/type"))
            out.append(self.case("malformed", "member_type_boolean",
                                 "Member %s is a JSON boolean" % name,
                                 "{%s:true}" % key, where + "/type"))
            out.append(self.case("malformed", "member_type_null",
                                 "Member %s is null" % name, "{%s:null}" % key, where + "/type"))
            out.append(self.case("malformed", "member_type_decimal",
                                 "Member %s is a non-integral number" % name,
                                 "{%s:2.5}" % key, where + "/type"))
            out.append(self.case("malformed", "member_beyond_u64",
                                 "Member %s is beyond the u64 decoder domain" % name,
                                 "{%s:%d}" % (key, U64_MAX + 1), where))
            out.append(self.case("malformed", "member_duplicate_key",
                                 "Member %s is repeated" % name,
                                 "{%s:%d,%s:%d}" % (key, low, key, low + 1), where))
            if name.isascii():
                escaped = "".join("\\u%04x" % ord(ch) for ch in name)
                out.append(self.case("malformed", "member_escaped_alias",
                                     "Member %s is repeated through an escaped alias" % name,
                                     "{\"%s\":%d,%s:%d}" % (escaped, low + 1, key, low), where))
        if self.commands:
            out.extend(self.command_malformed_cases())
            out.extend(self.variant_malformed_cases())
        if self.body is not None:
            for kind, summary, body in ROOT_BODIES:
                out.append(self.case("malformed", kind, summary, body, self.pointer))
            media = 415 if (self.commands and self.advertises("415")) else 422
            out.append(self.case("malformed", "media_type_text_plain",
                                 "Body is offered as text/plain", self.valid_body, self.pointer,
                                 headers=self.json_headers("text/plain; charset=utf-8"),
                                 status=media))
            out.append(self.case("malformed", "media_type_lookalike",
                                 "Body is offered with a lookalike media type", self.valid_body,
                                 self.pointer, headers=self.json_headers("application/jsonp"),
                                 status=media))
            out.append(self.case("malformed", "media_type_missing",
                                 "Body is offered with no content type", self.valid_body,
                                 self.pointer, headers=[], status=media))
        out.extend(self.header_cases())
        return out

    def command_malformed_cases(self):
        """Each way the action member of an envelope stops naming a declared branch."""
        out = []
        if self.refuses_all:
            out.append(self.case("malformed", "command_no_inventory",
                                 "The inventory is empty, so a well formed envelope still names "
                                 "no branch", EMPTY_INVENTORY_BODY, self.pointer))
            return out
        tags = [variant["tag"] for variant in self.variants]
        unlisted = _unlisted(tags)
        overlong = "a" * (ENVELOPE_ACTION_LIMIT + 1)
        escaped = "".join("\\u%04x" % ord(ch) for ch in "action")
        for variant in self.variants:
            tag = variant["tag"]
            data = _valid_body(variant["data"]["fields"])
            where = variant["action"]
            partner = next((t for t in tags if t != tag), tag)
            out.append(self.case("malformed", "command_action_type",
                                 "Member action is a number rather than the tag %s" % tag,
                                 '{"action":1,"data":%s}' % data, where))
            out.append(self.case("malformed", "command_action_spacing",
                                 "Member action is %s wrapped in spacing the parser refuses" % tag,
                                 '{"action":" %s ","data":%s}' % (tag, data), where))
            out.append(self.case("malformed", "command_action_overlong",
                                 "Member action is longer than the %d byte ceiling"
                                 % ENVELOPE_ACTION_LIMIT,
                                 '{"action":%s,"data":%s}' % (_tag_text(overlong), data), where))
            out.append(self.case("malformed", "command_action_unknown",
                                 "Member action is the well formed tag %s, which no branch "
                                 "declares" % unlisted,
                                 _envelope(unlisted, data), variant["pointer"]))
            out.append(self.case("malformed", "command_action_duplicate",
                                 "Member action is repeated" if partner == tag else
                                 "Member action is repeated as %s and %s" % (tag, partner),
                                 '{"action":%s,"action":%s,"data":%s}'
                                 % (_tag_text(tag), _tag_text(partner), data), where))
            out.append(self.case("malformed", "command_action_escaped_alias",
                                 "Member action is repeated through an escaped alias",
                                 '{"%s":%s,"action":%s,"data":%s}'
                                 % (escaped, _tag_text(tag), _tag_text(partner), data), where))
            out.append(self.case("malformed", "command_data_type",
                                 "Member data is a JSON array instead of an object",
                                 '{"action":%s,"data":[]}' % _tag_text(tag),
                                 variant["pointer"] + "/properties/data"))
        return out

    def _data_text(self, variant, replace=None):
        """A branch's data object with every other required member left valid."""
        parts = []
        for field in sorted(variant["data"]["fields"], key=lambda f: f["name"]):
            value = (replace or {}).get(field["name"], _field_value(field))
            parts.append("%s:%s" % (_member(field["name"]), value))
        return "{" + ",".join(parts) + "}"

    def variant_malformed_cases(self):
        out = []
        for variant in self.variants:
            for field in variant["data"]["fields"]:
                name = field["name"]
                key = _member(name)
                wrong = '"x"' if field["integer"] else "2"
                note = "a JSON string" if field["integer"] else "a bare number"
                out.append(self.case("malformed", "variant_member_type",
                                     "Action %s carries member %s as %s" % (variant["tag"], name,
                                                                            note),
                                     _envelope(variant["tag"],
                                               self._data_text(variant, {name: wrong})),
                                     field["pointer"] + "/type"))
                out.append(self.case("malformed", "variant_duplicate_key",
                                     "Action %s repeats member %s inside its data"
                                     % (variant["tag"], name),
                                     _envelope(variant["tag"],
                                               _add_member(self._data_text(variant),
                                                           "%s:%s" % (key, _other_value(field)))),
                                     variant["data"]["pointer"]))
        return out

    def bounds_cases(self):
        out = self.variant_bounds_cases() if self.variants else []
        for field in self.fields:
            if not field["integer"]:
                continue
            key = _member(field["name"])
            minimum, maximum = field["minimum"], field["maximum"]
            if minimum is None and maximum is None:
                self.warnings.add("member %s declares no minimum or maximum; bounds cases are "
                                  "not derivable" % field["pointer"])
                continue
            if minimum is not None:
                below = minimum - 1 if minimum > 0 else -1
                note = "below the declared minimum" if minimum > 0 else "negative"
                out.append(self.case("bounds", "below_minimum",
                                     "Member %s is %s (%d)" % (field["name"], note, below),
                                     "{%s:%d}" % (key, below), field["pointer"] + "/minimum"))
            if maximum is not None:
                above = maximum + 1 if maximum < U64_MAX else U64_MAX + 1
                note = "above the declared maximum" if maximum < U64_MAX else "beyond the domain"
                out.append(self.case("bounds", "above_maximum",
                                     "Member %s is %s (%d)" % (field["name"], note, above),
                                     "{%s:%d}" % (key, above), field["pointer"] + "/maximum"))
                if minimum is not None and maximum > minimum:
                    out.append(self.case("bounds", "far_above_maximum",
                                         "Member %s is far above the declared maximum"
                                         % field["name"], "{%s:%d}" % (key, U64_MAX),
                                         field["pointer"] + "/maximum"))
        return out

    def variant_bounds_cases(self):
        """The same edges the plain path derives, carried inside a branch's data envelope."""
        out = []
        for variant in self.variants:
            for field in variant["data"]["fields"]:
                if not field["integer"]:
                    continue
                name = field["name"]
                minimum, maximum = field["minimum"], field["maximum"]
                if minimum is None and maximum is None:
                    self.warnings.add("member %s declares no minimum or maximum; bounds cases are "
                                      "not derivable" % field["pointer"])
                    continue
                if minimum is not None:
                    below = minimum - 1 if minimum > 0 else -1
                    note = "below the declared minimum" if minimum > 0 else "negative"
                    out.append(self.case("bounds", "variant_below_minimum",
                                         "Action %s carries member %s %s (%d)"
                                         % (variant["tag"], name, note, below),
                                         _envelope(variant["tag"],
                                                   self._data_text(variant, {name: "%d" % below})),
                                         field["pointer"] + "/minimum"))
                if maximum is not None:
                    above = maximum + 1 if maximum < U64_MAX else U64_MAX + 1
                    note = ("above the declared maximum" if maximum < U64_MAX
                            else "beyond the domain")
                    out.append(self.case("bounds", "variant_above_maximum",
                                         "Action %s carries member %s %s (%d)"
                                         % (variant["tag"], name, note, above),
                                         _envelope(variant["tag"],
                                                   self._data_text(variant, {name: "%d" % above})),
                                         field["pointer"] + "/maximum"))
                    if minimum is not None and maximum > minimum:
                        out.append(self.case("bounds", "variant_far_above_maximum",
                                             "Action %s carries member %s far above the declared "
                                             "maximum" % (variant["tag"], name),
                                             _envelope(variant["tag"],
                                                       self._data_text(variant,
                                                                       {name: "%d" % U64_MAX})),
                                             field["pointer"] + "/maximum"))
        return out

    def extra_cases(self):
        if self.variants:
            return self.command_extra_cases()
        if self.refuses_all:
            return []
        name = _undeclared(self.fields)
        body = _with_member(self.fields, '%s:"x"' % _member(name))
        summary = "Undeclared member %s accompanies every required member" % name
        where = self.pointer + "/additionalProperties"
        if self.closed:
            return [self.case("extra", "undeclared_member_closed", summary, body, where)]
        return [self.case("extra", "undeclared_member_open", summary, body, where, status="2xx",
                          advisory=OPEN_VECTOR_NOTE)]

    def command_extra_cases(self):
        """Closed envelopes only: an accepted extra member would run the command."""
        out = []
        envelope_name = _undeclared([{"name": name} for name in COMMAND_MEMBERS])
        for variant in self.variants:
            data = self._data_text(variant)
            tag = variant["tag"]
            if variant["closed"]:
                out.append(self.case("extra", "undeclared_member_envelope",
                                     "Envelope for action %s carries the undeclared member %s "
                                     "beside both declared members" % (tag, envelope_name),
                                     _add_member(_envelope(tag, data),
                                                 '%s:"x"' % _member(envelope_name)),
                                     variant["pointer"] + "/additionalProperties"))
            name = _undeclared(variant["data"]["fields"])
            if variant["data"]["closed"]:
                out.append(self.case("extra", "undeclared_member_variant",
                                     "Data for action %s carries the undeclared member %s"
                                     % (tag, name),
                                     _envelope(tag, _add_member(data, '%s:"x"' % _member(name))),
                                     variant["data"]["pointer"] + "/additionalProperties"))
        return out

    def header_cases(self):
        """The versioned gates, each isolated on a request that clears every earlier check."""
        out = []
        if not self.declared:
            return out
        if self.valid_body is None:
            self.warnings.add("%s %s declares versioned headers but no derivable request body; "
                              "the revision vectors need one that reaches the header gate, so "
                              "none are derived" % (self.method.upper(), self.path))
            return out
        optional = "%s without required:true; the document permits omitting it, so no omission " \
                   "vector is derived"
        for entry in self.declared:
            name = entry["name"]
            marker = "%s %s declares %s" % (self.method.upper(), self.path, entry["declared"])
            missing = self.versioned_headers(drop=name)
            if name == IF_MATCH:
                if entry["required"]:
                    out.append(self.case("malformed", "header_if_match_missing",
                                         "No If-Match field arrives, so no revision was read",
                                         self.valid_body, entry["pointer"], headers=missing,
                                         status=428))
                else:
                    self.warnings.add(optional % marker)
                for kind, value, note in IF_MATCH_FAULTS:
                    replaced = self.versioned_headers(replace={IF_MATCH: value})
                    out.append(self.case("malformed", kind, "If-Match carries %s" % note,
                                         self.valid_body, entry["pointer"], status=400,
                                         headers=replaced))
                continue
            if entry["required"]:
                out.append(self.case("malformed", "header_idempotency_missing",
                                     "No Idempotency-Key field arrives, so the write has no "
                                     "identity to replay", self.valid_body, entry["pointer"],
                                     headers=missing))
            else:
                self.warnings.add(optional % marker)
            faults = list(IDEMPOTENCY_FAULTS)
            faults.append(("header_idempotency_overlong",
                           "k" * (entry["max_length"] + 1),
                           "a key past the declared %d byte bound" % entry["max_length"]))
            for kind, value, note in faults:
                out.append(self.case("malformed", kind, "Idempotency-Key carries %s" % note,
                                     self.valid_body, entry["pointer"],
                                     headers=self.versioned_headers(
                                         replace={IDEMPOTENCY_KEY: value})))
        if self.fields or self.variants:
            out.append(self.case("malformed", "envelope_precedes_revision",
                                 "An envelope that validates as refused still never reaches the "
                                 "revision precondition", "{}", self.pointer,
                                 headers=self.versioned_headers(drop=IF_MATCH)))
        return out

    def denial_cases(self):
        if not self.guarded:
            return []
        where = _pointer(self.path, self.method, "x-bloodline-guarded")
        out = [self.case("denial", "anonymous_denial",
                         "Anonymous request is refused before any handler runs",
                         self.valid_body, where, headers=[], credentials="anonymous",
                         status=403, expect_body={"error": "denied"})]
        if self.fields or self.commands:
            out.append(self.case("denial", "anonymous_denial_precedes_validation",
                                 "Anonymous request with an invalid body still yields 403",
                                 "{}", where, headers=self.json_headers(),
                                 credentials="anonymous", status=403,
                                 expect_body={"error": "denied"}))
        return out


def build_cases(doc, categories=None):
    wanted = set(CATEGORIES) if categories is None else set(categories)
    unknown = sorted(wanted.difference(CATEGORIES))
    if unknown:
        raise ContractDocumentError("unknown categories: %s" % ", ".join(unknown))
    warnings = _Warnings()
    cases = []
    any_credentialed = False
    advertises_413 = False
    for path, method, operation in _operations(doc):
        guarded = _guarded(operation, path, method, warnings)
        params, rendered = _path_parameters(operation, path)
        body = _request_body(operation, path, method, warnings)
        declared = _header_parameters(operation, path, method, warnings)
        current = _Operation(doc, path, method, operation, guarded, params, rendered, body,
                             declared, warnings)
        responses = operation.get("responses")
        if isinstance(responses, dict) and "413" in responses and "x-bloodline-max-body" not in operation:
            advertises_413 = True
        if guarded and (current.fields or current.variants):
            any_credentialed = True
        if "denial" in wanted:
            cases.extend(current.denial_cases())
        if current.fields or current.variants or current.refuses_all:
            for category, builder in (("required", current.required_cases),
                                      ("malformed", current.malformed_cases),
                                      ("bounds", current.bounds_cases),
                                      ("extra", current.extra_cases)):
                if category in wanted:
                    cases.extend(builder())
        elif "malformed" in wanted:
            cases.extend(current.header_cases())
    if advertises_413:
        warnings.add("advertised 413 responses cannot be turned into vectors: the document "
                     "publishes no body-size limit")
    if any_credentialed:
        warnings.add("validation cases on guarded operations carry credentials=credentialed; the "
                     "document marks guarding with x-bloodline-guarded and discloses no security "
                     "scheme, so access must be supplied out of band")
    refused = dict((case["expect"]["status"], True) for case in cases)
    if 415 in refused:
        warnings.add("command routes refuse a wrong media type with 415 before the envelope is "
                     "read; the vectors assert the status alone")
    if 428 in refused or 400 in refused:
        warnings.add("revision vectors carry an envelope that passes every earlier gate, so the "
                     "428 and 400 refusals must come from the header gate itself; they attempt a "
                     "write and expect to be refused")
    cases.sort(key=lambda c: (c["request"]["path_template"], c["request"]["method"],
                              CATEGORIES.index(c["category"]), c["request"]["credentials"],
                              _rank(c["category"], c["kind"]),
                              json.dumps(c["request"]["body"], ensure_ascii=False), c["id"]))
    counts = dict((name, 0) for name in CATEGORIES)
    for case in cases:
        counts[case["category"]] += 1
    info = doc.get("info") if isinstance(doc.get("info"), dict) else {}
    return {"openapi": doc["openapi"], "title": info.get("title"),
            "document_version": info.get("version"), "source": None,
            "counts": {"total": len(cases), "by_category": counts},
            "warnings": list(warnings), "cases": cases}


def render(payload, fmt, indent=2):
    if fmt == "jsonl":
        return "\n".join(json.dumps(case, ensure_ascii=False, sort_keys=True)
                         for case in payload["cases"])
    if fmt == "md":
        lines = ["# Contract cases", "",
                 "Document: %s (openapi %s, version %s)" % (payload["title"], payload["openapi"],
                                                             payload["document_version"]),
                 "Total: %d" % payload["counts"]["total"], ""]
        if payload["warnings"]:
            lines += ["## Warnings", ""] + ["- %s" % w for w in payload["warnings"]] + [""]
        lines += ["| id | category | kind | method | path | credentials | body | expect |",
                  "|---|---|---|---|---|---|---|---|"]
        for case in payload["cases"]:
            request, expect = case["request"], case["expect"]
            expect_body = "" if expect["body"] is None else json.dumps(
                expect["body"], ensure_ascii=False, sort_keys=True)
            lines.append("| %s | %s | %s | %s | %s | %s | `%s` | %s %s |" % (
                case["id"], case["category"], case["kind"], request["method"],
                request["path_template"], request["credentials"],
                (request["body"] or "(empty)").replace("|", "\\|"),
                expect["status"], expect_body))
        return "\n".join(lines)
    return json.dumps(payload, ensure_ascii=False, indent=indent or None, sort_keys=True)


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="contract_cases",
        description="Generate deterministic negative validation vectors from a Bloodline "
                    "OpenAPI 3.1 JSON document: plain object bodies, action-tagged command "
                    "envelopes (oneOf over const action plus data) and the If-Match / "
                    "Idempotency-Key parameters a versioned command set declares. "
                    "Offline only: no requests are sent.")
    parser.add_argument("document", nargs="?", default="-",
                        help="OpenAPI JSON path, or - for stdin")
    parser.add_argument("--out", help="write here instead of stdout")
    parser.add_argument("--format", choices=("json", "jsonl", "md"), default="json")
    parser.add_argument("--category", action="append", choices=CATEGORIES, metavar="NAME",
                        help="limit output to one category; repeatable")
    parser.add_argument("--indent", type=int, default=2, help="json indent, 0 for one line")
    parser.add_argument("--quiet", action="store_true", help="suppress the stderr summary")
    args = parser.parse_args(argv)

    if args.document == "-":
        text = sys.stdin.read()
    else:
        try:
            with open(args.document, encoding="utf-8") as handle:
                text = handle.read()
        except OSError as exc:
            sys.stderr.write("contract_cases: cannot read %s: %s\n" % (args.document, exc))
            return 2
    try:
        payload = build_cases(load_document(text), args.category)
    except ContractDocumentError as exc:
        sys.stderr.write("contract_cases: %s\n" % exc)
        return 3
    payload["source"] = None if args.document == "-" else args.document
    output = render(payload, args.format, args.indent) + "\n"
    if args.out:
        try:
            with open(args.out, "w", encoding="utf-8") as handle:
                handle.write(output)
        except OSError as exc:
            sys.stderr.write("contract_cases: cannot write %s: %s\n" % (args.out, exc))
            return 2
    else:
        sys.stdout.write(output)
    if not args.quiet:
        counts = payload["counts"]["by_category"]
        sys.stderr.write("contract_cases: %d cases from %s [%s]\n" % (
            payload["counts"]["total"], args.document,
            " ".join("%s=%d" % (name, counts[name]) for name in CATEGORIES)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
