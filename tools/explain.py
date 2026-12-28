#!/usr/bin/env python3
"""Explain and resolve routes in a Bloodline-generated OpenAPI document. Standard library only.

Bloodline's ``App.openapi`` writes one operation object per registered route and stamps it with the
metadata the router really enforces: ``x-bloodline-guarded`` (an explicit route or inherited verifier
protects it) and ``x-bloodline-max-body`` (the request size cap in bytes). Serializers that also carry
an owner, hook or feature annotation use ``x-bloodline-owner``, ``x-bloodline-hooks`` and
``x-bloodline-features``. This tool reads those markers and the declared parameters into a per-route
explanation, and resolves a concrete request (``GET /orders/17``) back to the template that serves it
(``/orders/{id}``). Nothing is invented: a field the document does not carry is left out, and a field
the document carries but cannot be read is reported instead of guessed.

Usage
-----
    python3 -B tools/explain.py sample.json                    # explain every operation
    python3 -B tools/explain.py sample.json GET /orders/17     # resolve one request
    python3 -B tools/explain.py sample.json --json             # machine-readable report
    "$tmp/routes-doc" | python3 -B tools/explain.py - POST '/locked/{id}'

Inputs
------
``SPEC``        Path to the serialized OpenAPI JSON document, or ``-`` for stdin (default).
``METHOD PATH`` Optional pair. With it, only the operation serving that request is reported. The
                method is case-insensitive; the path may be a concrete request path or the exact
                template from the document.

Output
------
Human text by default, one line per operation in the ``App.inventory`` shape
(``METHOD path owner policy hooks=N cap=N params=...``). ``--json`` writes a single report object with
schema ``bloodline-explain/1``. Every operation carries ``method``, ``path`` and ``params``; ``owner``,
``policy``, ``cap``, ``hooks`` and ``features`` appear only when the document says so. ``policy`` comes
from ``x-bloodline-policy`` or, in its absence, the ``x-bloodline-guarded`` marker; ``cap`` from
``x-bloodline-max-body`` or ``x-bloodline-cap``, in bytes; ``hooks`` from ``x-bloodline-hooks`` or the
``x-bloodline-middleware`` breakdown (a count, a list of names, or per-level counts). ``features`` is
read only from ``x-bloodline-features``. Any other ``x-bloodline-*`` key -- ``x-bloodline-verified``,
``x-bloodline-protected``, ``x-bloodline-contract``, ``x-bloodline-field`` -- is passed through under
``extensions`` so nothing is silently dropped. An operation whose metadata could not be read lists the
reasons in ``problems``.

Determinism
-----------
Operations sort by ``(path, METHOD)``, parameters keep document order, and JSON keys sort on emit.
Matching is segment-for-segment and case-sensitive, so ``/users/`` and ``/users`` are different paths.
An exact template beats a wildcard one; among wildcard matches the fewest wildcards wins; a tie is
reported as ``ambiguous`` rather than resolved.

Exit codes
----------
    0  the request was answered and every reported field was readable
    1  no match, method not allowed, ambiguous template, or unreadable route metadata
    2  the tool could not run (bad arguments, unreadable file, unparseable JSON, no ``paths``)
"""

import argparse
import json
import sys

REPORT_SCHEMA = "bloodline-explain/1"
OWNER_KEY = "x-bloodline-owner"
POLICY_KEY = "x-bloodline-policy"
GUARD_KEY = "x-bloodline-guarded"
CAP_KEYS = ("x-bloodline-max-body", "x-bloodline-cap")
HOOKS_KEY = "x-bloodline-hooks"
MIDDLEWARE_KEY = "x-bloodline-middleware"
FEATURES_KEY = "x-bloodline-features"
EXTENSION_PREFIX = "x-bloodline-"
POLICY_VALUES = frozenset({"guarded", "public"})
PARAM_LOCATIONS = frozenset({"path", "query", "header", "cookie"})
PATH_ITEM_KEYS = frozenset({"summary", "description", "servers", "parameters"})
HTTP_METHODS = frozenset(
    {"get", "put", "post", "delete", "options", "head", "patch", "trace", "query", "connect"})
CONSUMED_KEYS = frozenset({OWNER_KEY, POLICY_KEY, GUARD_KEY, HOOKS_KEY, FEATURES_KEY}) | frozenset(CAP_KEYS)
DETAIL_LIMIT = 10
LABEL_WIDTH = 11
MAX_REF_DEPTH = 8

EXIT_OK = 0
EXIT_UNANSWERED = 1
EXIT_USAGE = 2


class ExplainError(Exception):
    """The arguments or the document cannot be processed at all."""


def load_document(text, source):
    """Parse a serialized document, or raise ``ExplainError`` with the reason."""
    try:
        document = json.loads(text)
    except ValueError as exc:
        raise ExplainError("cannot parse {0}: {1}".format(source, exc))
    if not isinstance(document, dict):
        raise ExplainError("{0} is not a JSON object".format(source))
    if not isinstance(document.get("paths"), dict):
        raise ExplainError("{0} has no 'paths' object".format(source))
    return document


def _segments(path):
    return path.split("/")[1:]


def _is_wildcard(segment):
    return len(segment) > 2 and segment.startswith("{") and segment.endswith("}")


def _wildcards(template):
    return sum(1 for segment in _segments(template) if _is_wildcard(segment))


def _is_method_key(key):
    return isinstance(key, str) and key.isascii() and key.isalpha() and key == key.lower()


def _deref(document, node):
    """Follow local ``#/`` references. Returns ``(node, problem)``; never walks more than 8 hops."""
    depth = 0
    while isinstance(node, dict) and isinstance(node.get("$ref"), str):
        if depth >= MAX_REF_DEPTH:
            return None, "$ref chain is deeper than {0} steps".format(MAX_REF_DEPTH)
        ref = node["$ref"]
        if not ref.startswith("#/"):
            return None, "'{0}' is not a local reference; only '#/' targets are read".format(ref)
        target = document
        for part in ref[2:].split("/"):
            key = part.replace("~1", "/").replace("~0", "~")
            if isinstance(target, list) and key.isdigit():
                target = target[int(key)]
            elif isinstance(target, dict) and key in target:
                target = target[key]
            else:
                return None, "cannot resolve $ref '{0}'".format(ref)
        node = target
        depth += 1
    return node, None


def _schema_type(node):
    schema = node.get("schema")
    if not isinstance(schema, dict):
        return None
    kind = schema.get("type")
    if isinstance(kind, str):
        return kind
    if isinstance(kind, list) and kind and all(isinstance(x, str) for x in kind):
        return "|".join(kind)
    return None


def _declared_params(document, shared, operation, problems):
    """Normalize path-item then operation parameters. An operation entry replaces the path-item
    entry with the same ``(name, in)`` and keeps the position it was declared at."""
    merged = {}
    for label, source in (("path item", shared), ("operation", operation.get("parameters"))):
        if source is None:
            continue
        if not isinstance(source, list):
            problems.append("{0} parameters is not a JSON array; its entries were skipped".format(label))
            continue
        for position, entry in enumerate(source):
            node, problem = _deref(document, entry)
            if problem:
                problems.append("{0} parameter {1}: {2}".format(label, position, problem))
                continue
            if not isinstance(node, dict):
                problems.append("{0} parameter {1} is not a JSON object; skipped".format(label, position))
                continue
            name, where = node.get("name"), node.get("in")
            if not isinstance(name, str) or not name:
                problems.append("{0} parameter {1} has no name; skipped".format(label, position))
                continue
            if not isinstance(where, str) or not where:
                problems.append("parameter '{0}' has no location; read as unknown".format(name))
                where = "unknown"
            elif where not in PARAM_LOCATIONS:
                problems.append("parameter '{0}' declares location '{1}', which is not one of {2}".format(
                    name, where, ", ".join(sorted(PARAM_LOCATIONS))))
            required = node.get("required", where == "path")
            if not isinstance(required, bool):
                problems.append("parameter '{0}' has a non-boolean required flag; read as {1}".format(
                    name, json.dumps(bool(required))))
                required = bool(required)
            param = {"name": name, "in": where, "required": required}
            kind = _schema_type(node)
            if kind:
                param["type"] = kind
            schema = node.get("schema")
            if isinstance(schema, dict) and isinstance(schema.get("enum"), list):
                param["enum"] = schema["enum"]
            merged[(name, where)] = param
    return list(merged.values())


def _read_int(value):
    return isinstance(value, int) and not isinstance(value, bool) and value >= 0


def _read_hooks(value):
    """A count, a list of names, or a per-level breakdown such as ``{"app": 0, "route": 1}``."""
    if _read_int(value):
        return True
    if isinstance(value, list):
        return all(isinstance(x, str) and x for x in value)
    if isinstance(value, dict):
        return all(_read_int(x) for x in value.values())
    return False


def _read_features(value):
    return isinstance(value, str) or (isinstance(value, list) and all(isinstance(x, str) for x in value))


def summarize(document, row):
    """Build one operation explanation: ``method``, ``path``, ``params``, plus whatever the
    document carries. Reasons for a field it carries but cannot read land in ``problems``."""
    operation = row["operation"]
    problems = []
    summary = {"method": row["method"], "path": row["path"],
               "params": _declared_params(document, row["shared"], operation, problems)}

    if OWNER_KEY in operation:
        value = operation[OWNER_KEY]
        if isinstance(value, str):
            summary["owner"] = value
        else:
            problems.append("{0} is not a JSON string; owner omitted".format(OWNER_KEY))

    if POLICY_KEY in operation:
        value = operation[POLICY_KEY]
        if isinstance(value, str) and value.lower() in POLICY_VALUES:
            summary["policy"] = value.lower()
        else:
            problems.append("{0} is not 'guarded' or 'public'; policy omitted".format(POLICY_KEY))
    elif GUARD_KEY in operation:
        value = operation[GUARD_KEY]
        if isinstance(value, bool):
            summary["policy"] = "guarded" if value else "public"
        else:
            problems.append("{0} is not a JSON boolean; policy omitted".format(GUARD_KEY))
    else:
        problems.append("operation has no {0} or {1} marker; policy unknown".format(
            GUARD_KEY, POLICY_KEY))

    for key in CAP_KEYS:
        if key not in operation:
            continue
        value = operation[key]
        if _read_int(value):
            summary["cap"] = value
        else:
            problems.append("{0} is not a non-negative JSON integer; cap omitted".format(key))
        break

    if HOOKS_KEY in operation:
        value = operation[HOOKS_KEY]
        if _read_hooks(value):
            summary["hooks"] = value
        else:
            problems.append("{0} is neither a count, a list of names, nor a level breakdown; "
                            "hooks omitted".format(HOOKS_KEY))
    elif isinstance(operation.get(MIDDLEWARE_KEY), dict) and "hooks" in operation[MIDDLEWARE_KEY]:
        value = operation[MIDDLEWARE_KEY]["hooks"]
        if _read_hooks(value):
            summary["hooks"] = value
        else:
            problems.append("{0} hooks is neither a count, a list of names, nor a level breakdown; "
                            "hooks omitted".format(MIDDLEWARE_KEY))

    if FEATURES_KEY in operation:
        value = operation[FEATURES_KEY]
        if _read_features(value):
            summary["features"] = [value] if isinstance(value, str) else list(value)
        else:
            problems.append("{0} is not a string or list of strings; features omitted".format(FEATURES_KEY))

    extra = dict((key, operation[key]) for key in sorted(operation)
                 if key.startswith(EXTENSION_PREFIX) and key not in CONSUMED_KEYS)
    if extra:
        summary["extensions"] = extra

    summary["problems"] = problems
    return summary


def collect(document):
    """Walk ``paths`` into sorted operation rows plus structural problems."""
    rows = []
    problems = []
    for path in sorted(document["paths"]):
        item = document["paths"][path]
        if not isinstance(path, str) or not path.startswith("/"):
            problems.append({"method": "*", "path": str(path),
                             "detail": "path key must be a template starting with '/'"})
            continue
        if not isinstance(item, dict):
            problems.append({"method": "*", "path": path, "detail": "path item is not a JSON object"})
            continue
        for key in sorted(item):
            if key in PATH_ITEM_KEYS or not _is_method_key(key):
                continue
            if key not in HTTP_METHODS:
                problems.append({"method": key.upper(), "path": path,
                                 "detail": "path item key is not an HTTP method"})
                continue
            operation = item[key]
            if not isinstance(operation, dict):
                problems.append({"method": key.upper(), "path": path,
                                 "detail": "operation is not a JSON object"})
                continue
            rows.append({"method": key.upper(), "path": path, "operation": operation,
                         "shared": item.get("parameters")})
    return rows, problems


def _match(template, path):
    """Captured wildcard values, or ``None`` when the template does not serve the request."""
    template_segments, request_segments = _segments(template), _segments(path)
    if len(template_segments) != len(request_segments):
        return None
    captured = {}
    for declared, given in zip(template_segments, request_segments):
        if _is_wildcard(declared):
            name = declared[1:-1]
            if captured.get(name, given) != given:
                return None
            captured[name] = given
        elif declared != given:
            return None
    return captured


def _templates(rows):
    return sorted({row["path"] for row in rows})


def _ranked(entries, method):
    """Entries for ``method`` at the fewest wildcards, so the most literal template wins."""
    mine = [entry for entry in entries if entry[1]["method"] == method]
    if not mine:
        return []
    fewest = min(entry[0] for entry in mine)
    return [entry for entry in mine if entry[0] == fewest]


def resolve(rows, method, path):
    """Find what serves ``METHOD path``. Returns ``(rows, query, error)``."""
    query = {"method": method, "path": path, "via": None, "captured": {}}
    exact = [row for row in rows if row["path"] == path]
    if exact:
        query["via"] = "template"
        hit = [row for row in exact if row["method"] == method]
        if hit:
            return hit, query, None
        return [], query, {
            "kind": "method_not_allowed",
            "detail": "this template is registered for other methods only",
            "candidates": [path],
            "allowed": sorted({row["method"] for row in exact}),
        }

    served = []
    for row in rows:
        captured = _match(row["path"], path)
        if captured is not None:
            served.append((_wildcards(row["path"]), row, captured))

    query["via"] = "concrete"
    winners = _ranked(served, method)
    if winners:
        if len({entry[1]["path"] for entry in winners}) > 1:
            return [], query, {
                "kind": "ambiguous",
                "detail": "several templates serve this request with the same wildcard count; "
                          "pass the exact template to settle it",
                "candidates": sorted({entry[1]["path"] for entry in winners}),
            }
        query["captured"] = winners[0][2]
        return [winners[0][1]], query, None

    if served:
        fewest = min(entry[0] for entry in served)
        return [], query, {
            "kind": "method_not_allowed",
            "detail": "this request path is registered for other methods only",
            "candidates": sorted({entry[1]["path"] for entry in served if entry[0] == fewest}),
            "allowed": sorted({entry[1]["method"] for entry in served}),
        }

    same_shape = [template for template in _templates(rows)
                  if len(_segments(template)) == len(_segments(path))]
    pool = same_shape or _templates(rows)
    return [], {"method": method, "path": path, "via": None, "captured": {}}, {
        "kind": "no_match",
        "detail": "no operation declares this method and path",
        "candidates": pool[:DETAIL_LIMIT],
        "candidates_total": len(pool),
    }


def explain(document, method=None, path=None, source="<document>"):
    """Build the report for a parsed document. Pure; no I/O."""
    if (method is None) != (path is None):
        raise ExplainError("METHOD and PATH must be given together")
    if path is not None and not path.startswith("/"):
        raise ExplainError("path must start with '/': {0}".format(path))

    rows, problems = collect(document)
    matches = []
    query = None
    error = None
    mode = "index"
    if path is None:
        matches = [summarize(document, row) for row in rows]
    else:
        mode = "resolve"
        chosen, query, error = resolve(rows, method.upper(), path)
        matches = [summarize(document, row) for row in chosen]

    unreadable = any(match["problems"] for match in matches) or bool(problems)
    return {
        "schema": REPORT_SCHEMA,
        "ok": error is None and not unreadable,
        "mode": mode,
        "source": source,
        "openapi_version": document.get("openapi") if isinstance(document.get("openapi"), str) else None,
        "operations": len(rows),
        "query": query,
        "matches": matches,
        "error": error,
        "problems": problems,
    }


def _value(value):
    if isinstance(value, list):
        return ", ".join(_value(item) for item in value) if value else "none"
    if isinstance(value, dict):
        return ", ".join("{0}={1}".format(key, _value(value[key])) for key in sorted(value)) or "none"
    if isinstance(value, bool):
        return "true" if value else "false"
    return str(value)


def _hook_token(value):
    if isinstance(value, dict):
        return "{" + ",".join("{0}={1}".format(key, value[key]) for key in sorted(value)) + "}"
    return _value(value)


def _line(summary):
    parts = [summary["method"], summary["path"]]
    if "owner" in summary:
        parts.append(summary["owner"] or "-")
    if "policy" in summary:
        parts.append(summary["policy"])
    if "hooks" in summary:
        parts.append("hooks=" + _hook_token(summary["hooks"]))
    timeout = summary.get("extensions", {}).get("x-bloodline-timeout-ms")
    if _read_int(timeout):
        parts.append("timeout={0}ms".format(timeout))
    if "cap" in summary:
        parts.append("cap={0}".format(summary["cap"]))
    if summary["params"]:
        parts.append("params=" + ",".join(param["name"] for param in summary["params"]))
    if summary["problems"]:
        parts.append("issues={0}".format(len(summary["problems"])))
    return " ".join(parts)


def _problem_lines(summary):
    return ["  ! {0} {1}: {2}".format(summary["method"], summary["path"], problem)
            for problem in summary["problems"]]


def _detail(summary):
    lines = ["  " + _line(summary)]
    for label in ("owner", "policy", "method", "cap", "hooks", "features"):
        lines.append("  {0:{1}}{2}".format(label, LABEL_WIDTH, _value(summary.get(label, "-"))))
    if summary.get("extensions"):
        lines.append("  {0:{1}}{2}".format("extensions", LABEL_WIDTH, ", ".join(
            "{0}={1}".format(key, _value(summary["extensions"][key]))
            for key in sorted(summary["extensions"]))))
    if not summary["params"]:
        lines.append("  {0:{1}}{2}".format("params", LABEL_WIDTH, "none declared"))
    for position, param in enumerate(summary["params"]):
        bits = [param["in"], "required" if param["required"] else "optional"]
        if "type" in param:
            bits.append(param["type"])
        if "enum" in param:
            bits.append("one of {0}".format(_value(param["enum"])))
        lines.append("  {0:{1}}{2}".format("params" if position == 0 else " " * LABEL_WIDTH,
                                           LABEL_WIDTH,
                                           "{0} ({1})".format(param["name"], ", ".join(bits))))
    return lines


def render_text(report):
    version = " (openapi {0})".format(report["openapi_version"]) if report["openapi_version"] else ""
    lines = []
    query = report["query"]
    if report["error"]:
        error = report["error"]
        lines.append("bloodline-explain: {0} for {1} {2}".format(
            error["kind"], query["method"], query["path"]))
        lines.append("  {0}".format(error["detail"]))
        if error.get("allowed"):
            lines.append("  allowed: {0}".format(", ".join(error["allowed"])))
        if error.get("candidates"):
            lines.append("  candidates: {0}".format(", ".join(error["candidates"])))
            if "candidates_total" in error:
                lines.append("  {0} of {1} templates have this shape".format(
                    len(error["candidates"]), error["candidates_total"]))
        lines.append("  {0} operations in {1}{2}".format(report["operations"], report["source"], version))
    elif report["mode"] == "resolve":
        lines.append("bloodline-explain: {0} of {1} operations in {2}{3}".format(
            len(report["matches"]), report["operations"], report["source"], version))
        if query["via"] == "concrete":
            captured = ", ".join("{0}={1}".format(name, query["captured"][name])
                                 for name in sorted(query["captured"]))
            lines.append("  {0} {1} -> {2}{3}".format(
                query["method"], query["path"], report["matches"][0]["path"],
                " {" + captured + "}" if captured else ""))
        for summary in report["matches"]:
            lines.extend(_detail(summary))
            lines.extend(_problem_lines(summary))
    else:
        lines.append("bloodline-explain: {0} operations in {1}{2}".format(
            report["operations"], report["source"], version))
        for summary in report["matches"]:
            lines.append("  " + _line(summary))
            lines.extend(_problem_lines(summary))
    for problem in report["problems"]:
        lines.append("  ! {0} {1}: {2}".format(problem["method"], problem["path"], problem["detail"]))
    return "\n".join(lines)


def _read(source):
    if source == "-":
        return sys.stdin.read(), "<stdin>"
    try:
        handle = open(source, encoding="utf-8")
    except OSError as exc:
        raise ExplainError("cannot read {0}: {1}".format(source, exc.strerror or exc))
    try:
        return handle.read(), source
    finally:
        handle.close()


def _usage_failure(detail):
    sys.stdout.write(json.dumps({"schema": REPORT_SCHEMA, "ok": False,
                                 "error": {"kind": "usage", "detail": detail}},
                                indent=2, sort_keys=True) + "\n")
    return EXIT_USAGE


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="explain.py",
        description="Explain and resolve routes in a Bloodline-generated OpenAPI document.",
        epilog="Exit codes: 0 answered cleanly, 1 unresolved or unreadable metadata, 2 could not run.",
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("spec", nargs="?", default="-", metavar="SPEC",
                        help="OpenAPI JSON path, or '-' for stdin (default).")
    parser.add_argument("method", nargs="?", metavar="METHOD", help="request method to resolve.")
    parser.add_argument("path", nargs="?", metavar="PATH", help="request path or path template.")
    parser.add_argument("--json", action="store_true", help="emit the report as JSON.")
    args = parser.parse_args(argv)

    if args.method is not None and args.method.lower() not in HTTP_METHODS:
        return _usage_failure("unknown method '{0}'".format(args.method))

    try:
        raw, label = _read(args.spec)
        report = explain(load_document(raw, label), args.method, args.path, label)
    except ExplainError as exc:
        return _usage_failure(str(exc))

    if args.json:
        sys.stdout.write(json.dumps(report, indent=2, sort_keys=True) + "\n")
    else:
        sys.stdout.write(render_text(report) + "\n")
    return EXIT_OK if report["ok"] else EXIT_UNANSWERED


if __name__ == "__main__":
    raise SystemExit(main())
