#!/usr/bin/env python3
"""Dependency-free watch runner for Blood 0.0.25 workspaces and generated starters.

Only the standard library is used, and scoping rests on what the compiler already
knows: `check` and `lint` run workspace-wide because Blood's store makes them fast,
while the test lane is narrowed to the changed packages and their manifest dependents.
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

TOOLCHAIN = "0.0.25"
RUNNER = "1.0"
WORKSPACE_FILE = "workspace.blood"
PACKAGE_FILE = "package.blood"
LOCK_FILE = "package.lock"
LINT_FILE = "blood-lint.json"
SOURCE_SUFFIX = ".blood"
STATE_NAME = "state.json"
PRUNED = frozenset("""__pycache__ build dist logs node_modules out target venv
                     .cache .coverage .hypothesis .idea .pytest_cache .venv""".split())

RE_MEMBERS = re.compile(r"members:\s*\[(.*?)\]", re.S)
RE_TOOLCHAIN = re.compile(r'toolchain:\s*"([^"]+)"')
RE_NAME = re.compile(r'name:\s*"([^"]+)"')
RE_DEP = re.compile(r'Dep\s*\{\s*name:\s*"([^"]+)"')
RE_ENTRY = re.compile(r'entry:\s*"([^"]+)"')
RE_TEST = re.compile(r'^\s*test\s+"', re.M)
RE_PAIR = re.compile(r"([a-z_]+)=(\d+)")
RE_BLOOD_VERSION = re.compile(r"blood\s+(\S+)")

OK_EXIT = 0
FAIL_EXIT = 1
USAGE_EXIT = 2
ENV_EXIT = 3
INTERRUPT_EXIT = 130

STOP = False


class UserError(Exception):
    """A problem the operator can fix; reported as one line, never a traceback."""


def mark_stop(signum, _frame):
    global STOP
    if STOP:
        return
    STOP = True
    Child.abort()


def read_text(path):
    try:
        return path.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        raise UserError("cannot read {}: {}".format(path, exc.strerror or exc))


def quoted_list(body, pattern):
    found = pattern.search(body)
    return re.findall(r'"([^"]+)"', found.group(1)) if found else []


def walk_sources(directory):
    """Collect .blood files below a directory, skipping stores and vendored trees."""
    found = []
    stack = [Path(directory)]
    while stack:
        current = stack.pop()
        try:
            entries = list(os.scandir(str(current)))
        except OSError:
            continue
        for entry in entries:
            if entry.is_dir(follow_symlinks=False):
                if entry.name.startswith(".") or entry.name in PRUNED:
                    continue
                stack.append(Path(entry.path))
            elif entry.name.endswith(SOURCE_SUFFIX):
                found.append(Path(entry.path))
    return found


class Package(object):
    def __init__(self, name, directory, deps, entry):
        self.name = name
        self.dir = Path(directory)
        self.deps = set(deps)
        self.entry = entry
        self.sources = []
        self._tests = None

    @property
    def test_count(self):
        if self._tests is None:
            self._tests = sum(len(RE_TEST.findall(read_text(p))) for p in self.sources)
        return self._tests


class Workspace(object):
    """Members, packages and dependency edges as declared in the manifests."""

    def __init__(self, root):
        self.root = Path(root).resolve()
        self.toolchain = None
        self.members = []
        self.packages = {}
        self.problems = []

    def load(self):
        self.packages = {}
        self.problems = []
        manifest = self.root / WORKSPACE_FILE
        if manifest.is_file():
            body = read_text(manifest)
            found = RE_TOOLCHAIN.search(body)
            self.toolchain = found.group(1) if found else None
            self.members = quoted_list(body, RE_MEMBERS)
            if not self.members:
                self.problems.append("{} declares no members".format(WORKSPACE_FILE))
        else:
            self.members = []
        if self.members:
            for member in self.members:
                directory = (self.root / member).resolve()
                inside = directory == self.root or str(directory).startswith(str(self.root) + os.sep)
                if not inside:
                    self.problems.append("member {} escapes the workspace".format(member))
                    continue
                self.add_package(directory)
            if not self.packages:
                self.problems.append("no member has a readable {}".format(PACKAGE_FILE))
        else:
            package_file = self.root / PACKAGE_FILE
            if not package_file.is_file():
                raise UserError("no {} or {} in {}".format(WORKSPACE_FILE, PACKAGE_FILE, self.root))
            self.add_package(self.root)
        return self

    def add_package(self, directory):
        package_file = directory / PACKAGE_FILE
        if not package_file.is_file():
            self.problems.append("member {} has no {}".format(directory.name, PACKAGE_FILE))
            return
        body = read_text(package_file)
        named = RE_NAME.search(body)
        if not named:
            self.problems.append("{} declares no package name".format(package_file))
            return
        entry = RE_ENTRY.search(body)
        package = Package(named.group(1), directory, RE_DEP.findall(body),
                          entry.group(1) if entry else None)
        package.sources = walk_sources(directory)
        if not package.sources:
            self.problems.append("package {} has no {} files".format(package.name, SOURCE_SUFFIX))
        self.packages[package.name] = package

    def sources(self):
        files = list(self.extra_files())
        for package in self.packages.values():
            files.extend(package.sources)
        return sorted(set(files), key=str)

    def extra_files(self):
        """Root-level inputs that change a verdict but are not package sources."""
        wanted = [self.root / LOCK_FILE, self.root / LINT_FILE, self.root / WORKSPACE_FILE]
        return [p for p in wanted if p.is_file()]

    def manifests(self):
        return [self.root / WORKSPACE_FILE, self.root / LOCK_FILE, self.root / LINT_FILE] + [
            p.dir / PACKAGE_FILE for p in self.packages.values()
        ]

    def package_of(self, path):
        target = Path(path)
        if not target.is_absolute():
            target = self.root / target
        target = target.resolve()
        best = None
        for package in self.packages.values():
            if package.dir == self.root:
                continue
            if target == package.dir or str(target).startswith(str(package.dir) + os.sep):
                if best is None or len(str(package.dir)) > len(str(best.dir)):
                    best = package
        if best is not None:
            return best.name
        for package in self.packages.values():
            if package.dir == self.root and target.is_file():
                return package.name
        return None

    def dependents(self, name):
        seen = set()
        stack = [name]
        while stack:
            current = stack.pop()
            for package in self.packages.values():
                if current in package.deps and package.name not in seen:
                    seen.add(package.name)
                    stack.append(package.name)
        return seen

    def rel(self, path):
        target = Path(path)
        if not target.is_absolute():
            return str(target)
        try:
            return str(target.resolve().relative_to(self.root))
        except ValueError:
            return None


class Scope(object):
    """A test-lane decision: the command to run, what it covers, and whether to trust it."""

    def __init__(self, argv, files, note, retry=None, skip=""):
        self.argv = argv
        self.files = files
        self.note = note
        self.retry = retry
        self.skip = skip


def discover(start):
    current = Path(start).resolve()
    if current.is_file():
        current = current.parent
    chain = [current] + list(current.parents)
    # workspace.blood wins wherever it is, so running inside a member does not
    # quietly shrink the watch set to that one package
    for candidate in chain:
        if (candidate / WORKSPACE_FILE).is_file():
            return candidate
    for candidate in chain:
        if (candidate / PACKAGE_FILE).is_file():
            return candidate
    raise UserError("no {} or {} above {}; run this inside a Blood workspace".format(
        WORKSPACE_FILE, PACKAGE_FILE, current))


class Snapshot(object):
    """Watches a live file set by (size, mtime) and keys results by content."""

    def __init__(self, provider):
        self.provider = provider
        self.stat = {}
        self.hashes = {}
        self.files = []
        self.baseline()

    def refresh(self):
        self.files = self.provider()
        return self.files

    def poll(self):
        """Report paths whose stat moved or that vanished since the last call."""
        self.refresh()
        changed = []
        seen = set()
        for path in self.files:
            key = str(path)
            seen.add(key)
            try:
                info = path.stat()
                marker = (info.st_size, info.st_mtime_ns)
            except OSError:
                marker = (0, 0)
            before = self.stat.get(key)
            self.stat[key] = marker
            if before is not None and before != marker:
                changed.append(key)
        for key in [k for k in self.stat if k not in seen]:
            del self.stat[key]
            changed.append(key)
        return sorted(set(changed))

    def baseline(self):
        self.refresh()
        for path in self.files:
            try:
                info = path.stat()
            except OSError:
                continue
            self.stat[str(path)] = (info.st_size, info.st_mtime_ns)

    def key(self, paths, extra=""):
        parts = []
        for path in paths:
            key = str(path)
            try:
                info = path.stat()
            except OSError:
                parts.append("{}:absent".format(key))
                continue
            token = (key, info.st_size, info.st_mtime_ns)
            digest = self.hashes.get(token)
            if digest is None:
                try:
                    digest = hashlib.sha256(path.read_bytes()).hexdigest()[:16]
                except OSError as exc:
                    raise UserError("cannot hash {}: {}".format(path, exc.strerror or exc))
                self.hashes[token] = digest
            parts.append("{}:{}".format(key, digest))
        parts.append(extra)
        return hashlib.sha256("\n".join(sorted(parts)).encode("utf-8")).hexdigest()[:32]


class State(object):
    """Remembers lanes that passed, keyed by the content they depended on."""

    def __init__(self, directory, root, fresh, enabled):
        self.path = Path(directory) / STATE_NAME
        self.root = Path(root)
        self.enabled = enabled
        self.lanes = {}
        self.loaded = {}
        if enabled and not fresh and self.path.is_file():
            try:
                stored = json.loads(read_text(self.path))
            except (ValueError, UserError):
                stored = None
            if isinstance(stored, dict) and stored.get("root") == str(root):
                self.loaded = stored.get("lanes") or {}

    def cached(self, lane, key):
        record = self.lanes.get(lane) or self.loaded.get(lane)
        return bool(record and record.get("ok") and record.get("key") == key)

    def record(self, lane, key, ok):
        self.lanes[lane] = {"key": key, "ok": bool(ok)}

    def save(self):
        if not self.enabled:
            return
        merged = dict(self.loaded)
        merged.update(self.lanes)
        merged = dict((lane, record) for lane, record in merged.items() if record.get("ok"))
        try:
            self.path.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.path.parent / (STATE_NAME + ".tmp")
            tmp.write_text(json.dumps({"root": str(self.root), "lanes": merged},
                                      sort_keys=True), encoding="utf-8")
            os.replace(str(tmp), str(self.path))
        except OSError as exc:
            self.enabled = False
            raise UserError("cannot write {}: {}".format(self.path, exc.strerror or exc))


class Child(object):
    """Runs one command in its own process group so Ctrl-C reaches blood too."""

    live = None

    @staticmethod
    def kill(proc):
        try:
            os.killpg(os.getpgid(proc.pid), signal.SIGTERM)
        except OSError:
            try:
                proc.kill()
            except OSError:
                pass

    @classmethod
    def abort(cls):
        if cls.live is not None:
            cls.kill(cls.live)

    @classmethod
    def run(cls, argv, cwd, env, timeout):
        started = time.monotonic()
        try:
            proc = subprocess.Popen(
                [str(a) for a in argv], cwd=str(cwd), env=env,
                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                text=True, errors="replace", start_new_session=True)
        except OSError as exc:
            return Result(False, "cannot launch {}".format(exc.strerror or exc), "", time.monotonic() - started)
        cls.live = proc
        expired = False
        try:
            out, _ = proc.communicate(timeout=timeout)
        except subprocess.TimeoutExpired:
            expired = True
            cls.kill(proc)
            try:
                out, _ = proc.communicate(timeout=15)
            except subprocess.TimeoutExpired:
                proc.kill()
                out, _ = proc.communicate()
        finally:
            cls.live = None
        took = time.monotonic() - started
        text = out or ""
        if STOP:
            return Result(False, "interrupted", text, took)
        if expired:
            return Result(False, "timed out after {:g}s".format(timeout), text, took)
        if proc.returncode != 0:
            return Result(False, "exit {}".format(proc.returncode), text, took)
        return Result(True, "", text, took)


class Result(object):
    def __init__(self, ok, detail, text, took):
        self.ok = ok
        self.detail = detail
        self.text = text
        self.took = took


def parse_summary(text):
    for line in reversed(text.splitlines()):
        if "listed=" in line:
            return dict((k, int(v)) for k, v in RE_PAIR.findall(line))
    return {}


class Lane(object):
    def __init__(self, name, argv, cwd, inputs, note="", retry=None, steps=None, skip=""):
        self.name = name
        self.argv = argv
        self.cwd = cwd
        self.inputs = inputs
        self.note = note
        self.retry = retry
        self.steps = steps
        self.skip = skip


class Printer(object):
    def __init__(self, stream, color, quiet):
        self.stream = stream
        self.quiet = quiet
        if color == "always":
            self.color = True
        elif color == "never":
            self.color = False
        else:
            self.color = bool(getattr(stream, "isatty", lambda: False)()) and \
                os.environ.get("NO_COLOR") is None

    def paint(self, kind, text):
        codes = {"bold": "1", "dim": "2", "red": "31", "green": "32",
                 "yellow": "33", "cyan": "36"}
        if not self.color:
            return text
        return "\033[{}m{}\033[0m".format(codes.get(kind, "0"), text)

    def line(self, text=""):
        self.stream.write(text + "\n")
        self.stream.flush()

    def note(self, text):
        if not self.quiet:
            self.line(text)

    def warn(self, text):
        self.line(self.paint("yellow", text))


def seconds(elapsed):
    return "{:.0f}ms".format(elapsed * 1000) if elapsed < 10 else "{:.1f}s".format(elapsed)


class Dev(object):
    def __init__(self, args, out):
        self.args = args
        self.out = out
        self.root = args.workspace
        self.ws = Workspace(self.root).load()
        self.template = args.starter_template
        self.state_dir = args.state_dir
        self.snap = Snapshot(self.watch_set)
        self.state = State(self.state_dir, self.root, args.fresh, not args.dry_run)
        self.env = dict(os.environ)
        self.env.setdefault("BLOOD", args.blood)
        if args.cohort and "BLOOD_TEST_COHORT" not in os.environ:
            self.env["BLOOD_TEST_COHORT"] = "1"
        if not out.color:
            self.env.setdefault("NO_COLOR", "1")
        self.blood_label = args.blood_label
        self.starter_snapshot = self.snapshot_members()
        self.reload_reason = ""

    # ---- watched set ---------------------------------------------------------

    def warn_environment(self):
        if self.args.starter and (self.template is None or not self.args.new_script.is_file()):
            raise UserError("the starter lane needs {} and a sibling new.py; pass --no-starter "
                            "or --starter-template".format(WORKSPACE_FILE))
        declared = self.ws.toolchain
        running = RE_BLOOD_VERSION.search(self.blood_label or "")
        if declared and declared != TOOLCHAIN:
            self.out.warn("  warning: {} asks for toolchain {}, this runner targets {}".format(
                WORKSPACE_FILE, declared, TOOLCHAIN))
        if declared and running and running.group(1) != declared:
            self.out.warn("  warning: blood reports {} but {} asks for {}".format(
                running.group(1), WORKSPACE_FILE, declared))
        if self.args.starter:
            self.out.note("  starter lane copies [{}] into {}".format(
                ", ".join(self.starter_snapshot) or "template only", self.state_dir / "starter"))

    def watch_set(self):
        files = list(self.ws.sources())
        for path in self.args.focus:
            if path.is_dir():
                files.extend(walk_sources(path))
            elif path.is_file():
                files.append(path)
        if self.template is not None:
            files.extend(walk_sources(self.template))
            if self.args.new_script.is_file():
                files.append(self.args.new_script)
        return sorted(set(files), key=str)

    def needs_reload(self, changed):
        """A manifest moved, so the dependency model has to be rebuilt."""
        for path in changed:
            name = os.path.basename(path)
            if name in (WORKSPACE_FILE, PACKAGE_FILE, LOCK_FILE, LINT_FILE):
                return True
        return False

    def reload(self):
        self.ws = Workspace(self.root).load()
        self.starter_snapshot = self.snapshot_members()
        self.reload_reason = "manifest change · reloaded {} package(s)".format(len(self.ws.packages))
        self.snap.baseline()

    def snapshot_members(self):
        if not (self.args.starter and self.template is not None):
            return []
        manifest = self.template / WORKSPACE_FILE
        if not manifest.is_file():
            return [name for name in ("bloodline",) if name in self.ws.packages]
        wanted = quoted_list(read_text(manifest), RE_MEMBERS)
        copied = []
        for name in wanted:
            package = self.ws.packages.get(name)
            if package is None:
                continue
            if not (self.template / name / PACKAGE_FILE).is_file():
                copied.append(name)
        return copied

    # ---- scoping -------------------------------------------------------------

    def focus_rel(self):
        rels = []
        for path in self.args.focus:
            if path.is_dir():
                rels.extend(self.ws.rel(p) or str(p) for p in walk_sources(path))
            else:
                rels.append(self.ws.rel(path) or str(path))
        return rels

    def full_scope(self, note):
        return Scope([self.args.blood, "test"], self.ws.sources(), note)

    def test_scope(self, changed):
        """Pick test targets, widening whenever the narrow answer cannot be trusted."""
        if self.args.scope == "full":
            return self.full_scope("scope=full")
        if self.ws.problems:
            return self.full_scope("unparsed manifest")
        rels = self.focus_rel() if changed is None else [self.ws.rel(p) or str(p) for p in changed]
        if not rels:
            return self.full_scope("baseline")
        if len(rels) > self.args.max_targets:
            return self.full_scope("{} changed files exceed --max-targets".format(len(rels)))
        names = set()
        for path in rels:
            if os.path.basename(path) in (PACKAGE_FILE, LOCK_FILE, WORKSPACE_FILE, LINT_FILE):
                return self.full_scope("manifest change")
            owner = self.ws.package_of(path)
            if owner is None:
                return self.full_scope("change outside a package")
            names.add(owner)
            names.update(self.ws.dependents(owner))
        tested = set(n for n, pkg in self.ws.packages.items() if pkg.test_count > 0)
        targets = sorted(names & tested)
        if not targets:
            return Scope([], [], "no tests in scope",
                         skip="packages {} declare no test blocks".format(", ".join(sorted(names))))
        if set(targets) >= tested:
            return self.full_scope("scope covers every package")
        inputs = set()
        for name in names:
            package = self.ws.packages.get(name)
            if package is not None:
                inputs.update(package.sources)
                for dependent in self.ws.dependents(name):
                    inputs.update(self.ws.packages[dependent].sources)
        inputs = sorted(inputs, key=str)
        if self.args.scope == "reach":
            paths = [p for p in rels if p.endswith(SOURCE_SUFFIX) and (self.root / p).is_file()]
            if len(paths) == len(rels):
                argv = [self.args.blood, "test", "--all-reaching"] + paths
                retry = Scope([self.args.blood, "test"] + targets, inputs, "package targets")
                return Scope(argv, inputs, "reach cone of {} file(s)".format(len(paths)), retry=retry)
        return Scope([self.args.blood, "test"] + targets, inputs, "targets " + " ".join(targets))

    def lanes(self, changed):
        plan = []
        if not self.args.no_check:
            plan.append(Lane("check", [self.args.blood, "check"], self.root,
                             self.ws.sources(), "workspace"))
        if not self.args.no_lint:
            plan.append(Lane("lint", [self.args.blood, "lint"], self.root,
                             self.ws.sources(), "workspace"))
        if not self.args.no_test:
            scope = self.test_scope(changed)
            if scope.skip:
                plan.append(Lane("test", [], self.root, [], skip=scope.skip))
            else:
                retry = None
                if scope.retry is not None:
                    retry = Lane("test", scope.retry.argv, self.root, scope.retry.files, scope.retry.note)
                plan.append(Lane("test", scope.argv, self.root, scope.files, scope.note, retry=retry))
        for entry in self.args.build:
            safe = re.sub(r"[^A-Za-z0-9_.-]", "_", entry)
            plan.append(Lane("build:" + entry,
                             [self.args.blood, "build", entry, "--dev",
                              "-o", self.state_dir / "bin" / safe],
                             self.root, self.ws.sources(), "dev build"))
        starter = self.starter_lane(changed)
        if starter is not None:
            plan.append(starter)
        return plan

    def starter_lane(self, changed):
        if not self.args.starter:
            return None
        inputs = self.starter_inputs()
        if changed:
            prefixes = [str(self.template), str(self.args.new_script)]
            touched = any(any(str(self.root / p).startswith(prefix) or
                              self.ws.package_of(p) in self.starter_snapshot or
                              os.path.basename(p) in (PACKAGE_FILE, LOCK_FILE, WORKSPACE_FILE)
                              for prefix in prefixes) for p in changed)
            if not touched:
                return Lane("starter", [], self.root, [], skip="unrelated changes")
        dest = self.state_dir / "starter"
        steps = [
            ([sys.executable, str(self.args.new_script), str(dest), "--source", str(self.root)],
             self.root, "generate"),
            ([self.args.blood, "pkg", "fetch"], dest, "fetch"),
            ([self.args.blood, "test"], dest, "test"),
            ([self.args.blood, "check"], dest, "check"),
            ([self.args.blood, "lint"], dest, "lint"),
        ]
        return Lane("starter", [self.args.blood, "test"], dest, inputs,
                    "generated workspace", steps=steps)

    def starter_inputs(self):
        inputs = [self.args.new_script]
        if self.template is not None:
            inputs.extend(walk_sources(self.template))
            if (self.template / WORKSPACE_FILE).is_file():
                inputs.append(self.template / WORKSPACE_FILE)
        for name in self.starter_snapshot:
            package = self.ws.packages.get(name)
            if package is not None:
                inputs.extend(package.sources)
        for path in (self.root / LOCK_FILE, self.root / WORKSPACE_FILE):
            if path.is_file():
                inputs.append(path)
        return sorted(set(p for p in inputs if p.is_file()), key=str)

    # ---- execution -----------------------------------------------------------

    def echo_failure(self, name, detail, text):
        self.out.line("  {}  {}".format(name, self.out.paint("red", detail)))
        body = [line for line in text.splitlines() if line.strip()]
        limit = self.args.tail
        shown = body[-limit:] if limit else body
        for line in shown:
            self.out.line("    " + line)
        if len(body) > len(shown):
            self.out.line(self.out.paint(
                "dim", "    ... {} earlier line(s); pass --tail 0 to see all".format(
                    len(body) - len(shown))))

    def run_lane(self, lane):
        command = " ".join(str(a) for a in lane.argv)
        if lane.steps:
            command = " | ".join(" ".join(str(a) for a in argv) for argv, _, _ in lane.steps)
        key = self.snap.key(lane.inputs, "{} {}".format(self.blood_label, command))
        if self.state.cached(lane.name, key):
            self.out.note("  {:<9}{}      inputs unchanged".format(
                lane.name, self.out.paint("green", "ok")))
            return True, True
        if self.args.dry_run:
            self.out.note("  {:<9}{}      {}".format(
                lane.name, self.out.paint("cyan", "plan"), command))
            return True, False
        if lane.steps:
            shutil.rmtree(str(self.state_dir / "starter"), ignore_errors=True)
            for argv, cwd, label in lane.steps:
                result = Child.run(argv, cwd, self.env, self.args.timeout)
                if not result.ok:
                    self.echo_failure(lane.name, "FAIL {} at {}".format(result.detail, label), result.text)
                    self.state.record(lane.name, key, False)
                    return False, False
                if self.args.verbose and result.text.strip():
                    for line in result.text.strip().splitlines():
                        self.out.note(self.out.paint("dim", "    " + line))
            self.out.note("  {:<9}{}      {}".format(lane.name, self.out.paint("green", "ok"), lane.note))
            self.state.record(lane.name, key, True)
            return True, False
        result = Child.run(lane.argv, lane.cwd, self.env, self.args.timeout)
        if not result.ok and lane.retry is not None and not parse_summary(result.text).get("picked"):
            self.out.warn("  {:<9}{}      {} · {}; falling back to {}".format(
                lane.name, self.out.paint("yellow", "widen"), lane.note, result.detail,
                lane.retry.note))
            retry = lane.retry
            result = Child.run(retry.argv, retry.cwd, self.env, self.args.timeout)
            lane = retry
        if result.ok:
            counts = parse_summary(result.text)
            detail = seconds(result.took)
            if counts:
                picked = counts.get("picked") or counts.get("executed") or 0
                detail += " · {} test(s)".format(picked)
                if counts.get("passed"):
                    detail += " · {} passed".format(counts["passed"])
                if counts.get("cached"):
                    detail += " · {} cached".format(counts["cached"])
            if lane.note:
                detail += " · " + lane.note
            self.out.note("  {:<9}{}      {}".format(lane.name, self.out.paint("green", "ok"), detail))
            if self.args.verbose and result.text.strip():
                for line in result.text.strip().splitlines():
                    self.out.note(self.out.paint("dim", "    " + line))
            self.state.record(lane.name, key, True)
            return True, False
        self.echo_failure(lane.name, "FAIL {}".format(result.detail), result.text)
        self.state.record(lane.name, key, False)
        return False, False

    def run_pass(self, changed, label):
        started = time.monotonic()
        if changed is None and self.args.focus:
            changed = self.focus_rel()
        if changed and self.needs_reload(changed):
            self.reload()
            changed = None
        head = "── {} {}".format(time.strftime("%H:%M:%S"), label)
        if changed:
            listed = ", ".join(self.ws.rel(p) or os.path.basename(p) for p in changed[:5])
            if len(changed) > 5:
                listed += " (+{} more)".format(len(changed) - 5)
            head += " · " + listed
        elif self.reload_reason:
            head += " · " + self.reload_reason
        self.out.line("")
        self.out.line(self.out.paint("bold", head))
        blocked = None
        failed = []
        ran = 0
        for lane in self.lanes(changed):
            if lane.skip:
                self.out.note("  {:<9}{}      {}".format(
                    lane.name, self.out.paint("dim", "skip"), lane.skip))
                continue
            if blocked is not None:
                self.out.note("  {:<9}{}      {}".format(
                    lane.name, self.out.paint("dim", "skip"), "{} failed".format(blocked)))
                continue
            ok, cached = self.run_lane(lane)
            if not cached:
                ran += 1
            if not ok:
                failed.append(lane.name)
                if lane.name == "check":
                    blocked = lane.name
        took = time.monotonic() - started
        if failed:
            self.out.line(self.out.paint("red", "→ FAIL {} · {}").format(", ".join(failed), seconds(took)))
        elif ran == 0:
            self.out.line(self.out.paint("dim", "→ up to date · {}").format(seconds(took)))
        else:
            self.out.line(self.out.paint("green", "→ pass · {} lane(s) in {}").format(ran, seconds(took)))
        if not self.args.dry_run:
            self.state.save()
        return not failed

    # ---- watch loop ----------------------------------------------------------

    def watch(self):
        pending = []
        quiet_at = None
        self.run_pass(None, "initial pass")
        self.out.note(self.out.paint(
            "dim", "  watching {} source(s) every {:.0f}ms · Ctrl-C to stop".format(
                len(self.snap.files), self.args.interval)))
        while not STOP:
            time.sleep(max(self.args.interval, 20.0) / 1000.0)
            found = self.snap.poll()
            if found:
                pending = sorted(set(pending) | set(found))
                quiet_at = time.monotonic() + self.args.debounce / 1000.0
                continue
            if pending and quiet_at is not None and time.monotonic() >= quiet_at:
                batch, pending, quiet_at = pending, [], None
                if STOP:
                    return
                self.run_pass(batch, "changed")
        return


def build_parser():
    parser = argparse.ArgumentParser(
        prog="dev.py",
        description=__doc__,
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog="""Scoping
  check and lint run workspace-wide on every pass. Blood's store already makes
  them incremental and they cost about a third of a second, so per-file scoping
  was measured to be slower than simply running the workspace.

  The test lane is the expensive one, so it is narrowed. package scope (default)
  runs the changed packages and every package whose {package} declares a
  dependency on them, skipping packages that declare no test blocks. The run
  widens back to the whole workspace when anything graph-wide moves: a manifest,
  package.lock, a file outside a known package, more than --max-targets changed
  sources, or a workspace that failed to parse. A narrow pass is therefore never
  an unsound one.

  reach scope asks the compiler for each file's test cone with --all-reaching.
  That is exact, but pays for a cone search, so the lane falls back to package
  targets if the compiler refuses them.

  A lane is only remembered when it passed and is keyed by content hash, so a
  second --once does no work while a failure is always retried.

Examples
  python3 skills/bloodline/scripts/dev.py --once
  python3 skills/bloodline/scripts/dev.py --once bloodline/groups.blood
  python3 skills/bloodline/scripts/dev.py --scope reach --build sample.main
  python3 skills/bloodline/scripts/dev.py --starter --no-lint
""".format(package=PACKAGE_FILE),
    )
    parser.add_argument("paths", nargs="*", help="files or directories to focus on")
    parser.add_argument("--workspace", metavar="DIR", help="workspace root (default: nearest manifest above the current directory)")
    parser.add_argument("--once", action="store_true", help="run a single pass and exit 0, or {} if a lane failed".format(FAIL_EXIT))
    parser.add_argument("--blood", default=os.environ.get("BLOOD", "blood"), help="blood executable (default: $BLOOD, else 'blood')")
    parser.add_argument("--scope", choices=("package", "reach", "full"), default="package", help="how to choose test targets (default: package)")
    parser.add_argument("--all", action="store_true", help="run the full workspace test lane instead of affected tests")
    parser.add_argument("--max-targets", type=int, default=8, metavar="N", help="widen to the full workspace above this many changed sources (default: 8)")
    parser.add_argument("--no-check", action="store_true", help="skip blood check")
    parser.add_argument("--no-lint", action="store_true", help="skip blood lint")
    parser.add_argument("--no-test", action="store_true", help="skip blood test")
    parser.add_argument("--build", action="append", default=[], metavar="ENTRY", help="also compile an entry point with --dev (repeatable)")
    parser.add_argument("--starter", action="store_true", help="regenerate and verify the skill starter in a scratch workspace")
    parser.add_argument("--no-starter", action="store_true", help="never run the starter lane")
    parser.add_argument("--starter-template", metavar="DIR", help="starter template to copy (default: assets/starter beside this script)")
    parser.add_argument("--interval", type=float, default=400.0, metavar="MS", help="watch poll interval in milliseconds (default: 400)")
    parser.add_argument("--debounce", type=float, default=250.0, metavar="MS", help="milliseconds of quiet before a pass starts (default: 250)")
    parser.add_argument("--timeout", type=float, default=600.0, metavar="SEC", help="kill a blood command after this long (default: 600)")
    parser.add_argument("--tail", type=int, default=40, metavar="N", help="diagnostic lines to echo per failure, 0 for all (default: 40)")
    parser.add_argument("--state", metavar="DIR", help="directory for cached verdicts and the scratch starter")
    parser.add_argument("--fresh", action="store_true", help="ignore verdicts cached by previous runs")
    parser.add_argument("--no-cohort", action="store_true", help="do not set BLOOD_TEST_COHORT=1 for the test lane")
    parser.add_argument("--dry-run", action="store_true", help="print planned commands without running or caching them")
    parser.add_argument("-v", "--verbose", action="store_true", help="also echo blood's output for passing lanes")
    parser.add_argument("-q", "--quiet", action="store_true", help="print only failures and the pass summary")
    parser.add_argument("--color", choices=("auto", "always", "never"), default="auto", help="colour the report (default: auto on a terminal)")
    parser.add_argument("-V", "--version", action="store_true", help="print the runner version and exit")
    return parser


def resolve_focus(raw, root, template):
    focus = []
    for item in raw:
        path = Path(item)
        if path.is_absolute():
            path = path.resolve()
        else:
            for base in (root, Path.cwd()):
                guess = (base / path).resolve()
                if guess.exists():
                    path = guess
                    break
            else:
                raise UserError("no such path: {}".format((root / path).resolve()))
        allowed = [root] + ([template] if template is not None else [])
        if not any(path == parent or str(path).startswith(str(parent) + os.sep) for parent in allowed):
            raise UserError("{} is outside the workspace {}{}".format(
                path, root, "" if template is None else " or starter template"))
        focus.append(path)
    return focus


def auto_starter(root, template, new_script):
    """The starter lane is the framework checkout's own concern, not an app's."""
    return bool(template is not None and new_script.is_file()
                and (root / "tests" / "verify.sh").is_file()
                and (root / "bloodline" / PACKAGE_FILE).is_file())


def install_handlers():
    for number in (signal.SIGTERM, signal.SIGINT):
        try:
            signal.signal(number, mark_stop)
        except (ValueError, OSError):
            pass


def probe_blood(binary, cwd):
    result = Child.run([binary, "--version"], cwd, dict(os.environ), 120)
    if not result.ok:
        if "cannot launch" in result.detail:
            raise UserError("'{}' {}: install Blood {} or pass --blood PATH".format(
                binary, result.detail, TOOLCHAIN))
        first = (result.text.strip().splitlines() or ["no output"])[0]
        raise UserError("`{} --version` failed ({}): {}".format(binary, result.detail, first))
    return (result.text or "").strip().splitlines()[0] if result.text.strip() else binary


def main(argv=None, stream=None):
    global STOP
    parser = build_parser()
    args = parser.parse_args(argv)
    out = Printer(stream if stream is not None else sys.stdout, args.color, args.quiet)
    if args.version:
        out.line("bloodline-dev {} · targets Blood {}".format(RUNNER, TOOLCHAIN))
        return OK_EXIT
    STOP = False
    if args.starter and args.no_starter:
        parser.error("--starter and --no-starter cannot be combined")
    if args.all:
        args.scope = "full"
    args.cohort = not args.no_cohort
    args.new_script = Path(__file__).resolve().parent / "new.py"
    try:
        template = Path(args.starter_template).resolve() if args.starter_template else None
        if template is not None and not template.is_dir():
            raise UserError("no such starter template: {}".format(template))
        start = Path(args.workspace).resolve() if args.workspace else Path.cwd()
        if not start.is_dir():
            raise UserError("no such directory: {}".format(start))
        args.workspace = discover(start)
        if template is None:
            beside = Path(__file__).resolve().parent.parent / "assets" / "starter"
            template = beside if beside.is_dir() else None
        args.starter_template = template
        args.starter = bool((auto_starter(args.workspace, template, args.new_script)
                             or args.starter) and not args.no_starter)
        args.focus = resolve_focus(args.paths, args.workspace, template)
        args.blood_label = probe_blood(args.blood, args.workspace)
        args.state_dir = Path(args.state).resolve() if args.state else \
            Path(tempfile.gettempdir()) / "bloodline-dev" / \
            hashlib.sha256(str(args.workspace).encode()).hexdigest()[:12]
        try:
            args.state_dir.mkdir(parents=True, exist_ok=True)
        except OSError as exc:
            raise UserError("cannot create state directory {}: {}".format(
                args.state_dir, exc.strerror or exc))
        dev = Dev(args, out)
        if not dev.ws.sources():
            raise UserError("no {} files under the workspace members of {}".format(
                SOURCE_SUFFIX, args.workspace))
        dev.warn_environment()
        out.note("dev · {}".format(args.workspace))
        out.note("  {} · members [{}] · packages [{}] · {} source(s)".format(
            args.blood_label, ", ".join(dev.ws.members) or ".",
            ", ".join(sorted(dev.ws.packages)), len(dev.ws.sources())))
        out.note("  scope {} · state {}{}".format(
            args.scope, args.state_dir, " · dry run" if args.dry_run else ""))
        for problem in dev.ws.problems:
            out.warn("  warning: {} · using the full workspace test scope".format(problem))
        install_handlers()
        if args.once:
            return OK_EXIT if dev.run_pass(None, "initial pass") else FAIL_EXIT
        dev.watch()
        return INTERRUPT_EXIT if STOP else OK_EXIT
    except UserError as exc:
        out.line(out.paint("red", "dev: {}".format(exc)))
        return ENV_EXIT
    except KeyboardInterrupt:
        return INTERRUPT_EXIT
    finally:
        Child.abort()


if __name__ == "__main__":
    install_handlers()
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(INTERRUPT_EXIT)
