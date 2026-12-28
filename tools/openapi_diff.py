#!/usr/bin/env python3
"""Compatibility gate that diffs two serialized Bloodline OpenAPI documents.

Bloodline's ``App.openapi`` writes one operation object per registered route. Each carries the
access markers (``x-bloodline-guarded``, ``x-bloodline-verified``, ``x-bloodline-protected``), the
``x-bloodline-owner`` and ``x-bloodline-max-body`` limits, an ``x-bloodline-contract``/
``x-bloodline-middleware`` description block, a ``parameters`` list embedding one
``Argument.schema`` per declared argument, a ``requestBody`` whose schema comes from ``Shape.schema``
or ``command_schema``, and a ``responses`` map holding ``2XX`` plus the fixed error codes. Those
fields are the whole contract a client is generated from, so a change to any of them is a change
callers must survive.

One principle decides severity. A **request** change that narrows the set of calls the server
accepts is breaking: a new guard, a new required argument, a tighter bound, a smaller body limit, a
closed object, a dropped media type, a removed operation. A **response** change that widens what
the server may send back is breaking: a dropped member, a relaxed bound, an opened object, a
rewritten reply shape. Everything else -- widening acceptance, narrowing a promise, adding an
optional member, documenting one more response code -- is a notice, because clients built against
the baseline keep working.

Adding a member to a *response* is always a notice even when required: a client ignores what it was
never told about. Dropping a member from a *request* is breaking only when the new schema closes
the object (``additionalProperties: false``, which every strict ``Shape`` exports), because an
otherwise-valid document now carries a member nobody names.

Keys that describe the server rather than the contract -- ``x-bloodline-field``, whose effect is the
request body schema that is diffed anyway, and every ``description`` -- are walked past.

``tools/policy.py`` answers *who may call*; this tool answers *can callers keep calling*. Run both:
a guarded-to-public flip is compatible (notice here) and is exactly what policy.py escalates.

Usage
-----
    python3 tools/openapi_diff.py OLD.json NEW.json
    python3 tools/openapi_diff.py OLD.json NEW.json --json
    git show HEAD:reviewed.openapi.json | python3 tools/openapi_diff.py - NEW.json
    "$tmp/contract" | python3 tools/openapi_diff.py reviewed.json -

Inputs
------
``OLD``  Baseline document -- the published contract. ``-`` reads it from stdin.
``NEW``  Candidate document -- the build under review. ``-`` reads it from stdin.
At most one side may be ``-``: stdin is one stream, and an OpenAPI document is read from it whole.

Output
------
Human-readable text by default. ``--json`` writes one machine-readable report to stdout instead,
suitable for a CI artifact or a follow-up ``jq`` step.

Exit codes
----------
    0  no breaking change: every client built against OLD still builds against NEW
    1  at least one breaking change (see ``changes``)
    2  the tool could not decide -- unparseable JSON, unreadable file, bad arguments, or a document
       whose Bloodline metadata cannot be read. An unreadable or self-contradictory access marker
       is never guessed at, and operations are not diffed when either document is malformed.

Change codes
------------
Operations: ``operation_removed``, ``operation_added``, ``guard_required``, ``guard_relaxed``,
``protected_required``, ``protected_relaxed``, ``owner_changed``, ``body_limit_lowered``,
``body_limit_raised``, ``contract_changed``, ``middleware_changed``.
Inputs: ``parameter_required_added``, ``parameter_added``, ``parameter_removed``,
``parameter_moved``, ``parameter_required``, ``parameter_optional``, ``request_body_removed``,
``request_body_added``, ``body_required``, ``body_optional``, ``content_type_removed``,
``content_type_added``.
Responses: ``success_response_removed``, ``success_response_added``, ``response_body_removed``,
``response_body_added``, and one grouped ``error_response_removed``/``error_response_added`` row per
operation naming every status code that left or joined the fixed Bloodline error set, because a
route gaining revision handling documents five codes at once and each deserves its own row nowhere.
Schemas: ``property_required``, ``property_optional``, ``property_added``, ``property_removed``,
``bound_tightened``, ``bound_relaxed``, ``values_reduced``, ``values_widened``, ``values_changed``,
``schema_closed``, ``schema_opened``, ``type_changed``, ``branch_removed``, ``branch_added``,
``schema_replaced``, ``schema_changed``.

Ordering is deterministic: rows sort by ``(path, method, where, code)`` and schemas walk member
names in sorted order, so two runs over the same pair of documents emit byte-identical reports.
"""

import argparse
import json
import sys

GUARD_KEY = "x-bloodline-guarded"
VERIFIED_KEY = "x-bloodline-verified"
PROTECTED_KEY = "x-bloodline-protected"
OWNER_KEY = "x-bloodline-owner"
MAX_BODY_KEY = "x-bloodline-max-body"
CONTRACT_KEY = "x-bloodline-contract"
MIDDLEWARE_KEY = "x-bloodline-middleware"
REPORT_SCHEMA = "bloodline-openapi-diff/1"

PATH_ITEM_NON_OPERATIONS = frozenset({"summary", "description", "servers", "parameters"})
HTTP_METHODS = frozenset(
    {"get", "put", "post", "delete", "options", "head", "patch", "trace", "query", "connect"}
)
PARAMETER_LOCATIONS = frozenset({"path", "query", "header", "cookie"})

BREAKING = "breaking"
NOTICE = "notice"
REQUEST = "request"
RESPONSE = "response"

# Larger value means a wider accepted set (+1) or a narrower one (-1); absent means the open end.
BOUND_WIDTH = {
    "minLength": -1, "minimum": -1, "exclusiveMinimum": -1, "minItems": -1,
    "maxLength": 1, "maximum": 1, "exclusiveMaximum": 1, "maxItems": 1,
}
# Keywords whose value sets cannot be compared without a regex or grammar, so any change is breaking.
OPAQUE_KEYWORDS = ("pattern", "format", "multipleOf", "uniqueItems", "const", "$ref")
COMBINATORS = ("oneOf", "anyOf", "allOf", "not")

EXIT_OK = 0
EXIT_BREAKING = 1
EXIT_ERROR = 2


def _show(value):
    """Compact rendering of a document fragment for a detail line."""
    if value is None:
        return "absent"
    text = json.dumps(value, sort_keys=True, separators=(",", ":"))
    return text if len(text) <= 72 else text[:69] + "..."


def _number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def _list(names, limit=6):
    """Readable inventory for a group of codes, so one route change stays one row."""
    shown = ", ".join(str(name) for name in names[:limit])
    return shown + (", ... ({0} total)".format(len(names)) if len(names) > limit else "")


def _severity(direction, narrowed):
    """A request narrowing and a response widening are what an existing client cannot survive."""
    if direction == REQUEST:
        return BREAKING if narrowed else NOTICE
    return BREAKING if not narrowed else NOTICE


def _root(base, media):
    return base if media == "application/json" else "{0} {1}".format(base, media)


def _slot(*parts):
    """Space-joined section label; member trails use dots, so the parts stay readable."""
    return " ".join(str(part) for part in parts)


def _trail(where, name):
    return "{0}.{1}".format(where, name) if where else str(name)


class Sink(object):
    """Collects change rows; every row names the operation and the contract slot it belongs to."""

    def __init__(self):
        self.changes = []

    def add(self, code, severity, method, path, where, detail, old=None, new=None):
        self.changes.append({
            "code": code, "severity": severity, "method": method, "path": path,
            "where": where, "detail": detail, "old": old, "new": new,
        })


# --- document parsing ------------------------------------------------------------------------

def parse_document(document, side, errors):
    """Walk one document into ``{(METHOD, path): operation}``. Structural problems go to ``errors``.

    An operation whose access marker is missing or is not a boolean cannot be compared, so it is an
    error rather than a guess, and the caller exits 2 instead of reporting a diff over unknown
    metadata.
    """
    operations = {}
    if not isinstance(document, dict):
        errors.append({"side": side, "method": "*", "path": "",
                       "detail": "document root is not a JSON object"})
        return operations
    paths = document.get("paths")
    if paths is None:
        errors.append({"side": side, "method": "*", "path": "",
                       "detail": "document has no 'paths' object"})
        return operations
    if not isinstance(paths, dict):
        errors.append({"side": side, "method": "*", "path": "",
                       "detail": "'paths' is not a JSON object"})
        return operations
    for path, item in paths.items():
        if not isinstance(path, str) or not path.startswith("/"):
            errors.append({"side": side, "method": "*", "path": str(path),
                           "detail": "path key must be a template starting with '/'"})
            continue
        if not isinstance(item, dict):
            errors.append({"side": side, "method": "*", "path": path,
                           "detail": "path item is not a JSON object"})
            continue
        for key, operation in item.items():
            if not (isinstance(key, str) and key.isascii() and key.isalpha() and key == key.lower()):
                continue  # extensions, $ref, summary, servers, ... are not operations
            if key in PATH_ITEM_NON_OPERATIONS:
                continue
            if key not in HTTP_METHODS:
                errors.append({"side": side, "method": key.upper(), "path": path,
                               "detail": "path item key is not an HTTP method"})
                continue
            method = key.upper()
            if not isinstance(operation, dict):
                errors.append({"side": side, "method": method, "path": path,
                               "detail": "operation is not a JSON object"})
                continue
            guarded = operation.get(GUARD_KEY)
            if not isinstance(guarded, bool):
                errors.append({"side": side, "method": method, "path": path,
                               "detail": "operation has no {0} boolean".format(GUARD_KEY)})
                continue
            verified = operation.get(VERIFIED_KEY, guarded)
            if not isinstance(verified, bool):
                errors.append({"side": side, "method": method, "path": path,
                               "detail": "operation has no {0} boolean".format(VERIFIED_KEY)})
                continue
            if verified != guarded:
                errors.append({"side": side, "method": method, "path": path,
                               "detail": "{0} is {1} but {2} is {3}".format(
                                   GUARD_KEY, guarded, VERIFIED_KEY, verified)})
                continue
            operations[(method, path)] = operation
    return operations


def _rows(operation, key, method, path, side, errors, kind):
    """Read a mapping-valued section (parameters or responses), reporting anything malformed."""
    found = {}
    value = operation.get(key)
    if value is None:
        return found
    if kind == "list":
        if not isinstance(value, list):
            errors.append({"side": side, "method": method, "path": path,
                           "detail": "'{0}' is not a JSON array".format(key)})
            return found
        for entry in value:
            if not isinstance(entry, dict):
                errors.append({"side": side, "method": method, "path": path,
                               "detail": "entry in '{0}' is not a JSON object".format(key)})
                continue
            name, located = entry.get("name"), entry.get("in")
            if not isinstance(name, str) or not isinstance(located, str):
                errors.append({"side": side, "method": method, "path": path,
                               "detail": "parameter needs both 'name' and 'in'"})
                continue
            if located.lower() not in PARAMETER_LOCATIONS:
                errors.append({"side": side, "method": method, "path": path,
                               "detail": "parameter '{0}' has unknown 'in' value '{1}'".format(
                                   name, located)})
                continue
            if (name, located.lower()) in found:
                errors.append({"side": side, "method": method, "path": path,
                               "detail": "parameter '{0}' in '{1}' is declared twice".format(
                                   name, located)})
                continue
            found[(name, located.lower())] = entry
        return found
    if not isinstance(value, dict):
        errors.append({"side": side, "method": method, "path": path,
                       "detail": "'{0}' is not a JSON object".format(key)})
        return found
    for code, entry in value.items():
        if not isinstance(entry, dict):
            errors.append({"side": side, "method": str(code), "path": path,
                           "detail": "response '{0}' is not a JSON object".format(code)})
            continue
        found[str(code)] = entry
    return found


# --- schema diffing --------------------------------------------------------------------------

def _bound(schema, keyword, sign):
    """Effective numeric end of one bound; the open end is the widest value that keyword can hold."""
    if keyword not in schema:
        return float("inf") if sign > 0 else float("-inf")
    value = schema[keyword]
    return float(value) if _number(value) else None


def _bounds(old, new, where, direction, method, path, sink):
    for keyword, sign in BOUND_WIDTH.items():
        if keyword not in old and keyword not in new:
            continue
        before, after = _bound(old, keyword, sign), _bound(new, keyword, sign)
        if before is None or after is None or before == after:
            continue  # a non-numeric bound is incomparable; schema_changed owns that case
        narrowed = before < after if sign < 0 else before > after
        sink.add("bound_tightened" if narrowed else "bound_relaxed",
                 _severity(direction, narrowed), method, path, where,
                 "{0} {1} -> {2}".format(keyword, _held(old, keyword), _held(new, keyword)),
                 old.get(keyword), new.get(keyword))


def _held(schema, keyword):
    return _show(schema[keyword]) if keyword in schema else "open"


def _enum(old, new, where, direction, method, path, sink):
    before, after = old.get("enum"), new.get("enum")
    if not isinstance(before, list) or not isinstance(after, list) or before == after:
        return
    dropped = [value for value in before if value not in after]
    gained = [value for value in after if value not in before]
    if dropped and gained:
        sink.add("values_changed", BREAKING, method, path, where,
                 "enum replaced: {0} -> {1}".format(_show(before), _show(after)), before, after)
        return
    narrowed = bool(dropped)
    sink.add("values_reduced" if narrowed else "values_widened",
             _severity(direction, narrowed), method, path, where,
             "enum {0}".format("lost " + _show(dropped) if dropped else "gained " + _show(gained)),
             before, after)


def _branch_tag(branch):
    """Command variant identity: its action const when it names one, else its canonical form."""
    if isinstance(branch, dict):
        properties = branch.get("properties")
        if isinstance(properties, dict):
            action = properties.get("action")
            if isinstance(action, dict) and "const" in action:
                return str(action["const"])
    return json.dumps(branch, sort_keys=True, separators=(",", ":"))


def _branches(old, new, where, direction, method, path, sink):
    """Diff a ``oneOf``/``anyOf`` inventory, aligning command variants by action tag."""
    key = "oneOf" if "oneOf" in old or "oneOf" in new else "anyOf"
    before, after = old.get(key, []), new.get(key, [])
    if not isinstance(before, list) or not isinstance(after, list):
        sink.add("schema_changed", BREAKING, method, path, where,
                 "'{0}' is not a list of branches".format(key), before, after)
        return
    held, wanted = {}, {}
    for branch in before:
        held.setdefault(_branch_tag(branch), []).append(branch)
    for branch in after:
        wanted.setdefault(_branch_tag(branch), []).append(branch)
    for tag in sorted(set(held) | set(wanted)):
        olds, news = held.get(tag, []), wanted.get(tag, [])
        slot = _trail(where, tag) if where else tag
        if not news:
            sink.add("branch_removed", BREAKING if direction == REQUEST else NOTICE, method, path,
                     slot, "{0} branch '{1}' is no longer {2}".format(
                         key, tag, "accepted" if direction == REQUEST else "returned"),
                     olds[0], None)
            continue
        if not olds:
            sink.add("branch_added", BREAKING if direction == RESPONSE else NOTICE, method, path,
                     slot, "{0} branch '{1}' is newly {2}".format(
                         key, tag, "accepted" if direction == REQUEST else "returned"),
                     None, news[0])
            continue
        if len(olds) != len(news):
            sink.add("schema_changed", BREAKING, method, path, slot,
                     "{0} branch '{1}' count {2} -> {3}".format(key, tag, len(olds), len(news)),
                     len(olds), len(news))
            continue
        for index in range(len(olds)):
            diff_schema(olds[index], news[index], where, direction, method, path, sink)


def diff_schema(old, new, where, direction, method, path, sink):
    """Compare two JSON Schema fragments Bloodline emitted for the same contract slot."""
    if old == new:
        return
    if not isinstance(old, dict) or not isinstance(new, dict):
        sink.add("schema_changed", BREAKING, method, path, where,
                 "schema replaced: {0} -> {1}".format(_show(old), _show(new)), old, new)
        return
    if not old or not new:
        # An empty schema is the one that accepts anything, so the direction decides the severity.
        narrowed = bool(new)
        sink.add("schema_replaced", _severity(direction, narrowed), method, path, where,
                 "schema {0} the unconstrained form".format("left" if narrowed else "became"),
                 old, new)
        return
    for keyword in COMBINATORS:
        here, there = keyword in old, keyword in new
        if here != there or (here and old.get(keyword) != new.get(keyword)):
            if keyword in ("oneOf", "anyOf") and here and there:
                _branches(old, new, where, direction, method, path, sink)
                continue
            sink.add("schema_changed", BREAKING, method, path, where,
                     "'{0}' {1}".format(keyword, "rewritten" if here and there
                                        else ("added" if there else "dropped")),
                     old.get(keyword), new.get(keyword))
            return
    if old.get("type") != new.get("type"):
        sink.add("type_changed", BREAKING, method, path, where,
                 "type {0} -> {1}".format(_show(old.get("type")), _show(new.get("type"))),
                 old.get("type"), new.get("type"))
        return
    for keyword in OPAQUE_KEYWORDS:
        if keyword in old or keyword in new:
            before, after = old.get(keyword), new.get(keyword)
            if before != after:
                sink.add("schema_changed", BREAKING, method, path, where,
                         "{0} {1} -> {2}".format(keyword, _show(before), _show(after)),
                         before, after)
    _bounds(old, new, where, direction, method, path, sink)
    if "enum" in old and "enum" in new:
        _enum(old, new, where, direction, method, path, sink)
    _closed(old, new, where, direction, method, path, sink)
    _members(old, new, where, direction, method, path, sink)
    if "items" in old or "items" in new:
        diff_schema(old.get("items"), new.get("items"), where + "[]", direction, method, path, sink)


def _closed(old, new, where, direction, method, path, sink):
    before, after = old.get("additionalProperties"), new.get("additionalProperties")
    if before == after:
        return
    closed = after is False
    sink.add("schema_closed" if closed else "schema_opened",
             _severity(direction, closed), method, path, where,
             "additionalProperties {0} -> {1}".format(_show(before), _show(after)), before, after)


def _members(old, new, where, direction, method, path, sink):
    """Diff declared members and the required list of one object schema."""
    old_props, new_props = old.get("properties"), new.get("properties")
    if old_props is None and new_props is None:
        _required(old, new, where, direction, method, path, sink)
        return
    if not isinstance(old_props, dict) or not isinstance(new_props, dict):
        sink.add("schema_changed", BREAKING, method, path, where,
                 "'properties' is not a JSON object", old_props, new_props)
        return
    announced = set()
    for name in sorted(set(old_props) | set(new_props)):
        slot = _trail(where, name)
        if name not in new_props:
            announced.add(name)
            if direction == RESPONSE:
                sink.add("property_removed", BREAKING, method, path, slot,
                         "response member is gone", old_props[name], None)
            else:
                refused = new.get("additionalProperties") is False
                sink.add("property_removed", BREAKING if refused else NOTICE, method, path, slot,
                         "member is unnamed in a closed request object" if refused
                         else "member is no longer declared", old_props[name], None)
            continue
        if name not in old_props:
            required = name in (new.get("required") or [])
            announced.add(name)
            if direction == RESPONSE:
                sink.add("property_added", NOTICE, method, path, slot,
                         "response member is new", None, new_props[name])
            else:
                sink.add("property_required" if required else "property_added",
                         BREAKING if required else NOTICE, method, path, slot,
                         "request member is new and required" if required
                         else "request member is new and optional", None, new_props[name])
            continue
        diff_schema(old_props[name], new_props[name], slot, direction, method, path, sink)
    _required(old, new, where, direction, method, path, sink, announced)


def _required(old, new, where, direction, method, path, sink, announced=frozenset()):
    """Report presence flips for members both sides already declare."""
    before = old.get("required") or []
    after = new.get("required") or []
    if not isinstance(before, list) or not isinstance(after, list):
        return
    for name in sorted((set(before) ^ set(after)) - announced):
        slot = _trail(where, name)
        demanded = name in after
        sink.add("property_required" if demanded else "property_optional",
                 _severity(direction, demanded), method, path, slot,
                 "member {0} now {1}".format(name, "required" if demanded else "optional"),
                 not demanded, demanded)


# --- section diffing -------------------------------------------------------------------------

def _access(old, new, method, path, sink):
    if old[GUARD_KEY] and not new[GUARD_KEY]:
        sink.add("guard_relaxed", NOTICE, method, path, "guard",
                 "route became public; tools/policy.py must review the exception", True, False)
    elif new[GUARD_KEY] and not old[GUARD_KEY]:
        sink.add("guard_required", BREAKING, method, path, "guard",
                 "route now demands authentication it did not before", False, True)
    was, now = old.get(PROTECTED_KEY), new.get(PROTECTED_KEY)
    if isinstance(was, bool) and isinstance(now, bool) and was != now:
        sink.add("protected_required" if now else "protected_relaxed",
                 _severity(REQUEST, now), method, path, "guard",
                 "{0} {1} -> {2}".format(PROTECTED_KEY, was, now), was, now)


def _identity(old, new, method, path, sink):
    before, after = old.get(OWNER_KEY), new.get(OWNER_KEY)
    if before is not None and after is not None and before != after:
        sink.add("owner_changed", NOTICE, method, path, OWNER_KEY,
                 "handler owner {0} -> {1}".format(_show(before), _show(after)), before, after)
    for key, code in ((CONTRACT_KEY, "contract_changed"), (MIDDLEWARE_KEY, "middleware_changed")):
        before, after = old.get(key), new.get(key)
        if before is not None and after is not None and before != after:
            sink.add(code, NOTICE, method, path, key, "{0} metadata changed".format(key),
                     before, after)


def _limits(old, new, method, path, sink):
    key = "x-bloodline-timeout-ms"
    if old.get(key) != new.get(key):
        # The application deadline can still be shorter than either route value.
        sink.add("timeout_changed", NOTICE, method, path, key,
                 "declared route timeout changed", old.get(key), new.get(key))
    before, after = old.get(MAX_BODY_KEY), new.get(MAX_BODY_KEY)
    if _number(before) and _number(after) and before != after:
        sink.add("body_limit_lowered" if after < before else "body_limit_raised",
                 _severity(REQUEST, after < before), method, path, MAX_BODY_KEY,
                 "{0} {1} -> {2} bytes".format(MAX_BODY_KEY, before, after), before, after)


def _parameters(old, new, method, path, sink, errors):
    before = _rows(old, "parameters", method, path, "old", errors, "list")
    after = _rows(new, "parameters", method, path, "new", errors, "list")
    moved = {}
    for key in sorted(set(before) - set(after)):
        name = key[0]
        for other in sorted(set(after) - set(before)):
            if other[0] == name and other not in moved.values():
                moved[key] = other
                break
    for key in sorted(set(before) & set(after)):
        _argument(before[key], after[key], method, path, sink)
    for key, other in sorted(moved.items()):
        sink.add("parameter_moved", BREAKING, method, path, _slot("param", other[1], other[0]),
                 "argument moved from '{0}' to '{1}'".format(key[1], other[1]), key[1], other[1])
        _argument(before[key], after[other], method, path, sink)
    for key in sorted(set(before) - set(after) - set(moved)):
        sink.add("parameter_removed", NOTICE, method, path, _slot("param", key[1], key[0]),
                 "argument is no longer declared", _schema_of(before[key]), None)
    for key in sorted(set(after) - set(before) - set(moved.values())):
        row = after[key]
        demanded = bool(row.get("required")) or key[1] == "path"
        slot = _slot("param", key[1], key[0])
        sink.add("parameter_required_added" if demanded else "parameter_added",
                 BREAKING if demanded else NOTICE, method, path, slot,
                 "argument is new and {0}".format("required" if demanded else "optional"),
                 None, _schema_of(row))


def _argument(old_row, new_row, method, path, sink):
    name, location = new_row.get("name"), str(new_row.get("in")).lower()
    slot = _slot("param", location, name)
    was, now = bool(old_row.get("required")), bool(new_row.get("required"))
    if was != now:
        sink.add("parameter_required" if now else "parameter_optional",
                 _severity(REQUEST, now), method, path, slot,
                 "required {0} -> {1}".format(was, now), was, now)
    diff_schema(_schema_of(old_row) or {}, _schema_of(new_row) or {}, slot, REQUEST, method, path, sink)


def _schema_of(section):
    return section.get("schema") if isinstance(section, dict) else None


def _body(old, new, method, path, sink):
    before, after = old.get("requestBody"), new.get("requestBody")
    if before is None and after is None:
        return
    if before is None or after is None:
        gone = after is None
        demanded = bool((before if gone else after).get("required"))
        sink.add("request_body_removed" if gone else "request_body_added",
                 BREAKING if demanded else NOTICE, method, path, "body",
                 "request body {0}".format("no longer accepted" if gone else "newly accepted"),
                 before, after)
        return
    was, now = bool(before.get("required")), bool(after.get("required"))
    if was != now:
        sink.add("body_required" if now else "body_optional", _severity(REQUEST, now),
                 method, path, "body", "requestBody.required {0} -> {1}".format(was, now),
                 was, now)
    _media(before, after, "body", REQUEST, method, path, sink)


def _media(old_section, new_section, where, direction, method, path, sink):
    """Diff the content map of one request body or one response."""
    before, after = old_section.get("content"), new_section.get("content")
    if before is None and after is None:
        return
    if before is None or after is None:
        gone = after is None
        if direction == REQUEST:
            sink.add("request_body_removed" if gone else "request_body_added",
                     BREAKING if gone else NOTICE, method, path, where,
                     "request content {0}".format("dropped" if gone else "added"), before, after)
        else:
            sink.add("response_body_removed" if gone else "response_body_added",
                     BREAKING if gone else NOTICE, method, path, where,
                     "success response {0}".format("lost its body" if gone else "gained a body"),
                     before, after)
        return
    if not isinstance(before, dict) or not isinstance(after, dict):
        sink.add("schema_changed", BREAKING, method, path, where,
                 "'content' is not a JSON object", before, after)
        return
    for media in sorted(set(before) | set(after)):
        slot = _root(where, media)
        if media not in after:
            sink.add("content_type_removed", BREAKING, method, path, slot,
                     "media type {0} is no longer {1}".format(
                         media, "accepted" if direction == REQUEST else "returned"),
                     before[media], None)
            continue
        if media not in before:
            sink.add("content_type_added", NOTICE, method, path, slot,
                     "media type {0} is newly {1}".format(
                         media, "accepted" if direction == REQUEST else "returned"),
                     None, after[media])
            continue
        diff_schema(_schema_of(before[media]) or {}, _schema_of(after[media]) or {},
                    slot, direction, method, path, sink)


def _responses(old, new, method, path, sink, errors):
    before = _rows(old, "responses", method, path, "old", errors, "map")
    after = _rows(new, "responses", method, path, "new", errors, "map")
    gained, dropped = [], []
    for code in sorted(set(before) | set(after)):
        success = code.startswith("2")
        slot = _slot("response", code)
        if code not in after:
            if success:
                sink.add("success_response_removed", BREAKING, method, path, slot,
                         "{0} response is no longer documented".format(code), before[code], None)
            else:
                dropped.append(code)
            continue
        if code not in before:
            if success:
                sink.add("success_response_added", NOTICE, method, path, slot,
                         "{0} response is newly documented".format(code), None, after[code])
            else:
                gained.append(code)
            continue
        _media(before[code], after[code], slot, RESPONSE, method, path, sink)
    if dropped:
        sink.add("error_response_removed", NOTICE, method, path, "responses",
                 "error responses are no longer documented: {0}".format(_list(dropped)),
                 dropped, None)
    if gained:
        sink.add("error_response_added", NOTICE, method, path, "responses",
                 "error responses are newly documented: {0}".format(_list(gained)),
                 None, gained)


# --- operation diffing -----------------------------------------------------------------------

def diff_operations(old_ops, new_ops, sink, errors):
    for row in sorted(set(old_ops) - set(new_ops), key=_row_key):
        method, path = row
        sink.add("operation_removed", BREAKING, method, path, "",
                 "route is no longer registered", _digest(old_ops[row]), None)
    for row in sorted(set(new_ops) - set(old_ops), key=_row_key):
        method, path = row
        sink.add("operation_added", NOTICE, method, path, "",
                 "route is newly registered", None, _digest(new_ops[row]))
    for row in sorted(set(old_ops) & set(new_ops), key=_row_key):
        method, path = row
        before, after = old_ops[row], new_ops[row]
        _access(before, after, method, path, sink)
        _identity(before, after, method, path, sink)
        _limits(before, after, method, path, sink)
        _parameters(before, after, method, path, sink, errors)
        _body(before, after, method, path, sink)
        _responses(before, after, method, path, sink, errors)


def _digest(operation):
    """One-line identity for an added or removed operation, without embedding its whole body."""
    return {"guarded": operation.get(GUARD_KEY), "parameters": len(operation.get("parameters") or []),
            "requestBody": "requestBody" in operation,
            "responses": sorted(str(code) for code in (operation.get("responses") or {}))}


def _row_key(row):
    method, path = row
    return (path, method)


# --- report ----------------------------------------------------------------------------------

def build_report(old_doc, new_doc, old_label, new_label):
    """Pure: two parsed documents in, one report out. No I/O."""
    errors = []
    sink = Sink()
    old_ops = parse_document(old_doc, "old", errors)
    new_ops = parse_document(new_doc, "new", errors)
    if not errors:
        diff_operations(old_ops, new_ops, sink, errors)
    changes = sorted(sink.changes, key=lambda row: (row["path"], row["method"], row["where"],
                                                   row["code"], row["detail"]))
    breaking = [row for row in changes if row["severity"] == BREAKING]
    notices = [row for row in changes if row["severity"] == NOTICE]
    return {
        "schema": REPORT_SCHEMA,
        "ok": not errors and not breaking,
        "sources": {"old": old_label, "new": new_label},
        "openapi": {"old": _version(old_doc), "new": _version(new_doc)},
        "counts": {
            "operations": {"old": len(old_ops), "new": len(new_ops)},
            "removed": len(set(old_ops) - set(new_ops)),
            "added": len(set(new_ops) - set(old_ops)),
            "compared": len(set(old_ops) & set(new_ops)),
            "breaking": len(breaking), "notices": len(notices), "errors": len(errors),
        },
        "changes": changes,
        "errors": sorted(errors, key=lambda row: (row["side"], row["path"], row["method"],
                                                 row["detail"])),
    }


def _version(document):
    return document.get("openapi") if isinstance(document, dict) else None


def _plural(count, word):
    return word if count == 1 else word + "s"


def render_text(report):
    counts = report["counts"]
    lines = ["openapi {0} -> {1}  {2} => {3}".format(
        report["openapi"]["old"], report["openapi"]["new"],
        report["sources"]["old"], report["sources"]["new"])]
    lines.append("{0} {1} ({2} added, {3} removed, {4} compared)".format(
        counts["operations"]["new"], _plural(counts["operations"]["new"], "operation"),
        counts["added"], counts["removed"], counts["compared"]))
    for err in report["errors"]:
        lines.append("  [error] {0} {1} {2} - {3}".format(
            err["side"], err["method"] or "-", err["path"] or "-", err["detail"]))
    lines.append("{0} breaking, {1} notices".format(counts["breaking"], counts["notices"]))
    for row in report["changes"]:
        lines.append("  [{0}] {1} {2} {3} {4} - {5}".format(
            row["severity"], row["method"], row["path"], row["where"] or "-", row["code"],
            row["detail"]))
    return "\n".join(lines)


def _fail(message):
    json.dump({"schema": REPORT_SCHEMA, "ok": False,
               "error": {"kind": "usage", "detail": message}}, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return EXIT_ERROR


def _read(spec):
    """Return ``(text, label)``; ``-`` consumes stdin."""
    if spec == "-":
        return sys.stdin.read(), "<stdin>"
    handle = open(spec, encoding="utf-8")
    try:
        return handle.read(), spec
    finally:
        handle.close()


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="openapi_diff.py",
        description="Check a Bloodline OpenAPI build against the published contract.",
        epilog="Exit codes: 0 compatible, 1 breaking changes, 2 could not run.",
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("old", metavar="OLD", help="baseline OpenAPI JSON path, or '-' for stdin")
    parser.add_argument("new", metavar="NEW", help="candidate OpenAPI JSON path, or '-' for stdin")
    parser.add_argument("--json", action="store_true", help="write the machine-readable report")
    parser.add_argument("--indent", type=int, default=2,
                        help="JSON indent; 0 for one line (default 2)")
    args = parser.parse_args(argv)

    if args.old == "-" and args.new == "-":
        # stdin is a single stream, and it is read whole, so it cannot be both documents.
        return _fail("only one side may be '-' (stdin); pass the other document as a file")
    sides = []
    for spec in (args.old, args.new):
        try:
            sides.append(_read(spec))
        except OSError as exc:
            return _fail("cannot read {0}: {1}".format(spec, exc.strerror or exc))
    documents = []
    for (raw, label), side in zip(sides, ("OLD", "NEW")):
        try:
            documents.append(json.loads(raw))
        except ValueError as exc:
            return _fail("cannot parse {0} ({1}): {2}".format(side, label, exc))

    report = build_report(documents[0], documents[1], sides[0][1], sides[1][1])
    if args.json:
        indent = args.indent if args.indent > 0 else None
        sys.stdout.write(json.dumps(report, indent=indent, sort_keys=True) + "\n")
    else:
        sys.stdout.write(render_text(report) + "\n")
    if report["counts"]["errors"]:
        return EXIT_ERROR
    return EXIT_BREAKING if report["counts"]["breaking"] else EXIT_OK


if __name__ == "__main__":
    raise SystemExit(main())
