"""Verify skills/bloodline/scripts/add.py against a throwaway starter workspace.

Run: python3 -B tests/add_test.py [--keep]

Structural checks always run, then the generated Blood is compiled and tested with the real
toolchain, so a missing `blood` binary is a failure rather than a silent skip. A refusal must
leave every api source byte-identical, and an accepted edit must touch only the expected files.
"""
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

here = Path(__file__).resolve().parents[1]
new = here / "skills/bloodline/scripts/new.py"
add = here / "skills/bloodline/scripts/add.py"
routes_file = "api/projects.blood"
tests_file = "api/tests.blood"
member = "7"


def run(command, cwd=None):
    return subprocess.run([str(part) for part in command], cwd=cwd, capture_output=True, text=True)


def output(done):
    return done.stdout + done.stderr


def workspace_add(root, *arguments):
    return run([sys.executable, "-B", add, "--root", root] + list(arguments), cwd=root)


def snapshot(root):
    return {path.relative_to(root).as_posix(): path.read_text()
            for path in sorted((root / "api").glob("*.blood"))}


def compile_workspace(root, label, passed):
    run(["blood", "pkg", "fetch"], cwd=root)
    for command in ("test", "check", "lint"):
        done = run(["blood", command], cwd=root)
        if done.returncode != 0:
            raise RuntimeError("{0}: blood {1} failed\n{2}".format(label, command, output(done)))
        if command == "test" and "failed=0" not in output(done):
            raise RuntimeError("{0}: blood test reported a failure\n{1}".format(label, output(done)))
    passed.append(label + " compiled, tested and linted")


def kept(old, text):
    """add.py only inserts, so every original line survives in order."""
    wanted = [line for line in old.splitlines() if line.strip()]
    at = 0
    for line in text.splitlines():
        if at < len(wanted) and line == wanted[at]:
            at += 1
    return at == len(wanted)


def apply(root, arguments, changed, passed, label):
    """Run one accepted edit and require that only the named files moved."""
    before = snapshot(root)
    done = workspace_add(root, *arguments)
    if done.returncode != 0:
        raise RuntimeError("{0} was rejected: {1}".format(label, output(done)))
    after = snapshot(root)
    moved = {name for name in set(before) | set(after) if before.get(name) != after.get(name)}
    if moved != set(changed):
        raise RuntimeError("{0} changed {1}, expected {2}".format(label, sorted(moved), sorted(changed)))
    for name, text in after.items():
        if name in before and not kept(before[name], text):
            raise RuntimeError("{0} lost existing lines in {1}".format(label, name))
    compile_workspace(root, label, passed)
    return after


def rejected(root, arguments, pattern, label, passed):
    """A refusal must explain itself and leave every api source untouched."""
    before = snapshot(root)
    done = workspace_add(root, *arguments)
    if done.returncode == 0:
        raise RuntimeError(label + " was accepted: " + output(done))
    if not re.search(pattern, output(done)):
        raise RuntimeError("{0} said: {1}".format(label, output(done)))
    if snapshot(root) != before:
        raise RuntimeError(label + " changed the workspace")
    passed.append(label + " refused")


def titles(label, declared):
    wanted = [label + " denies anonymous callers",
              label + " checks membership before the body contract"]
    if declared:
        wanted.append(label + " rejects properties outside its declared contract")
    return ['test "%s"' % wanted[0], 'test "%s"' % wanted[1], 'test "%s"' % wanted[2]]


def feature(root, name, path, passed, declared):
    after = apply(root, ("feature", name), ["api/{0}.blood".format(name), routes_file, tests_file],
                  passed, "feature " + name)
    text = after["api/{0}.blood".format(name)]
    mounted = '.scope("/%s", api.%s.routes)' % (name, name)
    chain = after[routes_file].split("pub fn routes(", 1)[1].split("\n}", 1)[0]
    if chain.count(mounted) != 1 or not chain.rstrip().endswith(mounted):
        raise RuntimeError("the new mount must appear exactly once at the end of routes()")
    for title in titles(name, declared):
        if after[tests_file].count(title) != 1:
            raise RuntimeError("missing generated test " + title)
    if text.count(".contract(") != declared:
        raise RuntimeError("api/%s.blood does not match the workspace contract lane" % name)
    if "public_group" in text or "bloodline.guard(" in text or text.count("scope.clone()") != 1:
        raise RuntimeError("api/%s.blood must inherit its verified member once" % name)
    if text.count(".post(") != 1 or text.count(".handle(") != 1:
        raise RuntimeError("api/%s.blood registered more than the guarded route" % name)
    if after[tests_file].count('http.TestReq.post("%s")' % path.replace("{id}", member)) < 3:
        raise RuntimeError("the generated tests do not address " + path)


def route(root, module, name, path, passed, declared):
    after = apply(root, ("route", module, name), ["api/{0}.blood".format(module), tests_file],
                  passed, "route {0}/{1}".format(module, name))
    text = after["api/{0}.blood".format(module)]
    contract = re.compile(r'\.post\("%s"\)\s*\n\s*\.require\((\w+)\)\s*\n\s*\.limit_body\(4096\)\s*\n'
                          r'\s*(?:%s)?\.handle\(%s\)'
                          % (re.escape("/{id}/" + name),
                             r'\.contract\([^\n]*\)\s*\n\s*', re.escape(name)))
    found = contract.search(text)
    if not found:
        raise RuntimeError("the contract steps do not precede .handle(%s):\n%s" % (name, text))
    if (".contract(" in found.group(0)) != declared:
        raise RuntimeError("route %s does not match the workspace contract lane" % name)
    if not found.group(1):
        raise RuntimeError("route %s registered without a membership check" % name)
    if text.count("priv struct %sDraft" % name.capitalize()) != 1 or text.count("pub fn routes(") != 1:
        raise RuntimeError("api/%s.blood duplicated its registration for %s" % (module, name))
    if after[tests_file].count('http.TestReq.post("%s")' % path.replace("{id}", member)) < 3:
        raise RuntimeError("the generated tests do not address " + path)


def clone(root, source, module, check):
    """Copy a generated feature into a new namespace, as an application author would."""
    text = (root / "api" / (source + ".blood")).read_text()
    text = (text.replace("namespace api." + source, "namespace api." + module)
            .replace(source.capitalize() + "Draft", check.capitalize() + "Draft")
            .replace("owns_" + source, "owns_" + check).replace("validate_" + source,
                                                                "validate_" + check))
    (root / "api" / (module + ".blood")).write_text(text)


def cases(root):
    passed = []
    if run([sys.executable, "-B", new, root]).returncode != 0:
        raise RuntimeError("new.py produced no workspace")
    compile_workspace(root, "baseline", passed)
    declared = ".contract(" in (root / routes_file).read_text()
    passed.append("workspace uses the %s lane" % ("declared contract" if declared else "validator only"))

    feature(root, "invoices", "/projects/invoices/{id}", passed, declared)
    route(root, "projects", "archive", "/projects/{id}/archive", passed, declared)
    route(root, "invoices", "dispatch", "/projects/invoices/{id}/dispatch", passed, declared)

    rejected(root, ("feature", "invoices"), r"already exists", "duplicate feature", passed)
    rejected(root, ("route", "projects", "archive"), r"already declared", "handler reuse", passed)
    rejected(root, ("route", "invoices", "create"), r"already declared", "handler reuse in mount", passed)
    rejected(root, ("route", "accounts", "audit"), r"no api/accounts\.blood", "unknown feature", passed)
    for bad in ("Invoice", "a", "fn", "priv", "9lives", "guard-x", "x" * 40, "routes", "member"):
        rejected(root, ("feature", bad), r"must be|collides", "name " + bad, passed)

    clone(root, "invoices", "loose", "loose")
    rejected(root, ("route", "loose", "audit"), r"not mounted", "unmounted route", passed)
    (root / routes_file).write_text((root / routes_file).read_text().replace(
        '.scope("/invoices", api.invoices.routes)',
        '.scope("/invoices", api.invoices.routes)\n        .scope("/loose", api.loose.routes)'))
    compile_workspace(root, "hand mounted feature", passed)
    clone(root, "loose", "copies", "copies")
    (root / routes_file).write_text((root / routes_file).read_text().replace(
        '.scope("/loose", api.loose.routes)',
        '.scope("/loose", api.loose.routes)\n        .scope("/vault", api.copies.routes)'))
    rejected(root, ("feature", "vault"), r"already registered", "claimed prefix", passed)

    original = (root / routes_file).read_text()
    (root / routes_file).write_text(original
                                    .replace('    bloodline.guard("/projects", guard)',
                                             '    let root = bloodline.guard("/projects", guard)\n    root')
                                    .replace('.handle(preview)', '.handle(\n                preview)'))
    rejected(root, ("route", "projects", "ledger"), r"dotted chain", "split chain route", passed)
    rejected(root, ("feature", "budget"), r"dotted chain", "split chain feature", passed)
    (root / routes_file).write_text(original)

    (root / tests_file).write_text(
        (root / tests_file).read_text() +
        '\ntest "audit in projects denies anonymous callers" {\n'
        '    provide { bloodline.Unconfigured, Live(site(deny)) } {\n'
        '        assert http.call_req(http.TestReq.get("/health")).body_text()? == "ready"\n    }\n}\n')
    rejected(root, ("route", "projects", "audit"), r"already has a test named", "duplicate title", passed)
    (root / tests_file).write_text((root / tests_file).read_text().replace(
        'test "audit in projects denies anonymous callers"', 'test "health stays ready"'))

    feature(root, "notes", "/projects/notes/{id}", passed, declared)
    rejected(root, ("route", "notes", "create"), r"already declared", "handler in new module", passed)
    route(root, "notes", "dispatch", "/projects/notes/{id}/dispatch", passed, declared)
    return passed


def main():
    if shutil.which("blood") is None:
        raise SystemExit("add_test.py needs the blood toolchain on PATH")
    outer = Path(tempfile.mkdtemp(prefix="bloodline-add-"))
    root = outer / "starter"
    try:
        passed = cases(root)
    except BaseException as fault:
        print("workspace kept for inspection at", root, file=sys.stderr)
        raise SystemExit("add_test.py failed: {0}".format(fault))
    if "--keep" in sys.argv[1:]:
        print("workspace kept at", root)
    else:
        shutil.rmtree(outer, ignore_errors=True)
    for label in passed:
        print("passed " + label)
    print("add.py registered guarded routes and refused every conflict in a temporary workspace")


if __name__ == "__main__":
    main()
