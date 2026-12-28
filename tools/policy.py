#!/usr/bin/env python3
"""CI gate that diffs a serialized Bloodline OpenAPI document against a reviewed public allowlist.

Bloodline's ``App.openapi`` writes one operation object per registered route. Each operation
carries ``x-bloodline-guarded``: ``true`` means an explicit route or inherited verifier is registered,
``false`` means it is publicly reachable without authentication. This gate requires a boolean marker.
Owner, middleware and body-limit metadata describe the route independently.

This tool treats that marker as the source of truth for exposure and compares it against a
human-reviewed allowlist of the ``(METHOD, path-template)`` pairs that are *permitted to be
public*. It is a review gate, not an authorization engine: it catches routes that quietly became
public, methods that drifted onto a reviewed path, exceptions that went stale, and any operation
whose access metadata cannot be read.

Usage
-----
    python3 -B tools/policy.py --allowlist tests/public-allowlist.txt \
        --openapi sample.openapi.json

    # read the document from a build instead of a file:
    "$tmp/routes-doc" | python3 -B tools/policy.py --allowlist ... --openapi -

    python3 -B tools/policy.py --help

Inputs
------
``--openapi``   Path to the serialized OpenAPI JSON document, or ``-`` for stdin (default).
``--allowlist`` Path to the reviewed allowlist. One entry per line: ``METHOD /path``. Blank lines
                and ``#`` comments are ignored. Methods are case-insensitive; paths must be the
                exact template from the document (e.g. ``/orders/{id}``), leading slash included.
                A document with no public routes still requires the flag; pass an empty file.

Output
------
``--format json`` (default) writes one machine-readable JSON report to stdout, suitable for a CI
artifact or a follow-up ``jq`` step. ``--format text`` renders the same findings for humans.

Exit codes
----------
    0  every public operation is reviewed, no stale entries, no ambiguous metadata
    1  findings were reported (the diff failed; see ``findings``)
    2  the tool could not run (unparseable JSON, unreadable file, bad arguments)

Every finding is one of: ``access_metadata`` (missing/non-bool guard), ``public_unlisted`` (a
brand-new public path), ``method_drift`` (a newly public method on an already-reviewed path), or
``stale_exception`` (a reviewed public entry that is no longer public, or is gone). Ordering is
deterministic: findings sort by ``(code, path, method)`` and operations by ``(path, method)``.
"""

import argparse
import json
import sys


GUARD_KEY = "x-bloodline-guarded"
REPORT_SCHEMA = "bloodline-policy/1"

# Path Item fields that are not operations. Extensions (``x-*``) and ``$ref`` are skipped by rule.
PATH_ITEM_NON_OPERATIONS = frozenset({"summary", "description", "servers", "parameters"})
# Methods Bloodline can register. ``connect`` is never serialized, so allowing it here only makes
# an allowlist entry for it a guaranteed stale exception.
HTTP_METHODS = frozenset(
    {"get", "put", "post", "delete", "options", "head", "patch", "trace", "query", "connect"}
)

EXIT_OK = 0
EXIT_FINDINGS = 1
EXIT_USAGE = 2


def _emit(reason):
    """Structured, non-boolean reason for an unreadable access marker."""
    if reason == "missing":
        return "operation has no {0} marker".format(GUARD_KEY)
    if reason == "not-boolean":
        return "{0} is not a JSON boolean".format(GUARD_KEY)
    return reason


def parse_allowlist(text):
    """Return ``(entries, errors)``. ``entries`` is a set of ``(METHOD, path)``; ``errors`` is a
    list of ``{line, text, reason}`` for every reviewable-but-malformed entry."""
    entries = set()
    errors = []
    seen = {}
    for number, raw in enumerate(text.splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        tokens = line.split()
        if len(tokens) != 2:
            errors.append({"line": number, "text": raw,
                           "reason": "expected 'METHOD /path', found {0} field(s)".format(len(tokens))})
            continue
        method, path = tokens[0].upper(), tokens[1]
        if method.lower() not in HTTP_METHODS:
            errors.append({"line": number, "text": raw,
                           "reason": "unknown method '{0}'".format(tokens[0])})
            continue
        if not path.startswith("/"):
            errors.append({"line": number, "text": raw,
                           "reason": "path must start with '/'"})
            continue
        entry = (method, path)
        if entry in seen:
            errors.append({"line": number, "text": raw,
                           "reason": "duplicate of line {0}".format(seen[entry])})
            continue
        seen[entry] = number
        entries.add(entry)
    return entries, errors


def parse_openapi(document):
    """Walk the document into operation rows. Returns ``(operations, invalid_rows, errors)``.

    ``operations`` is a dict keyed by ``(METHOD, path)`` -> ``True``/``False`` guarded flag, holding
    only rows whose access metadata is trustworthy. ``invalid_rows`` is the set of ``(METHOD, path)``
    present but unreadable (missing/non-bool marker) -- they must never be treated as public.
    ``errors`` is a list of structural findings with ``code`` already assigned.
    """
    operations = {}
    invalid_rows = set()
    errors = []

    if not isinstance(document, dict):
        return operations, invalid_rows, [{
            "code": "openapi_structure", "method": "*", "path": "",
            "detail": "document root is not a JSON object",
        }]

    paths = document.get("paths")
    if paths is None:
        errors.append({"code": "openapi_structure", "method": "*", "path": "",
                       "detail": "document has no 'paths' object"})
        return operations, invalid_rows, errors
    if not isinstance(paths, dict):
        errors.append({"code": "openapi_structure", "method": "*", "path": "",
                       "detail": "'paths' is not a JSON object"})
        return operations, invalid_rows, errors

    for path, item in paths.items():
        if not isinstance(path, str) or not path.startswith("/"):
            errors.append({"code": "openapi_structure", "method": "*", "path": str(path),
                           "detail": "path key must be a template starting with '/'"})
            continue
        if not isinstance(item, dict):
            errors.append({"code": "openapi_structure", "method": "*", "path": path,
                           "detail": "path item is not a JSON object"})
            continue
        for key, operation in item.items():
            if not (isinstance(key, str) and key.isascii() and key.isalpha() and key == key.lower()):
                # extensions, $ref, summary, servers, ... are not operations.
                continue
            if key in PATH_ITEM_NON_OPERATIONS:
                continue
            if key not in HTTP_METHODS:
                errors.append({"code": "openapi_structure", "method": key.upper(), "path": path,
                               "detail": "path item key is not an HTTP method"})
                continue
            method = key.upper()
            row = (method, path)
            if not isinstance(operation, dict):
                errors.append({"code": "access_metadata", "method": method, "path": path,
                               "detail": "operation is not a JSON object"})
                invalid_rows.add(row)
                continue
            if GUARD_KEY not in operation:
                errors.append({"code": "access_metadata", "method": method, "path": path,
                               "detail": _emit("missing")})
                invalid_rows.add(row)
                continue
            guarded = operation[GUARD_KEY]
            if not isinstance(guarded, bool):
                errors.append({"code": "access_metadata", "method": method, "path": path,
                               "detail": _emit("not-boolean")})
                invalid_rows.add(row)
                continue
            operations[row] = guarded

    return operations, invalid_rows, errors


def evaluate(operations, invalid_rows, allow, allow_errors, structure_errors):
    """Combine parsed inputs into findings, operation rows and counts. Pure; no I/O."""
    findings = list(structure_errors)
    for err in allow_errors:
        findings.append({"code": "allowlist_invalid", "method": "", "path": "",
                         "detail": "allowlist line {0}: {1}: {2}".format(
                             err["line"], err["reason"], err["text"])})

    allow_paths = {path for _, path in allow}
    public = guarded = 0

    for (method, path), is_guarded in operations.items():
        row = {"method": method, "path": path, "guarded": is_guarded,
               "reviewed": (method, path) in allow}
        if is_guarded:
            guarded += 1
            row["status"] = "guarded"
            if (method, path) in allow:
                findings.append({"code": "stale_exception", "method": method, "path": path,
                                 "guarded": True,
                                 "detail": "allowlist marks it public but the marker is guarded"})
        else:
            public += 1
            if row["reviewed"]:
                row["status"] = "reviewed-public"
            elif path in allow_paths:
                row["status"] = "method-drift"
                findings.append({"code": "method_drift", "method": method, "path": path,
                                 "guarded": False,
                                 "detail": "public method on a path reviewed under another method"})
            else:
                row["status"] = "public-unlisted"
                findings.append({"code": "public_unlisted", "method": method, "path": path,
                                 "guarded": False,
                                 "detail": "public path absent from the allowlist"})

    for (method, path) in allow:
        row = (method, path)
        if row in invalid_rows:
            continue  # already surfaced as access_metadata on this method/path; do not double-report
        if row in operations:
            continue  # covered above (public+reviewed, or guarded+stale)
        findings.append({"code": "stale_exception", "method": method, "path": path,
                         "detail": "allowlist entry has no matching operation (removed, renamed, or drifted)"})

    findings.sort(key=lambda f: (f["code"], f["path"], f["method"]))
    operations_rows = sorted(
        (_row_with_status(method, path, operations, invalid_rows, allow, allow_paths)
         for (method, path) in set(operations) | invalid_rows | allow),
        key=lambda r: (r["path"], r["method"]),
    )

    tally = {}
    for finding in findings:
        tally[finding["code"]] = tally.get(finding["code"], 0) + 1

    counts = {
        "paths": len({path for _, path in set(operations) | invalid_rows | allow}),
        "operations": len(operations),
        "public": public,
        "guarded": guarded,
        "ambiguous_metadata": len(invalid_rows),
        "allowlist_entries": len(allow),
        "by_code": tally,
        "total_findings": len(findings),
    }
    return findings, operations_rows, counts


def _row_with_status(method, path, operations, invalid_rows, allow, allow_paths):
    row = (method, path)
    is_reviewed = row in allow
    if row in invalid_rows:
        return {"method": method, "path": path, "guarded": None,
                "reviewed": is_reviewed, "status": "ambiguous"}
    if row in operations:
        guarded = operations[row]
        if guarded:
            status = "guarded-stale" if is_reviewed else "guarded"
        elif is_reviewed:
            status = "reviewed-public"
        elif path in allow_paths:
            status = "method-drift"
        else:
            status = "public-unlisted"
        return {"method": method, "path": path, "guarded": guarded,
                "reviewed": is_reviewed, "status": status}
    return {"method": method, "path": path, "guarded": None,
            "reviewed": True, "status": "stale-exception"}


def build_report(document, allow, allow_errors, source, allowlist_source):
    """Combine a parsed document and allowlist entries into a diff report. No I/O."""
    operations, invalid_rows, errors = parse_openapi(document)
    findings, operations_rows, counts = evaluate(
        operations, invalid_rows, allow, allow_errors, errors)
    return {
        "schema": REPORT_SCHEMA,
        "ok": not findings,
        "openapi_version": document.get("openapi") if isinstance(document, dict) else None,
        "sources": {"openapi": source, "allowlist": allowlist_source,
                    "allowlist_entries": len(allow)},
        "counts": counts,
        "findings": findings,
        "operations": operations_rows,
    }


def render_text(report):
    lines = []
    lines.append("bloodline-policy: {0}".format("PASS" if report["ok"] else "FAIL"))
    if report.get("openapi_version"):
        lines.append("openapi {0}  allowlist {1}".format(
            report["openapi_version"], report["sources"]["allowlist"]))
    counts = report["counts"]
    lines.append("{0} operations ({1} public, {2} guarded, {3} ambiguous) vs {4} reviewed entries".format(
        counts["operations"], counts["public"], counts["guarded"],
        counts["ambiguous_metadata"], counts["allowlist_entries"]))
    if not report["findings"]:
        lines.append("no findings")
    for finding in report["findings"]:
        lines.append("  [{0}] {1} {2} - {3}".format(
            finding["code"], finding["method"] or "-", finding["path"] or "-", finding["detail"]))
    return "\n".join(lines)


def _fail(message):
    json.dump({"schema": REPORT_SCHEMA, "ok": False,
               "error": {"kind": "usage", "detail": message}}, sys.stdout, indent=2)
    sys.stdout.write("\n")
    return EXIT_USAGE


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="policy.py", description="Diff Bloodline OpenAPI exposure against a reviewed public allowlist.",
        epilog="Exit codes: 0 clean, 1 findings, 2 could not run.", formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--openapi", default="-", help="OpenAPI JSON path, or '-' for stdin (default).")
    parser.add_argument("--allowlist", required=True, help="reviewed public 'METHOD /path' allowlist path.")
    parser.add_argument("--format", choices=("json", "text"), default="json", help="report format (default json).")
    parser.add_argument("--indent", type=int, default=2, help="JSON indent; 0 for a single line (default 2).")
    args = parser.parse_args(argv)

    try:
        allow_text = open(args.allowlist, encoding="utf-8").read()
    except OSError as exc:
        return _fail("cannot read allowlist {0}: {1}".format(args.allowlist, exc.strerror or exc))
    allow, allow_errors = parse_allowlist(allow_text)

    if args.openapi == "-":
        raw, label = sys.stdin.read(), "<stdin>"
    else:
        try:
            raw, label = open(args.openapi, encoding="utf-8").read(), args.openapi
        except OSError as exc:
            return _fail("cannot read openapi {0}: {1}".format(args.openapi, exc.strerror or exc))
    try:
        document = json.loads(raw)
    except ValueError as exc:
        return _fail("cannot parse {0}: {1}".format(label, exc))

    report = build_report(document, allow, allow_errors, label, args.allowlist)
    if args.format == "text":
        sys.stdout.write(render_text(report) + "\n")
    else:
        indent = args.indent if args.indent > 0 else None
        sys.stdout.write(json.dumps(report, indent=indent, sort_keys=True) + "\n")
    return EXIT_OK if report["ok"] else EXIT_FINDINGS


if __name__ == "__main__":
    raise SystemExit(main())
