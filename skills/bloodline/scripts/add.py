"""Add a guarded feature or route to a generated Bloodline starter workspace.

    python3 add.py feature NAME           # new api/NAME.blood mounted under projects.routes
    python3 add.py route FEATURE NAME     # one more route inside an existing feature

Both forms reuse the guard that api/projects.routes already receives, keep the starter's
api.projects.Member context, declare one validated JSON body contract and append denial and
contract tests. Nothing becomes public and no existing line is rewritten: steps are appended
to the tail of the one dotted chain that routes() returns, so a new route's contract steps
stay before the .handle(...) step that completes them and the parent's .scope(...) follows
the unique .handle(preview). Conflicts in names, test titles and registered paths are refused
before anything is written.
"""
import argparse
import re
import string
import sys
from pathlib import Path

IDENT = re.compile(r"^[a-z][a-z0-9_]{1,31}$")
RESERVED = set("""api as bloodline break continue derive else enum fails fn for http if import
layer let loop main match member move mut namespace needs priv projects pub provide return routes self
super struct test true false type use while""".split())

DECLARE = re.compile(r"^\s*(?:pub |priv )?(?:fn|struct|layer|enum|type)\s+(\w+)", re.M)
TEST_TITLE = re.compile(r'^\s*test\s+"([^"]*)"', re.M)
ROUTES_HEAD = re.compile(r"^pub fn routes\(", re.M)
ROUTE_STEP = re.compile(r'^\s*\.(get|post|delete)\("([^"]*)"\)')
HANDLE_STEP = re.compile(r"^\s*\.handle\(")
REQUIRE_STEP = re.compile(r"^\s*\.require\((\w+)\)")
GUARD_STEP = re.compile(r'bloodline\.(?:guard|guarded)\("([^"]*)"')
CONTRACT_STEP = re.compile(r'^\s*\.contract\(', re.M)
TEXT_CONTRACT = re.compile(r"^pub fn text_contract\(", re.M)
MOUNTED = re.compile(r'\.mount\("([^"]*)",\s*(?:api\.)?([a-z][a-z0-9_]*)\.routes\(guard\)\)')
SCOPED = re.compile(r'\.scope\("([^"]*)",\s*(?:api\.)?([a-z][a-z0-9_]*)\.routes\)')
CONTEXT = re.compile(r"->\s*bloodline\.Feature<\s*([^>]+?)\s*>")
MEMBER_ID = re.compile(r"project_id:\s*(\d+)")

FEATURE_FILE = string.Template('''namespace api.$name

// Inherit the verified member from the enclosing projects scope.
@derive(std.Json)
priv struct $contract { note: str }

priv fn validate_$name(draft: $contract) -> Result<(), bloodline.Fault> {
    if draft.note.trim().is_empty() || draft.note.len() > $field_max {
        return .Err(.Field { field: "note" })
    }
    .Ok(())
}

priv fn owns_$name(req: http.Request, ctx: api.projects.Member) -> Result<(), bloodline.Fault> {
    let id = bloodline.number(req, "id")?
    if id != ctx.project_id { return .Err(.Denied) }
    .Ok(())
}

priv fn create(req: http.Request, ctx: api.projects.Member) -> Result<http.Response, bloodline.Fault> {
    let draft = bloodline.json<$contract>(req, validate_$name)?
    .Ok(http.Response.json(200, draft))
}

pub fn routes(scope: bloodline.Feature<api.projects.Member>) -> bloodline.Feature<api.projects.Member> {
    scope.clone()
        .post("/{id}")
        .require(owns_$name)
        .limit_body($body_max)$contract_step
        .handle(create)
}
''')

ROUTE_ITEMS = string.Template('''@derive(std.Json)
priv struct $contract { note: str }

priv fn validate_$name(draft: $contract) -> Result<(), bloodline.Fault> {
    if draft.note.trim().is_empty() || draft.note.len() > $field_max {
        return .Err(.Field { field: "note" })
    }
    .Ok(())
}

priv fn $name(req: http.Request, ctx: $context) -> Result<http.Response, bloodline.Fault> {
    let draft = bloodline.json<$contract>(req, validate_$name)?
    .Ok(http.Response.json(200, draft))
}

''')

DENIAL_TEST = string.Template('''
test "$label denies anonymous callers" {
    provide { bloodline.Unconfigured, Live(site(deny)) } {
        let hidden = http.call_req(http.TestReq.post("$path").body_json(r#"{"note":"private"}"#))
        assert hidden.status == 403
        assert hidden.header("Cache-Control") == .Some("no-store")
        assert hidden.header("X-Content-Type-Options") == .Some("nosniff")
        assert http.call_req(http.TestReq.get("/openapi.json")).status == 404
        assert http.call_req(http.TestReq.get("/health")).body_text()? == "ready"
    }
}
''')

CONTRACT_TEST = string.Template('''
test "$label checks membership before the body contract" {
    provide { bloodline.Unconfigured, Live(site(fixture)) } {
        assert http.call_req(http.TestReq.post("$foreign").body_json("{}")).status == 403
        assert http.call_req(http.TestReq.post("$path").body_json("{")).status == 422
        assert http.call_req(http.TestReq.post("$path").body_json(r#"{"note":"   "}"#)).status == 422
        let data = r#"{"note":"paid"}"#
        let ok = http.call_req(http.TestReq.post("$path").body_json(data))
        assert ok.status == 200
        assert ok.body_text()? == data
        assert ok.header("Cache-Control") == .Some("no-store")
        assert http.call_req(http.TestReq.get("/health")).body_text()? == "ready"
    }
}
''')

DECLARED_TEST = string.Template('''
test "$label rejects properties outside its declared contract" {
    provide { bloodline.Unconfigured, Live(site(fixture)) } {
        assert http.call_req(http.TestReq.post("$path").body_json(r#"{"note":"paid","extra":true}"#)).status == 422
    }
}
''')

FIELD_MAX = 100
BODY_MAX = 4096


def fail(message):
    raise SystemExit("add.py: " + message)


def capital(name):
    return name[0].upper() + name[1:]


def join_path(base, more):
    """Mirror bloodline.join_path so generated paths match what the router registers."""
    out = ""
    for part in (base, more):
        for segment in part.split("/"):
            if segment:
                out += "/" + segment
    return out or "/"


def load(root):
    """Read every api source, refusing a directory that is not the generated starter."""
    for marker in ("workspace.blood", "api/package.blood", "api/main.blood"):
        path = root / marker
        if path.is_symlink():
            fail(f"{path} is a symlink, so this is not a workspace add.py may edit.")
        if not path.is_file():
            fail(f"{root} is not a generated starter workspace (missing {marker}). "
                 "Run new.py first or pass --root.")
    files = {}
    for path in sorted((root / "api").glob("*.blood")):
        if path.is_symlink():
            fail(f"Refusing to read or edit the symlink {path}.")
        files[path.stem] = path.read_text(encoding="utf-8")
    for module in ("projects", "tests"):
        if module not in files:
            fail(f"api/{module}.blood is missing, so registration and tests have no anchor.")
    return files


def declared(*texts):
    names = set()
    for text in texts:
        names.update(DECLARE.findall(text))
        names.update(TEST_TITLE.findall(text))
    return names


def chain_lines(text, module):
    """Return the routes() chain lines in order, head step first."""
    found = ROUTES_HEAD.findall(text)
    if len(found) != 1:
        fail(f"api/{module}.blood declares {len(found)} `pub fn routes(` blocks; registration needs one.")
    lines = text.splitlines()
    head = next(index for index, line in enumerate(lines) if ROUTES_HEAD.match(line))
    depth = 0
    close = None
    for index in range(head, len(lines)):
        for char in lines[index].split("//", 1)[0]:
            if char == "{":
                depth += 1
            elif char == "}":
                depth -= 1
                if depth == 0:
                    close = index
                    break
        if close is not None:
            break
    if close is None:
        fail(f"api/{module}.blood has an unterminated routes() body.")
    body = [(index, lines[index]) for index in range(head + 1, close)
            if lines[index].strip() and not lines[index].strip().startswith("//")]
    if not body or any(not line.lstrip().startswith(".") for _, line in body[1:]):
        fail(f"api/{module}.blood returns something other than one dotted chain, so there is no safe "
             "insertion point. Register the mount or route inside routes() by hand.")
    if not any(HANDLE_STEP.match(line) for _, line in body):
        fail(f"api/{module}.blood has no .handle(...) step completing its chain.")
    return body


def prefixes(files):
    """Join the mount prefixes that lead from projects.routes to each reachable feature."""
    found = {}
    pending = [("projects", "", False)]
    while pending:
        module, inherited, scoped = pending.pop(0)
        if module in found:
            fail(f"api/{module}.blood is mounted more than once, so its registered path is ambiguous.")
        text = files.get(module)
        if text is None:
            fail(f"api/{module}.blood is mounted but missing from the workspace.")
        own = GUARD_STEP.search(text)
        if scoped and not re.search(r"^    scope\.clone\(\)\s*$", text, re.M):
            fail(f"api/{module}.blood does not return the inherited scope.")
        if not scoped and not own:
            fail(f"api/{module}.blood declares no bloodline.guard or bloodline.guarded prefix.")
        found[module] = inherited if scoped else join_path(inherited, own.group(1))
        for pattern, inherits in ((MOUNTED, False), (SCOPED, True)):
            pending.extend((child, join_path(found[module], mount), inherits)
                           for mount, child in pattern.findall(text))
    return found


def registered(files):
    """Map every reachable method and full path to the module that owns it."""
    found = {}
    for module, base in prefixes(files).items():
        for line in files[module].splitlines():
            step = ROUTE_STEP.match(line)
            if step:
                key = (step.group(1), join_path(base, step.group(2)))
                if key in found:
                    fail("Registering {0} {1} twice would fail with http.RouteConflict: api/{2}.blood "
                         "and api/{3}.blood both claim it".format(step.group(1).upper(), key[1],
                                                                  found[key], module))
                found[key] = module
    return found


def contract_step(root, files, module):
    """Return a .contract(...) step when this workspace declares route contracts."""
    library = sorted((root / "bloodline").glob("*.blood"))
    if library:
        supported = any("fn Chain.contract" in path.read_text(encoding="utf-8", errors="replace")
                        for path in library)
    else:
        supported = bool(CONTRACT_STEP.search(files.get("projects", "")))
    if not supported:
        return None
    for owner, text in files.items():
        if TEXT_CONTRACT.search(text):
            builder = "text_contract" if owner == module else "api." + owner + ".text_contract"
            return '.contract({0}("note", {1}))'.format(builder, FIELD_MAX)
    return None


def membership_check(body, module):
    for _, line in body:
        found = REQUIRE_STEP.match(line)
        if found:
            return found.group(1)
    fail(f"api/{module}.blood registers no .require(...) check, so a new route would have no "
         "membership rule. Add one inside routes() first.")


def insert_chain(text, module, steps):
    """Append chain steps after the chain's last line, keeping its indentation."""
    body = chain_lines(text, module)
    tail = body[-1][0]
    indent = body[-1][1][:len(body[-1][1]) - len(body[-1][1].lstrip())]
    lines = text.splitlines()
    lines[tail + 1:tail + 1] = [indent + step for step in steps]
    return "\n".join(lines) + ("\n" if text.endswith("\n") else "")


def insert_items(text, module, block):
    head = ROUTES_HEAD.search(text)
    if not head:
        fail(f"api/{module}.blood declares no `pub fn routes(` block to place the contract above.")
    return text[:head.start()] + block + text[head.start():]


def append_tests(text, blocks):
    return text.rstrip("\n") + "\n" + "".join(blocks)


def write_all(root, targets):
    """Apply every edit, or leave the workspace exactly as it was."""
    before = {}
    try:
        for relative, text in targets.items():
            path = root / relative
            before[path] = path.read_text(encoding="utf-8") if path.exists() else None
            path.write_text(text, encoding="utf-8")
    except BaseException as fault:
        for path, text in before.items():
            if text is None:
                path.unlink(missing_ok=True)
            else:
                path.write_text(text, encoding="utf-8")
        fail(f"rolled the workspace back after {type(fault).__name__}: {fault}")


def denial_and_contract(files, label, path, declared):
    """Reuse the starter's guard fixtures verbatim so both lanes test the real application."""
    tests = files["tests"]
    for marker in ("Live(site(deny))", "Live(site(fixture))"):
        if marker not in tests:
            fail(f"api/tests.blood no longer builds the app with {marker}, so the generated tests "
                 "cannot be wired to a guard. Extend api/tests.blood by hand.")
    found = MEMBER_ID.search(tests)
    if not found:
        fail("api/tests.blood has no `project_id: <digits>` fixture to address an owned resource.")
    member = int(found.group(1))
    owned = path.replace("{id}", str(member))
    foreign = path.replace("{id}", str(member + 1))
    titles = set(TEST_TITLE.findall(tests))
    templates = [DENIAL_TEST, CONTRACT_TEST]
    if declared:
        templates.append(DECLARED_TEST)
    blocks = []
    for template, ending in zip(templates, ("denies anonymous callers",
                                           "checks membership before the body contract",
                                           "rejects properties outside its declared contract")):
        title = label + " " + ending
        if title in titles:
            fail(f'api/tests.blood already has a test named "{title}".')
        blocks.append(template.substitute(label=label, path=owned, foreign=foreign))
    return blocks


def add_feature(root, files, name):
    if name in files:
        fail(f"api/{name}.blood already exists. Add a route to that feature instead.")
    base = join_path(join_path(prefixes(files)["projects"], "/" + name), "/{id}")
    if ("post", base) in registered(files):
        fail(f"POST {base} is already registered under another module name.")
    contract = contract_step(root, files, name)
    blocks = denial_and_contract(files, name, base, bool(contract))
    feature = FEATURE_FILE.substitute(name=name, contract=capital(name) + "Draft",
                                      field_max=FIELD_MAX, body_max=BODY_MAX,
                                      contract_step="\n        " + contract if contract else "")
    projects = insert_chain(files["projects"], "projects",
                            ['.scope("/{0}", api.{0}.routes)'.format(name)])
    write_all(root, {"api/{0}.blood".format(name): feature,
                     "api/projects.blood": projects,
                     "api/tests.blood": append_tests(files["tests"], blocks)})
    return "POST " + base, ["api/{0}.blood".format(name), "api/projects.blood", "api/tests.blood"]


def add_route(root, files, module, name):
    if module not in files:
        fail(f"There is no api/{module}.blood feature to extend.")
    body = chain_lines(files[module], module)
    check = membership_check(body, module)
    taken = declared(files[module])
    for label, value in (("handler", name), ("validator", "validate_" + name),
                         ("contract", capital(name) + "Draft")):
        if value in taken:
            fail(f"The api/{module} {label} name {value!r} is already declared in that namespace.")
    step = "/{id}/" + name
    base = prefixes(files).get(module)
    if base is None:
        fail(f"api/{module}.blood is not mounted under api.projects.routes, so its registered path is "
             "unknown. Register it inside projects.routes first.")
    full = join_path(base, step)
    if ("post", full) in registered(files):
        fail(f"POST {full} is already registered.")
    context = CONTEXT.search(files[module])
    if not context:
        fail(f"api/{module}.blood declares no bloodline.Feature<C> return type for the handler.")
    items = ROUTE_ITEMS.substitute(name=name, contract=capital(name) + "Draft",
                                   context=context.group(1), field_max=FIELD_MAX)
    edited = insert_items(files[module], module, items)
    chain = ['.post("{0}")'.format(step), ".require({0})".format(check),
             ".limit_body({0})".format(BODY_MAX)]
    contract = contract_step(root, files, module)
    if contract:
        chain.append(contract)
    chain.append(".handle({0})".format(name))
    edited = insert_chain(edited, module, chain)
    blocks = denial_and_contract(files, "{0} in {1}".format(name, module), full, bool(contract))
    write_all(root, {"api/{0}.blood".format(module): edited,
                     "api/tests.blood": append_tests(files["tests"], blocks)})
    return "POST " + full, ["api/{0}.blood".format(module), "api/tests.blood"]


def validate_name(parser, value, kind):
    if not IDENT.match(value):
        parser.error(f"{kind} name {value!r} must be 2 to 32 characters of lower case letters, "
                     "digits or underscores, starting with a letter")
    if value in RESERVED:
        parser.error(f"{kind} name {value!r} collides with a Blood or starter name")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=Path.cwd(),
                        help="generated starter workspace (default: the current directory)")
    commands = parser.add_subparsers(dest="command", required=True)
    feature = commands.add_parser("feature", help="add a guarded feature under projects.routes")
    feature.add_argument("name", help="module name, mount prefix and contract stem")
    route = commands.add_parser("route", help="add a guarded route to an existing feature")
    route.add_argument("feature", help="existing api/<feature>.blood module")
    route.add_argument("name", help="route name, used for its path, handler and contract")
    args = parser.parse_args(argv)

    root = args.root.expanduser().resolve()
    if not root.is_dir():
        parser.error(f"{root} is not a directory")
    files = load(root)
    if args.command == "feature":
        validate_name(parser, args.name, "feature")
        registered_route, touched = add_feature(root, files, args.name)
    else:
        validate_name(parser, args.name, "route")
        registered_route, touched = add_route(root, files, args.feature, args.name)
    print("Registered {0} behind the projects guard".format(registered_route))
    for relative in touched:
        print("  wrote " + relative)
    print("Next: blood test && blood check && blood lint")
    return 0


if __name__ == "__main__":
    sys.exit(main())
