#!/usr/bin/env python3
"""Read-only inventory of the slice manifests in a workspace. Standard library only.

    python3 -B inspect_slices.py --root DIR                    # every slice, as JSON
    python3 -B inspect_slices.py --root DIR finance/invoices   # one slice
    python3 -B inspect_slices.py --root DIR --routes           # human readable method/path lines
    python3 -B inspect_slices.py --root DIR finance/invoices --filter   # the blood test -k value

A manifest is written by slice.py at DIR/.bloodline/slices/<slice>.json, where <slice> is the
slice id (1 to 3 segments) spread across directories, and it looks like

    {"slice": "finance/invoices",
     "files": ["api/finance_invoices_rules.blood", "api/finance_invoices_tests.blood"],
     "commands": ["approve"],
     "routes": [{"method": "POST", "path": "/finance/invoices/{id}/approve"}],
     "test_filter": "finance invoices",
     "namespace": "api.finance_invoices", "mount": "/finance/invoices", "contracts": true}

``slice``, ``files``, ``commands``, ``routes`` and ``test_filter`` are required; ``namespace``,
``mount`` and ``contracts`` are optional and, when present, must agree with the slice id. The
location spells the id, so the ``slice`` field has to match it, and every ``files`` entry must
exist inside the workspace. Nothing is written and no workspace file is executed: this only reads
manifests, so it is safe to run before, after or instead of a build.

A symlinked manifest, an id that is not 1 to 3 valid segments, two manifests claiming one slice,
a route registered by two slices, unparsable JSON, an unknown field, a path that escapes the
workspace, an unsupported method, a non-normalized route path, or a repeated route, file or
command are all invalid or ambiguous and are reported together instead of being guessed at.
``files`` and route lists are sorted in the output, ``commands`` keep their declared order, and
slices are ordered by id, so two runs over the same manifests produce the same bytes.

Exit codes: 0 inventory written, 1 a manifest is invalid, missing or ambiguous, 2 bad usage or an
unusable --root. Every discovered manifest is validated even when one slice is named, because a
workspace with a broken manifest is not a workspace with a valid slice.
"""

import argparse
import json
import re
import sys
from pathlib import Path

SCHEMA = "bloodline-slices/1"
SLICES_DIR = ".bloodline/slices"
FIELDS = ("slice", "files", "commands", "routes", "test_filter")
OPTIONAL = ("namespace", "mount", "contracts")
SEGMENTS = 3
SEGMENT = re.compile(r"^[a-z][a-z0-9_]{1,31}$")
FILE_SEGMENT = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*$")
ROUTE_PATH = re.compile(r"^/(?:(?:[A-Za-z0-9._~-]+|\{[a-z][a-z0-9_]*\})"
                        r"(?:/(?:[A-Za-z0-9._~-]+|\{[a-z][a-z0-9_]*\}))*)?$")
METHODS = ("GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS")
PATH_MAX = 256
FILTER_MAX = 128
RESERVED = set("""api as bloodline break continue derive else enum fails fn for guard guarded http if
import layer let loop main match member move mut namespace needs priv projects pub provide return
routes scope self struct super test true false type use while slice slices mount feature""".split())


def clean_scalar(value, label, where, faults, limit):
    """One printable string with no control characters, trimmed of surrounding space."""
    if not isinstance(value, str):
        faults.append("{0}: {1} must be a string".format(where, label))
        return None
    text = value.strip()
    if not text or len(text) > limit or text != value or any(c in text for c in "\r\n\t\x00"):
        faults.append("{0}: {1} {2!r} must be 1 to {3} printable characters, trimmed".format(
            where, label, value, limit))
        return None
    return text


def check_path(raw, where, faults):
    """A workspace-relative POSIX file path, rejecting anything that can escape the root."""
    text = clean_scalar(raw, "file path", where, faults, PATH_MAX)
    if text is None:
        return None
    if text.startswith("/") or "\\" in text or ":" in text[:2]:
        faults.append("{0}: file path {1!r} must be relative to the workspace root".format(where, raw))
        return None
    parts = text.split("/")
    if any(part in ("", ".", "..") for part in parts):
        faults.append("{0}: file path {1!r} must be normalized, with no '.', '..' or empty "
                      "segments".format(where, raw))
        return None
    if any(not FILE_SEGMENT.match(part) for part in parts):
        faults.append("{0}: file path {1!r} has a segment that is not a plain file "
                      "name".format(where, raw))
        return None
    return text


def check_route(raw, where, faults):
    """One {method, path} registration, with the path normalized the way the router joins it."""
    if not isinstance(raw, dict) or set(raw) != {"method", "path"}:
        faults.append("{0}: route {1!r} must be an object with exactly 'method' and "
                      "'path'".format(where, raw))
        return None
    method = clean_scalar(raw["method"], "route method", where, faults, 8)
    if method is not None:
        method = method.upper()
        if method not in METHODS:
            faults.append("{0}: route method {1!r} is not one of {2}".format(where, raw["method"],
                                                                            " ".join(METHODS)))
            method = None
    path = clean_scalar(raw["path"], "route path", where, faults, PATH_MAX)
    if path is not None and not ROUTE_PATH.match(path):
        faults.append("{0}: route path {1!r} must be a normalized path template such as "
                      "/finance/invoices/{{id}}".format(where, raw["path"]))
        path = None
    if method is None or path is None:
        return None
    return {"method": method, "path": path}


def check_slice_id(value, where, faults):
    text = clean_scalar(value, "slice", where, faults, 99)
    if text is None:
        return None
    parts = text.split("/")
    if not 1 <= len(parts) <= SEGMENTS or not all(SEGMENT.match(part) for part in parts):
        faults.append("{0}: slice {1!r} must be 1 to {2} path segments of 2 to 32 characters "
                      "of lower case letters, digits or underscores, starting with a "
                      "letter".format(where, value, SEGMENTS))
        return None
    taken = sorted(set(parts) & RESERVED)
    if taken:
        faults.append("{0}: slice {1!r} collides with the reserved name(s) {2}".format(
            where, value, " ".join(taken)))
        return None
    return text


def read_manifest(root, path, faults):
    """Parse one manifest into a record, or add every reason it cannot be trusted."""
    where = path.relative_to(root).as_posix()
    if path.is_symlink():
        faults.append("{0}: a symlinked manifest is not a slice record".format(where))
        return None
    located = path.relative_to(root / SLICES_DIR).with_suffix("").as_posix().split("/")
    if not 1 <= len(located) <= SEGMENTS or not all(SEGMENT.match(part) for part in located):
        faults.append("{0}: a manifest must be {1}/<slice>.json with the slice id spread across "
                      "1 to {2} lower case segments".format(where, SLICES_DIR, SEGMENTS))
        return None
    expected = "/".join(located)
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as fault:
        faults.append("{0}: unreadable manifest ({1})".format(where, getattr(fault, "strerror", None) or fault))
        return None
    if not isinstance(document, dict):
        faults.append("{0}: a manifest must be a JSON object".format(where))
        return None
    extra = sorted(set(document) - set(FIELDS) - set(OPTIONAL))
    missing = sorted(set(FIELDS) - set(document))
    problems = (["unexpected " + " ".join(extra)] if extra else []) + \
               (["missing " + " ".join(missing)] if missing else [])
    if problems:
        faults.append("{0}: a manifest's fields must be {1}, optionally {2}: {3}".format(
            where, " ".join(FIELDS), " ".join(OPTIONAL), "; ".join(problems)))
        return None
    declared = check_slice_id(document["slice"], where, faults)
    if declared and declared != expected:
        faults.append("{0}: declares slice {1!r}, so it is ambiguous with the slice name {2!r} "
                      "implied by its location".format(where, declared, expected))
    identifier = declared or expected
    for field, want in (("namespace", "api." + identifier.replace("/", "_")), ("mount", "/" + identifier)):
        if field in document and document[field] != want:
            faults.append("{0}: {1} {2!r} disagrees with slice {3!r}, which needs {4!r}".format(
                where, field, document[field], identifier, want))
    if "contracts" in document and not isinstance(document["contracts"], bool):
        faults.append("{0}: contracts must be true or false".format(where))

    files = []
    if not isinstance(document["files"], list):
        faults.append("{0}: files must be a list of workspace-relative paths".format(where))
    else:
        for entry in document["files"]:
            checked = check_path(entry, where, faults)
            if checked:
                files.append(checked)
        missing_files = sorted(name for name in set(files) if not inside(root, name))
        for name in missing_files:
            faults.append("{0}: file {1!r} is not a regular file inside the workspace".format(where, name))
        if len(files) != len(set(files)):
            faults.append("{0}: files repeats a path".format(where))

    commands = []
    if not isinstance(document["commands"], list):
        faults.append("{0}: commands must be a list of command strings".format(where))
    else:
        for entry in document["commands"]:
            checked = clean_scalar(entry, "command", where, faults, 512)
            if checked:
                commands.append(checked)
        if len(commands) != len(set(commands)):
            faults.append("{0}: commands repeats an entry".format(where))

    routes = []
    if not isinstance(document["routes"], list):
        faults.append("{0}: routes must be a list of {{method, path}} objects".format(where))
    else:
        for entry in document["routes"]:
            checked = check_route(entry, where, faults)
            if checked:
                routes.append(checked)
        pairs = [(route["method"], route["path"]) for route in routes]
        if len(pairs) != len(set(pairs)):
            faults.append("{0}: routes registers the same method and path twice".format(where))

    test_filter = clean_scalar(document["test_filter"], "test_filter", where, faults, FILTER_MAX)
    if test_filter and test_filter.startswith("-"):
        faults.append("{0}: test_filter {1!r} would be read as a blood flag".format(where, test_filter))
        test_filter = None
    if test_filter is None:
        return None

    record = {"slice": identifier, "manifest": where, "files": sorted(set(files)), "commands": commands,
              "routes": sorted(routes, key=lambda r: (r["path"], r["method"])), "test_filter": test_filter}
    for field in OPTIONAL:
        if field in document:
            record[field] = document[field]
    return record


def inside(root, relative):
    """True only for a regular file that resolves within the workspace."""
    target = root / relative
    return target.is_file() and target.resolve().is_relative_to(root)


def discover(root):
    """Every .json under the slices directory, so misplaced manifests are reported not skipped."""
    return sorted((root / SLICES_DIR).rglob("*.json"))


def main(argv=None):
    parser = argparse.ArgumentParser(prog="inspect_slices.py", description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=Path.cwd(),
                        help="workspace to inspect (default: the current directory)")
    parser.add_argument("slice", nargs="?",
                        help="slice id such as finance/invoices (default: every discovered slice)")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--routes", action="store_true", help="print method/path lines instead of JSON")
    mode.add_argument("--filter", action="store_true",
                      help="print only the blood test -k filter instead of JSON")
    args = parser.parse_args(argv)

    root = args.root.expanduser().resolve()
    if not root.is_dir():
        print("inspect_slices.py: {0} is not a directory".format(root), file=sys.stderr)
        return 2
    if args.slice is not None:
        wrong = []
        if check_slice_id(args.slice, "slice", wrong) is None:
            print("inspect_slices.py: " + " ".join(wrong), file=sys.stderr)
            return 2

    faults = []
    slices_dir = root / SLICES_DIR
    if slices_dir.exists() and not slices_dir.is_dir():
        faults.append("{0} exists and is not a directory".format(SLICES_DIR))
    records = []
    for path in [] if faults else discover(root):
        record = read_manifest(root, path, faults)
        if record:
            records.append(record)

    owners = {}
    for record in records:
        for route in record["routes"]:
            key = (route["method"], route["path"])
            if key in owners:
                faults.append("{0} and {1} both register {2} {3}".format(
                    owners[key], record["manifest"], route["method"], route["path"]))
            owners[key] = record["manifest"]
    claimed = {}
    for record in records:
        if record["slice"] in claimed:
            faults.append("{0} and {1} both claim slice {2!r}".format(
                claimed[record["slice"]], record["manifest"], record["slice"]))
        claimed[record["slice"]] = record["manifest"]

    if faults:
        for message in faults:
            print("inspect_slices.py: " + message, file=sys.stderr)
        return 1

    chosen = sorted(records, key=lambda r: r["slice"])
    if args.slice is not None:
        chosen = [record for record in chosen if record["slice"] == args.slice]
        if not chosen:
            print("inspect_slices.py: no manifest declares slice {0!r} under {1}".format(
                args.slice, SLICES_DIR), file=sys.stderr)
            return 1
    if args.filter:
        for record in chosen:
            print(record["test_filter"])
        return 0
    if args.routes:
        for record in chosen:
            for route in record["routes"]:
                print("{0} {1}  ({2})".format(route["method"], route["path"], record["slice"]))
        return 0
    report = {"schema": SCHEMA, "root": str(root), "slice_count": len(chosen), "slices": chosen}
    print(json.dumps(report, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
