#!/usr/bin/env python3
"""CI gate that builds a Bloodline release binary and measures it against a byte budget.

Bloodline ships optional add-on source modules into the `bloodline/` library, and every one of
them that a workspace installs is reachable from the compiler's build graph. A workspace can
therefore grow a release binary without any source file in the application member changing. This
tool answers the two questions a size review needs: what did the release artifact weigh, and which
add-ons were installed while it was built.

It shells out to the real toolchain (`blood build ENTRY --release -o OUT`) and reads the artifact
back. Nothing is parsed out of the compiler's IR and no build is simulated: an entry that does not
compile is a build failure, not a zero-byte report.

Usage
-----
    python3 -B tools/size.py                              # discover workspace, build to a temp dir
    python3 -B tools/size.py --entry api.main --json
    python3 -B tools/size.py --max-bytes 8388608          # fail the gate above 8 MiB
    python3 -B tools/size.py --binary bin/server          # keep the artifact at this path
    python3 -B tools/size.py --blood ./fake-blood         # name the compiler (offline tests)

Inputs
------
``--entry``     Entry point to build, e.g. ``api.main``. Default: the ``entry`` field of the
                application member's ``package.blood``, falling back to ``api.main``.
``--binary``    Path for the release artifact. Default: a fresh temporary directory that is removed
                again, so a plain run leaves no build output behind. A named path is kept.
``--max-bytes`` Byte budget. Default: no budget, reported as ``threshold.status == "unset"``.
``--json``      Emit one machine-readable JSON report on stdout instead of the text table.
``--workspace`` Blood workspace to measure. Default: walk up from the current directory until a
                ``workspace.blood`` is found, so the tool runs from any member subdirectory.
``--blood``     Compiler executable. Default: ``blood`` on PATH.
``--indent``    JSON indent; 0 for a single line (default 2).

Output
------
The report carries ``binary`` (path, bytes, sha256), ``toolchain`` (active version, the version the
workspace pins, whether they match), ``addons`` (installed, disabled, incomplete, unattributed), ``threshold``
(limit, over-bytes, status) and ``build`` (argv, seconds, whether the artifact was kept). Artifact
paths are reported relative to the workspace whenever they live inside it, and the workspace itself
is reported relative to the directory the tool was called from.
Under ``--json`` a run that could not measure anything still writes one JSON object with
``ok: false``, ``error`` and an optional ``hint``, so a parent never has to parse prose for status.

Exit codes
----------
    0  measured, and at or under the budget (or no budget was given)
    1  measured, and over the budget
    2  could not run: no workspace, no compiler, bad arguments, or the build failed
"""

import argparse
import hashlib
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

REPORT_SCHEMA = "bloodline-size/1"
FRAMEWORK_MEMBER = "bloodline"
KNOWN_ADDONS = ("cache", "compression", "observability", "proxy", "receipts", "sensitive", "webhooks", "weighted-quota")
TOOLCHAIN_RE = re.compile(r"\d+\.\d+\.\d+")
EXIT_OK = 0
EXIT_OVER = 1
EXIT_CANNOT = 2


class SizeError(Exception):
    """The tool could not produce a measurement."""


def rel(path, root):
    try:
        return str(path.resolve().relative_to(root.resolve()))
    except ValueError:
        return str(path)


def here(path):
    """Relative to the directory the caller ran from, including ``..`` when the workspace sits above
    it. os.path.relpath is the only helper that walks upward, and it needs both sides resolved first
    because a macOS temp directory reaches /private/var through a symlink."""
    try:
        return os.path.relpath(path.resolve(), Path.cwd())
    except ValueError:
        return str(path)


def read_text(path, label):
    try:
        return path.read_text(encoding="utf-8")
    except OSError as exc:
        raise SizeError("cannot read {0} {1}: {2}".format(label, path, exc.strerror or exc))


def discover(start):
    folder = Path(start)
    for candidate in [folder, *folder.parents]:
        if (candidate / "workspace.blood").is_file():
            return candidate
    raise SizeError("no workspace.blood at or above {0}".format(folder),
                    "Run this from a Blood workspace, or pass --workspace.")


def members_of(text):
    block = re.search(r"members:\s*\[(.*?)\]", text, re.S)
    return re.findall(r'"([^"]+)"', block.group(1)) if block else []


def pinned_toolchain(root):
    found = re.search(r'toolchain:\s*"([^"]+)"', read_text(root / "workspace.blood", "workspace"))
    return found.group(1) if found else ""


def default_entry(root):
    """The application member's declared entry, so a checkout measures sample.main and a
    generated workspace measures its own api entry without either path being hardcoded."""
    workspace = root / "workspace.blood"
    if not workspace.is_file():
        return "api.main"
    members = [m for m in members_of(read_text(workspace, "workspace")) if m != FRAMEWORK_MEMBER]
    for member in members:
        package = root / member / "package.blood"
        if package.is_file():
            found = re.search(r'entry:\s*"([^"]+)"', read_text(package, "package"))
            if found:
                return found.group(1)
    return "api.main"


def addon_files(name):
    base = "addon_" + name.replace("-", "_")
    return (base + ".blood", base + "_tests.blood")


def addon_universe(root):
    """Names the checkout ships, else the names this release of Bloodline knows about. A generated
    workspace has no addons/ directory but can still have add-on files vendored into bloodline/."""
    catalog = root / "addons"
    if catalog.is_dir():
        found = sorted(p.name for p in catalog.iterdir() if p.is_dir())
        if found:
            return tuple(found)
    return KNOWN_ADDONS


def installed_addons(root):
    library = root / FRAMEWORK_MEMBER
    universe = addon_universe(root)
    installed, disabled, incomplete = [], [], []
    for name in universe:
        present = [(library / f).is_file() for f in addon_files(name)]
        if all(present):
            installed.append(name)
        elif any(present):
            incomplete.append(name)
        else:
            disabled.append(name)
    stray = sorted(p.name for p in library.glob("addon_*.blood")) if library.is_dir() else []
    expected = {f for name in installed + incomplete for f in addon_files(name)}
    return {"installed": installed, "disabled": disabled, "incomplete": incomplete,
            "unattributed": [s for s in stray if s not in expected]}


def sha256_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1 << 20), b""):
            digest.update(block)
    return digest.hexdigest()


def measure(path):
    if not path.is_file():
        raise SizeError("{0} is not a regular file".format(path))
    try:
        stat = path.stat()
    except OSError as exc:
        raise SizeError("cannot read the artifact {0}: {1}".format(path, exc.strerror or exc))
    return {"path": str(path), "bytes": stat.st_size, "sha256": sha256_file(path)}


def toolchain(blood, pinned):
    try:
        done = subprocess.run([str(blood), "--version"], capture_output=True, text=True)
    except OSError as exc:
        raise SizeError("{0} could not run: {1}".format(blood, exc))
    line = (done.stdout or done.stderr).strip().splitlines()
    head = line[0] if line else ""
    found = TOOLCHAIN_RE.search(head)
    if done.returncode != 0 or not found:
        raise SizeError("{0} --version reported no toolchain version{1}".format(
            blood, "" if done.returncode == 0 else " (status {0})".format(done.returncode)),
            "Pass --blood with a working compiler, or install the pinned toolchain.")
    version = found.group(0)
    return {"active": version, "pinned": pinned, "matches": not pinned or version == pinned,
            "reported": head}


def build(blood, entry, output, root):
    argv = [str(blood), "build", entry, "--release", "-o", str(output)]
    started = time.monotonic()
    try:
        done = subprocess.run(argv, cwd=str(root), capture_output=True, text=True)
    except OSError as exc:
        raise SizeError("{0} could not run: {1}".format(blood, exc),
                        "Install Blood or pass --blood with the compiler to use.")
    seconds = round(time.monotonic() - started, 3)
    if done.returncode != 0:
        tail = (done.stderr.strip() or done.stdout.strip() or "no output").splitlines()[-1]
        raise SizeError("blood build {0} failed with status {1}: {2}".format(entry, done.returncode, tail),
                        "Re-run `{0}` in {1} for the full compiler report.".format(
                            shlex.join(str(p) for p in argv), root))
    if not Path(output).is_file():
        raise SizeError("blood build {0} reported success but wrote no artifact".format(entry))
    return argv, seconds


def gate(total, limit):
    if limit is None:
        return {"max_bytes": None, "status": "unset", "over_bytes": 0, "used_percent": None}
    over = max(0, total - limit)
    return {"max_bytes": limit, "status": "fail" if over else "pass", "over_bytes": over,
            "used_percent": round(total * 100.0 / limit, 2) if limit else None}


def report(root, entry, binary, chain, addons, argv, seconds, kept, limit):
    payload = measure(binary)
    payload["path"] = rel(Path(payload["path"]), root)
    threshold = gate(payload["bytes"], limit)
    return {"schema": REPORT_SCHEMA, "ok": threshold["status"] != "fail",
            "workspace": here(root), "entry": entry, "release": True,
            "binary": payload, "toolchain": chain, "addons": addons,
            "threshold": threshold,
            "build": {"command": [str(p) for p in argv], "seconds": seconds, "kept": kept}}


def human_size(total):
    for unit, scale in (("GiB", 1073741824.0), ("MiB", 1048576.0), ("KiB", 1024.0)):
        if total >= scale:
            return "{0:.2f} {1}".format(total / scale, unit)
    return "{0} B".format(total)


def render_text(doc):
    binary, chain, addons, limit = doc["binary"], doc["toolchain"], doc["addons"], doc["threshold"]
    pinned = "  (workspace pins {0}{1})".format(chain["pinned"], "" if chain["matches"] else ", mismatch") \
        if chain["pinned"] else ""
    rows = [
        "bloodline-size  {0}  release".format(doc["entry"]),
        "  workspace  {0}".format(doc["workspace"]),
        "  binary     {0}".format(binary["path"]),
        "  bytes      {0}  ({1})".format(binary["bytes"], human_size(binary["bytes"])),
        "  sha256     {0}".format(binary["sha256"]),
        "  toolchain  {0}{1}".format(chain["active"], pinned),
        "  addons     {0}".format(", ".join(addons["installed"]) or "none"),
        "  build      {0}s  {1}".format(doc["build"]["seconds"], "kept" if doc["build"]["kept"] else "temp, removed"),
    ]
    if addons["incomplete"] or addons["unattributed"]:
        rows.append("  warning    partial add-ons {0}".format(
            ", ".join(addons["incomplete"] + addons["unattributed"])))
    if limit["status"] == "unset":
        rows.append("  threshold  no budget given")
    else:
        rows.append("  threshold  {0} bytes  {1}  used {2}%{3}".format(
            limit["max_bytes"], limit["status"].upper(), limit["used_percent"],
            "  over by {0}".format(limit["over_bytes"]) if limit["over_bytes"] else ""))
    return "\n".join(rows)


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog="size.py", description="Build and measure a Bloodline release binary against a byte budget.",
        epilog="Exit codes: 0 within budget, 1 over budget, 2 could not run.",
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--entry", help="entry point to build (default: the app member's package.blood entry)")
    parser.add_argument("--binary", help="keep the release artifact at this path (default: a temp dir)")
    parser.add_argument("--max-bytes", type=int, metavar="N", help="byte budget for the gate")
    parser.add_argument("--json", action="store_true", help="emit the JSON report instead of text")
    parser.add_argument("--indent", type=int, default=2, help="JSON indent; 0 for a single line (default 2)")
    parser.add_argument("--workspace", help="Blood workspace to measure (default: nearest workspace.blood)")
    parser.add_argument("--blood", default=os.environ.get("BLOODLINE_BLOOD", ""),
                        help="compiler executable (default: blood on PATH, or $BLOODLINE_BLOOD)")
    args = parser.parse_args(argv)

    if args.max_bytes is not None and args.max_bytes < 0:
        return fail(args, "--max-bytes must not be negative")
    compiler = args.blood or shutil.which("blood")
    if not compiler:
        return fail(args, "blood is not on PATH", "Install the pinned toolchain or pass --blood.")
    try:
        root = discover(args.workspace or Path.cwd())
        entry = args.entry or default_entry(root)
        chain = toolchain(compiler, pinned_toolchain(root))
        addons = installed_addons(root)
        kept = bool(args.binary)
        scratch = None
        if kept:
            target = Path(args.binary)
            if not target.is_absolute():
                target = root / target
            folder = target.parent
            if folder.is_symlink() or not folder.is_dir():
                raise SizeError("cannot write the artifact into {0}".format(folder),
                                "Create the directory first, or omit --binary to use a temp dir.")
        else:
            scratch = tempfile.mkdtemp(prefix="bloodline-size-")
            target = Path(scratch) / "release"
        try:
            command, seconds = build(compiler, entry, target, root)
            doc = report(root, entry, target, chain, addons, command, seconds, kept, args.max_bytes)
        finally:
            if scratch:
                shutil.rmtree(scratch, ignore_errors=True)
    except SizeError as exc:
        return fail(args, *exc.args)

    if args.json:
        sys.stdout.write(json.dumps(doc, indent=args.indent if args.indent > 0 else None, sort_keys=True) + "\n")
    else:
        sys.stdout.write(render_text(doc) + "\n")
    return EXIT_OK if doc["threshold"]["status"] != "fail" else EXIT_OVER


def fail(args, *lines):
    if args.json:
        doc = {"schema": REPORT_SCHEMA, "ok": False, "error": lines[0]}
        if len(lines) > 1:
            doc["hint"] = lines[1]
        sys.stdout.write(json.dumps(doc, indent=args.indent if args.indent > 0 else None, sort_keys=True) + "\n")
    else:
        for line in lines:
            sys.stderr.write("size.py: {0}\n".format(line))
    return EXIT_CANNOT


if __name__ == "__main__":
    raise SystemExit(main())
