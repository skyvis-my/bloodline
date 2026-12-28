#!/usr/bin/env python3
"""Derive deterministic negative validation vectors from a Bloodline OpenAPI 3.1 document."""

import argparse
import hashlib
import json
import sys

CATEGORIES = ("required", "malformed", "bounds", "extra", "denial")
KIND_ORDER = {
    "required": ("omit_required_member", "unknown_member_instead_of_required"),
    "malformed": ("member_type_string", "member_type_boolean", "member_type_null",
                  "member_type_decimal", "member_beyond_u64", "member_duplicate_key",
                  "member_escaped_alias", "root_array", "root_null", "root_number", "root_string",
                  "root_boolean", "truncated_json", "trailing_tokens", "empty_body",
                  "media_type_text_plain", "media_type_lookalike", "media_type_missing"),
    "bounds": ("below_minimum", "above_maximum", "far_above_maximum"),
    "extra": ("undeclared_member_closed", "undeclared_member_open"),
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
    required = schema.get("required")
    required = sorted(r for r in required if isinstance(r, str)) if isinstance(required, list) else []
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
    if "additionalProperties" not in schema:
        warnings.add("%s %s leaves additionalProperties unset; %s"
                     % (method.upper(), path, OPEN_OBJECT_NOTE))
    return {"fields": fields, "closed": schema.get("additionalProperties") is False,
            "pointer": pointer}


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
    body = _valid_body(fields)
    return "{" + (body[1:-1] + "," if len(body) > 2 else "") + extra + "}"


def _undeclared(fields):
    taken = set(f["name"] for f in fields)
    name = "undeclared"
    while name in taken:
        name += "_"
    return name


class _Operation:
    def __init__(self, doc, path, method, guarded, params, rendered, body, warnings):
        self.doc = doc
        self.path = path
        self.method = method
        self.guarded = guarded
        self.params = params
        self.rendered = rendered
        self.body = body
        self.fields = body["fields"] if body else []
        self.closed = bool(body and body["closed"])
        self.pointer = body["pointer"] if body else _pointer(path, method)
        self.valid_body = _valid_body(self.fields) if self.fields else None
        self.warnings = warnings

    def json_headers(self, value="application/json"):
        return [{"name": "content-type", "value": value}]

    def case(self, category, kind, summary, body, where, headers=None, status=422,
             expect_body=None, advisory=None, credentials=None):
        credentials = credentials or ("credentialed" if self.guarded else "anonymous")
        if isinstance(status, int) and status >= 400:
            expect_headers = [
                {"name": "content-type", "match": "prefix", "value": "application/json"},
                {"name": "cache-control", "match": "exact", "value": "no-store"},
                {"name": "x-content-type-options", "match": "exact", "value": "nosniff"},
            ]
        else:
            expect_headers = []
        if status == 422:
            expect_body = {"error": "invalid"}
        record = {
            "id": _digest(self.path, self.method, category, kind, credentials, body or ""),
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
        roots = [("root_array", "Body is a JSON array", "[]"),
                 ("root_null", "Body is null", "null"),
                 ("root_number", "Body is a bare number", "42"),
                 ("root_string", "Body is a bare string", "\"x\""),
                 ("root_boolean", "Body is a bare boolean", "true"),
                 ("truncated_json", "Body is truncated JSON", "{\"a\":"),
                 ("trailing_tokens", "Body has trailing tokens after one value", "{\"a\":1} true"),
                 ("empty_body", "Body is empty", "")]
        for kind, summary, body in roots:
            out.append(self.case("malformed", kind, summary, body, self.pointer))
        out.append(self.case("malformed", "media_type_text_plain",
                             "Body is offered as text/plain", self.valid_body, self.pointer,
                             headers=self.json_headers("text/plain; charset=utf-8")))
        out.append(self.case("malformed", "media_type_lookalike",
                             "Body is offered with a lookalike media type", self.valid_body,
                             self.pointer, headers=self.json_headers("application/jsonp")))
        out.append(self.case("malformed", "media_type_missing",
                             "Body is offered with no content type", self.valid_body,
                             self.pointer, headers=[]))
        return out

    def bounds_cases(self):
        out = []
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

    def extra_cases(self):
        name = _undeclared(self.fields)
        body = _with_member(self.fields, '%s:"x"' % _member(name))
        summary = "Undeclared member %s accompanies every required member" % name
        where = self.pointer + "/additionalProperties"
        if self.closed:
            return [self.case("extra", "undeclared_member_closed", summary, body, where)]
        return [self.case("extra", "undeclared_member_open", summary, body, where, status="2xx",
                          advisory=OPEN_VECTOR_NOTE)]

    def denial_cases(self):
        if not self.guarded:
            return []
        where = _pointer(self.path, self.method, "x-bloodline-guarded")
        out = [self.case("denial", "anonymous_denial",
                         "Anonymous request is refused before any handler runs",
                         self.valid_body, where, headers=[], credentials="anonymous",
                         status=403, expect_body={"error": "denied"})]
        if self.fields:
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
        current = _Operation(doc, path, method, guarded, params, rendered, body, warnings)
        responses = operation.get("responses")
        if isinstance(responses, dict) and "413" in responses:
            advertises_413 = True
        if guarded and current.fields:
            any_credentialed = True
        if not current.fields:
            cases.extend(current.denial_cases() if "denial" in wanted else [])
            continue
        for category, builder in (("denial", current.denial_cases),
                                  ("required", current.required_cases),
                                  ("malformed", current.malformed_cases),
                                  ("bounds", current.bounds_cases),
                                  ("extra", current.extra_cases)):
            if category in wanted:
                cases.extend(builder())
    if advertises_413:
        warnings.add("advertised 413 responses cannot be turned into vectors: the document "
                     "publishes no body-size limit")
    if any_credentialed:
        warnings.add("validation cases on guarded operations carry credentials=credentialed; the "
                     "document marks guarding with x-bloodline-guarded and discloses no security "
                     "scheme, so access must be supplied out of band")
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
                    "OpenAPI 3.1 JSON document. Offline only: no requests are sent.")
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
