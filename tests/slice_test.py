"""Verify skills/bloodline/scripts/slice.py against a throwaway starter workspace.

Run: python3 -B tests/slice_test.py [--keep]

Every accepted step is compiled and run with the real toolchain, so a missing `blood` binary is a
failure rather than a silent skip. The checks that matter for a generated slice are structural and
behavioural at once: the flat api/<stem>_*.blood layout must all declare one namespace, the mount
must reuse the projects guard, the manifest must describe what was really written, and the four
generated lanes (denial, foreign tenant, invalid body, success) must pass against the registration.
A refusal must leave every workspace file byte-identical, and an accepted step may only touch the
files it claims.
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

here = Path(__file__).resolve().parents[1]
slice_py = here / "skills/bloodline/scripts/slice.py"
projects_file = "api/projects.blood"
mount = "/finance/invoices"
stem = "finance_invoices"
parts = ("rules", "handler", "contract", "routes", "tests")
slice_files = ["api/{0}_{1}.blood".format(stem, part) for part in parts]
manifest = ".bloodline/slices/finance/invoices.json"
base_path = "/projects" + mount + "/{id}"
approve_path = base_path + "/approve"
lanes = ("denies anonymous callers", "rejects a foreign tenant", "rejects invalid bodies",
         "accepts the owned record")


def run(command, cwd=None):
    return subprocess.run([str(part) for part in command], cwd=cwd, capture_output=True, text=True)


def output(done):
    return done.stdout + done.stderr


def workspace_slice(root, *arguments):
    return run([sys.executable, "-B", slice_py, "--root", root] + list(arguments), cwd=root)


def snapshot(root):
    """Everything slice.py could touch, keyed by path relative to the workspace."""
    found = {}
    for pattern in ("api/*.blood", ".bloodline/slices/**/*.json"):
        for path in sorted(root.glob(pattern)):
            found[path.relative_to(root).as_posix()] = path.read_text(encoding="utf-8")
    return found


def compile_workspace(root, label, passed, only=None):
    commands = [["blood", "pkg", "fetch"]] if label == "baseline" else []
    commands += [["blood", "test", "-k", only]] if only else \
        [["blood", "test"], ["blood", "check"], ["blood", "lint"]]
    for command in commands:
        done = run(command, cwd=root)
        text = output(done)
        if done.returncode != 0:
            raise RuntimeError("{0}: blood {1} failed\n{2}".format(label, command[1], text))
        if command[1] != "test":
            continue
        counts = re.search(r"picked=(\d+).*?failed=(\d+)", text)
        if not counts or counts.group(2) != "0":
            raise RuntimeError("{0}: blood test reported a failure\n{1}".format(label, text))
        if only and counts.group(1) == "0":
            raise RuntimeError("{0}: no test matched {1!r}".format(label, only))
        passed.append("{0}: blood test picked={1}".format(label, counts.group(1)))


def kept(old, text):
    """Sources are only ever appended to, so every original line must survive in order. The
    manifest is regenerated from the record instead, and manifest_fields checks its content."""
    wanted = [line for line in old.splitlines() if line.strip()]
    at = 0
    for line in text.splitlines():
        if at < len(wanted) and line == wanted[at]:
            at += 1
    return at == len(wanted)


def apply(root, arguments, changed, passed, label):
    """Run one accepted step and require that only the named paths moved."""
    before = snapshot(root)
    done = workspace_slice(root, *arguments)
    if done.returncode != 0:
        raise RuntimeError("{0} was rejected: {1}".format(label, output(done)))
    after = snapshot(root)
    moved = {name for name in set(before) | set(after) if before.get(name) != after.get(name)}
    if moved != set(changed):
        raise RuntimeError("{0} changed {1}, expected {2}".format(label, sorted(moved), sorted(changed)))
    for name, text in after.items():
        if name in before and name.endswith(".blood") and not kept(before[name], text):
            raise RuntimeError("{0} lost existing lines in {1}".format(label, name))
    return after


def rejected(root, arguments, pattern, label, passed):
    """A refusal must explain itself and leave every workspace file untouched."""
    before = snapshot(root)
    done = workspace_slice(root, *arguments)
    if done.returncode == 0:
        raise RuntimeError(label + " was accepted: " + output(done))
    if not re.search(pattern, output(done)):
        raise RuntimeError("{0} said: {1}".format(label, output(done)))
    if snapshot(root) != before:
        raise RuntimeError(label + " changed the workspace")
    passed.append(label + " refused")


def record(root):
    return json.loads((root / manifest).read_text(encoding="utf-8"))


def slice_text(root):
    return "".join((root / relative).read_text() for relative in slice_files)


def test_block(text, title):
    """The body of one generated test, so each lane can be checked on its own."""
    marker = 'test "%s"' % title
    if text.count(marker) != 1:
        raise RuntimeError("expected exactly one test named %r, found %d"
                           % (title, text.count(marker)))
    start = text.index(marker)
    following = text.find("\ntest ", start + 1)
    return text[start:len(text) if following < 0 else following]


def manifest_fields(root, commands, routes, passed):
    """The manifest must be the only description another tool needs."""
    data = record(root)
    if set(data) != {"slice", "files", "commands", "routes", "test_filter"}:
        raise RuntimeError("the manifest carries unexpected fields: %s" % sorted(data))
    if data["slice"] != "finance/invoices" or data["commands"] != list(commands):
        raise RuntimeError("the manifest records the wrong slice or commands: %s" % data)
    if data["files"] != slice_files:
        raise RuntimeError("the manifest files are not the flat slice layout: %s" % data["files"])
    if data["test_filter"] != "finance invoices":
        raise RuntimeError("the test filter is not the slice label: %r" % data["test_filter"])
    if data["routes"] != [{"method": "POST", "path": path} for path in routes]:
        raise RuntimeError("the manifest routes are wrong: %s" % data["routes"])
    for relative in data["files"]:
        if relative.startswith("/") or ".." in Path(relative).parts:
            raise RuntimeError("manifest paths must stay relative to the workspace: " + relative)
        if not (root / relative).is_file():
            raise RuntimeError("the manifest lists %s, which was not written" % relative)
    passed.append("manifest describes the slice it wrote")


def namespace_layout(root, passed):
    """Flat files, one namespace, and only routes() exported."""
    for relative in slice_files:
        text = (root / relative).read_text()
        if text.count("namespace api." + stem) != 1 or text.count("namespace ") != 1:
            raise RuntimeError(relative + " must declare `namespace api.%s` exactly once" % stem)
    joined = slice_text(root)
    if "public_group" in joined or "bloodline.guard" in joined:
        raise RuntimeError("a slice must inherit the projects guard, not open its own or go public")
    if joined.count("pub fn routes(") != 1:
        raise RuntimeError("the slice must export exactly one routes()")
    if "api.projects.routes" not in joined:
        raise RuntimeError("the slice tests never build the real application")
    for need in ("priv struct FinanceInvoicesDraft", "priv fn validate_" + stem + "(",
                 "priv fn owns_" + stem + "(", "priv fn create(", "priv fn text_contract("):
        if joined.count(need) != 1:
            raise RuntimeError("missing colocated item " + need)
    passed.append("slice files share one namespace and colocate rules, handler, contract and routes")


def mounted(root, passed):
    """The scope joins projects.routes and inherits its verified context."""
    text = (root / projects_file).read_text()
    chain = text.split("pub fn routes(", 1)[1].split("\n}", 1)[0]
    step = '.scope("%s", api.%s.routes)' % (mount, stem)
    if chain.count(step) != 1 or not chain.rstrip().endswith(step):
        raise RuntimeError("the scope must appear exactly once at the end of projects routes():\n"
                           + chain)
    if "bloodline.guard(" not in chain:
        raise RuntimeError("the projects guard was removed")
    passed.append("slice mounted with .scope() under the projects guard")


def inventory(root, expected, label, passed):
    """The registered table, not the source text, decides whether a slice joined the application."""
    done = run(["blood", "run", "api.inventory"], cwd=root)
    if done.returncode != 0:
        raise RuntimeError("{0}: api.inventory failed\n{1}".format(label, output(done)))
    for method, path in expected:
        line = "{0} {1} projects guarded".format(method, path)
        if line not in done.stdout:
            raise RuntimeError("{0}: the router never registered {1}\n{2}".format(label, line,
                                                                                   done.stdout))
    passed.append("{0}: {1} routes registered and guarded".format(label, len(expected)))


def lanes_present(root, label, path, passed):
    """Four lanes, each addressing the owned and the foreign resource with the right verdicts."""
    text = slice_text(root)
    owned = path.replace("{id}", "7")
    foreign = path.replace("{id}", "8")
    payload = '{"note":"paid"}'
    for ending in lanes:
        test_block(text, "%s %s" % (label, ending))
    denial = test_block(text, "%s %s" % (label, lanes[0]))
    tenant = test_block(text, "%s %s" % (label, lanes[1]))
    invalid = test_block(text, "%s %s" % (label, lanes[2]))
    success = test_block(text, "%s %s" % (label, lanes[3]))
    if "site(anonymous)" not in denial or denial.count("403") < 1:
        raise RuntimeError("the denial lane does not build the application with a denying guard")
    if 'assert hidden.header("Cache-Control") == .Some("no-store")' not in denial \
            or 'assert hidden.header("X-Content-Type-Options") == .Some("nosniff")' not in denial:
        raise RuntimeError("the denial lane does not check the protective response headers")
    if 'http.TestReq.post("%s")' % foreign not in tenant or "site(tenant)" not in tenant:
        raise RuntimeError("the tenant lane never addresses a foreign resource")
    if 'http.TestReq.post("%s")' % owned not in tenant:
        raise RuntimeError("the tenant lane never proves the owned resource still succeeds")
    if invalid.count("422") < 3 or '"{"' not in invalid or '"   "' not in invalid \
            or "extra" not in invalid:
        raise RuntimeError("the invalid lane must reject a malformed body, a blank field and a "
                           "property outside the contract")
    if "assert ok.status == 200" not in success or "ok.body_text()" not in success:
        raise RuntimeError("the success lane does not assert the accepted payload")
    if payload not in tenant and payload not in success:
        raise RuntimeError("the generated lanes never post a valid payload")
    passed.append("%s: denial, foreign tenant, invalid and success lanes generated" % label)


def generated_slice(root, passed):
    apply(root, ("slice", "finance/invoices"), slice_files + [projects_file, manifest],
          passed, "slice finance/invoices")
    manifest_fields(root, [], [base_path], passed)
    namespace_layout(root, passed)
    mounted(root, passed)
    lanes_present(root, "finance invoices", base_path, passed)
    compile_workspace(root, "slice", passed, only="finance invoices")
    inventory(root, [("POST", base_path)], "slice", passed)


def generated_command(root, passed):
    before_projects = (root / projects_file).read_text()
    apply(root, ("command", "finance/invoices", "approve"), slice_files + [manifest],
          passed, "command finance/invoices approve")
    if (root / projects_file).read_text() != before_projects:
        raise RuntimeError("a slice command must not touch the projects mount")
    manifest_fields(root, ["approve"], [base_path, approve_path], passed)
    joined = slice_text(root)
    if joined.count('.post("/{id}/approve")') != 1 or joined.count("priv fn approve(") != 1:
        raise RuntimeError("the command route or handler was duplicated")
    for need in ("priv struct ApproveDraft", "priv fn validate_approve(", "priv fn approve_contract("):
        if joined.count(need) != 1:
            raise RuntimeError("missing colocated command item " + need)
    chain = (root / ("api/%s_routes.blood" % stem)).read_text().split("pub fn routes(", 1)[1]
    if chain.find(".handle(create)") > chain.find('.post("/{id}/approve")'):
        raise RuntimeError("the command must extend the chain after the slice route completes")
    if not re.search(r'\.post\("/\{id\}/approve"\)\s*\n\s*\.require\(owns_%s\)\s*\n'
                     r'\s*\.limit_body\(4096\)\s*\n\s*\.contract\(approve_contract\(\)\)\s*\n'
                     r'\s*\.handle\(approve\)' % stem, chain):
        raise RuntimeError("the command route is not guarded, capped, contracted and handled:\n" + chain)
    lanes_present(root, "finance invoices approve", approve_path, passed)
    compile_workspace(root, "command", passed, only="finance invoices")
    inventory(root, [("POST", base_path), ("POST", approve_path)], "command", passed)


def name_conflicts(root, passed):
    rejected(root, ("slice", "finance/invoices"), r"already exists", "duplicate slice", passed)
    rejected(root, ("slice", "finance_invoices"), r"already exists", "flat prefix alias", passed)
    rejected(root, ("command", "finance/invoices", "approve"), r"already lists the command",
             "duplicate command", passed)
    rejected(root, ("command", "finance/invoices", "create"), r"already declared",
             "command reuses the handler", passed)
    rejected(root, ("command", "finance/invoices", "text_contract"), r"already declared",
             "command reuses the contract builder", passed)
    rejected(root, ("command", "finance/invoices", "finance_invoices"), r"already declared",
             "command reuses the slice record type", passed)
    rejected(root, ("command", "finance/payments", "settle"), r"is missing",
             "command without a slice", passed)
    for bad in ("Approve", "a", "fn", "priv", "9lives", "guard-x", "x" * 40, "routes", "command"):
        rejected(root, ("command", "finance/invoices", bad), r"must be|collides",
                 "command name " + bad, passed)
    for bad in ("Finance", "a", "fn", "9x", "x/y/z/w", "guard", "slices", "routes", "", "finance//",
                "../escape"):
        rejected(root, ("slice", bad), r"must be|collides|segments", "slice id " + repr(bad), passed)
    passed.append("slice ids, command names, declared items and titles validated before writing")


def path_conflicts(root, passed):
    """A hand-written claim on the same mount, or an ambiguous mount, is refused."""
    original = (root / projects_file).read_text()
    (root / projects_file).write_text(original.replace(
        '.scope("%s", api.%s.routes)' % (mount, stem), '.scope("/elsewhere", api.gone.routes)'))
    rejected(root, ("command", "finance/invoices", "void"), r"no `namespace api\.gone",
             "slice whose mount points at a missing namespace", passed)
    (root / projects_file).write_text(original.replace(
        '.scope("%s", api.%s.routes)' % (mount, stem),
        '.scope("%s", api.%s.routes)\n        .scope("/again", api.%s.routes)' % (mount, stem, stem)))
    rejected(root, ("command", "finance/invoices", "void"), r"mounted more than once",
             "slice mounted twice", passed)
    (root / projects_file).write_text(original)

    # An application author's own scope, written by hand at the prefix a new slice would take.
    (root / "api" / "claims.blood").write_text(
        "namespace api.claims\n\n"
        "priv fn keep(req: http.Request, ctx: api.projects.Member) -> "
        "Result<http.Response, bloodline.Fault> {\n    .Ok(http.Response.text(200, \"kept\"))\n}\n\n"
        "pub fn routes(scope: bloodline.Feature<api.projects.Member>) -> "
        "bloodline.Feature<api.projects.Member> {\n    scope.clone()\n"
        "        .post(\"/{id}\")\n        .handle(keep)\n}\n")
    (root / projects_file).write_text(original.replace(
        "        .handle(preview)", '        .handle(preview)\n        .scope("/finance/claims", '
        'api.claims.routes)'))
    rejected(root, ("slice", "finance/claims"), r'already opens a scope at "/finance/claims"',
             "slice taking a hand-written prefix", passed)
    (root / "api" / "claims.blood").unlink()
    (root / projects_file).write_text(original)

    (root / projects_file).write_text(original.replace(
        "    bloodline.guard(\"/projects\", guard)",
        "    let root = bloodline.guard(\"/projects\", guard)\n    root"))
    rejected(root, ("slice", "ops/claims"), r"dotted chain", "split chain projects", passed)
    (root / projects_file).write_text(original)


def second_slice(root, passed):
    apply(root, ("slice", "ops/alerts"),
          ["api/ops_alerts_rules.blood", "api/ops_alerts_handler.blood",
           "api/ops_alerts_contract.blood", "api/ops_alerts_routes.blood",
           "api/ops_alerts_tests.blood", projects_file, ".bloodline/slices/ops/alerts.json"],
          passed, "slice ops/alerts")
    data = json.loads((root / ".bloodline/slices/ops/alerts.json").read_text())
    if data["test_filter"] != "ops alerts" or data["routes"][0]["path"] != "/projects/ops/alerts/{id}":
        raise RuntimeError("the second slice recorded itself wrongly: %s" % data)
    compile_workspace(root, "second slice", passed, only="ops alerts")
    inventory(root, [("POST", base_path), ("POST", approve_path),
                     ("POST", "/projects/ops/alerts/{id}")], "second slice", passed)
    apply(root, ("command", "ops/alerts", "approve"),
          ["api/ops_alerts_rules.blood", "api/ops_alerts_handler.blood",
           "api/ops_alerts_contract.blood", "api/ops_alerts_routes.blood",
           "api/ops_alerts_tests.blood", ".bloodline/slices/ops/alerts.json"],
          passed, "command ops/alerts approve")
    other = json.loads((root / ".bloodline/slices/ops/alerts.json").read_text())
    if other["commands"] != ["approve"] or other["test_filter"] != "ops alerts":
        raise RuntimeError("the second slice recorded the command wrongly: %s" % other)
    if (root / "api/finance_invoices_routes.blood").read_text().count(".post(") != 2:
        raise RuntimeError("the second slice edited the first slice's routes")
    compile_workspace(root, "shared command name", passed, only="ops alerts")
    inventory(root, [("POST", base_path), ("POST", approve_path),
                     ("POST", "/projects/ops/alerts/{id}"),
                     ("POST", "/projects/ops/alerts/{id}/approve")], "shared command name", passed)
    passed.append("two slices coexist behind one projects guard with the same command name")


def damaged_slice(root, passed):
    """A slice that no longer compiles as a generated lane is refused instead of extended."""
    routes = "api/%s_routes.blood" % stem
    original = (root / routes).read_text()
    (root / routes).write_text(original.replace("    scope.clone()", "    projects_root()"))
    rejected(root, ("command", "finance/invoices", "close"), r"inherited scope",
             "slice that drops the inherited scope", passed)
    (root / routes).write_text(re.sub(r"^\s*\.require\(\w+\)\n", "", original, flags=re.M))
    rejected(root, ("command", "finance/invoices", "close"), r"no tenant rule",
             "slice without a tenant rule", passed)
    (root / routes).write_text(original)
    tests = "api/%s_tests.blood" % stem
    original = (root / tests).read_text()
    (root / tests).write_text("\n".join(line for line in original.splitlines()
                                        if not line.startswith("priv fn site")))
    rejected(root, ("command", "finance/invoices", "close"), r"priv fn site",
             "slice tests without a wiring lane", passed)
    (root / tests).write_text(original)
    data = record(root)
    del data["routes"]
    (root / manifest).write_text(json.dumps(data, indent=2) + "\n")
    rejected(root, ("command", "finance/invoices", "close"), r"has no 'routes' field",
             "manifest without routes", passed)
    data["routes"] = [{"method": "POST", "path": base_path}, {"method": "POST", "path": approve_path}]
    (root / manifest).write_text(json.dumps(data, indent=2) + "\n")
    (root / manifest).write_text("{\n")
    rejected(root, ("command", "finance/invoices", "close"), r"not readable JSON",
             "manifest that is not JSON", passed)
    (root / manifest).write_text(json.dumps(data, indent=2) + "\n")
    compile_workspace(root, "repaired slice", passed, only="finance invoices")


def not_a_workspace(root, passed):
    outer = Path(tempfile.mkdtemp(prefix="bloodline-slice-bare-"))
    try:
        (outer / "api").mkdir()
        done = workspace_slice(outer, "slice", "finance/invoices")
        if done.returncode == 0 or "not a generated starter workspace" not in output(done):
            raise RuntimeError("an empty directory was accepted: " + output(done))
        passed.append("a directory that is not a starter refused")
        for name, text in (("workspace.blood", 'Workspace { members: ["api"] }\n'),
                           ("api/package.blood", 'Package { name: "api" }\n'),
                           ("api/main.blood", "namespace api\n"),
                           ("api/projects.blood", "namespace api.projects\n")):
            (outer / name).write_text(text)
        done = workspace_slice(outer, "slice", "finance/invoices")
        if done.returncode == 0 or "pub struct Member" not in output(done):
            raise RuntimeError("a projects namespace without a member was accepted: " + output(done))
        passed.append("a workspace without the projects member refused")
    finally:
        shutil.rmtree(outer, ignore_errors=True)


def build_workspace(root):
    """Test the generator and framework from the same working tree."""
    starter = here / "skills/bloodline/scripts/new.py"
    done = run([sys.executable, "-B", starter, "--source", here, root])
    if done.returncode:
        raise RuntimeError("new.py failed\n" + output(done))


def cases(root):
    passed = []
    build_workspace(root)
    compile_workspace(root, "baseline", passed)
    generated_slice(root, passed)
    generated_command(root, passed)
    name_conflicts(root, passed)
    path_conflicts(root, passed)
    second_slice(root, passed)
    damaged_slice(root, passed)
    not_a_workspace(root, passed)
    compile_workspace(root, "final", passed)
    return passed


def main():
    if shutil.which("blood") is None:
        raise SystemExit("slice_test.py needs the blood toolchain on PATH")
    outer = Path(tempfile.mkdtemp(prefix="bloodline-slice-"))
    root = outer / "starter"
    try:
        passed = cases(root)
    except BaseException as fault:
        print("workspace kept for inspection at", root, file=sys.stderr)
        raise SystemExit("slice_test.py failed: {0}".format(fault))
    if "--keep" in sys.argv[1:]:
        print("workspace kept at", root)
    else:
        shutil.rmtree(outer, ignore_errors=True)
    for label in passed:
        print("passed " + label)
    print("slice.py generated guarded slices and command routes and refused every conflict "
          "in a temporary workspace")


if __name__ == "__main__":
    main()
