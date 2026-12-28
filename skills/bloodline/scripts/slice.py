"""Generate a guarded Bloodline slice, or one more command route inside an existing slice.

    python3 slice.py --root DIR slice finance/invoices            # a new .scope() slice
    python3 slice.py --root DIR command finance/invoices approve  # one more protected POST route

A slice is one Blood namespace written across flat api/<stem>_*.blood files, where <stem> joins the
slice segments with underscores: api/finance_invoices_rules.blood, _handler, _contract, _routes and
_tests all declare `namespace api.finance_invoices`. The slice joins the application with
.scope("/finance/invoices", api.finance_invoices.routes) appended to the tail of the single dotted
chain api.projects.routes returns, so it inherits the existing projects guard instead of installing
a second verifier. Rules, handler, contract and routes stay next to each other in that one namespace.

The generated tests rebuild the whole application with bloodline.locked(api.projects.routes(guard))
and call it in-process, so denial, a foreign tenant, invalid bodies and success all exercise the real
registration rather than a copy of it.

.bloodline/slices/<segments>.json records what was written: slice, files, commands, routes and the
test_filter for `blood test -k`. It is written in the same transaction as the sources, so a slice
never has sources without a manifest. Slice ids, command names, mount prefixes, registered
method/path pairs, declared items and test titles are all checked first; an existing slice file is
only ever appended to, never replaced, and any refusal leaves every workspace file byte-identical.
"""
import argparse
import json
import re
import string
import sys
from pathlib import Path

IDENT = re.compile(r"^[a-z][a-z0-9_]{1,31}$")
RESERVED = set("""api as bloodline break continue derive else enum fails fn for http if import
layer let loop main match member move mut namespace needs priv projects pub provide return routes self
super struct test true false type use while slice slices guard guarded scoped scope mount mounts
feature features contract contracts rule rules handler handlers command commands route""".split())

PARTS = ("rules", "handler", "contract", "routes", "tests")
FIELDS = ("slice", "files", "commands", "routes", "test_filter")
FIELD_MAX = 100
BODY_MAX = 4096
DEFAULT_MEMBER = 7

NAMESPACE = re.compile(r"^namespace\s+([A-Za-z_][A-Za-z0-9_.]*)\s*$", re.M)
DECLARE = re.compile(r"^\s*(?:pub |priv )?(?:fn|struct|layer|enum|type)\s+(\w+)", re.M)
TEST_TITLE = re.compile(r'^\s*test\s+"([^"]*)"', re.M)
ROUTES_HEAD = re.compile(r"^pub fn routes\(", re.M)
ROUTE_STEP = re.compile(r'^\s*\.(get|post|delete)\("([^"]*)"')
HANDLE_STEP = re.compile(r"^\s*\.handle\(")
REQUIRE_STEP = re.compile(r"^\s*\.require\((\w+)\)")
GUARD_STEP = re.compile(r'bloodline\.(?:guard|guarded)\("([^"]*)"')
MOUNTED = re.compile(r'\.mount\("([^"]*)",\s*(?:api\.)?([a-z][a-z0-9_]*)\.routes\(guard\)\)')
SCOPED = re.compile(r'\.scope\("([^"]*)",\s*(?:api\.)?([a-z][a-z0-9_]*)\.routes\)')
MEMBER_TYPE = re.compile(r"pub struct Member\b")
CONTRACT_LANE = re.compile(r"pub fn Chain\.contract\b")
FIXTURE_MEMBER = re.compile(r"project_id:\s*(\d+)")
TEST_WIRING = ("priv layer Slice", "priv fn site", "priv fn anonymous", "priv fn tenant")


class Refusal(Exception):
    """A request slice.py will not carry out, raised before anything is written."""


def fail(message):
    raise Refusal(message)


def camel(name):
    return "".join(part[:1].upper() + part[1:] for part in name.split("_"))


def join_path(base, more):
    """Mirror bloodline.join_path so generated paths match what the router registers."""
    out = ""
    for part in (base, more):
        for segment in part.split("/"):
            if segment:
                out += "/" + segment
    return out or "/"


# ---------------------------------------------------------------- generated Blood sources

RULES = string.Template('''namespace api.$stem

// One rule for the whole slice: the {id} capture must name the caller's own resource.
@derive(std.Json)
priv struct $record { note: str }

priv fn $validate(draft: $record) -> Result<(), bloodline.Fault> {
    if draft.note.trim().is_empty() || draft.note.len() > $field_max {
        return .Err(.Field { field: "note" })
    }
    .Ok(())
}

priv fn $owns(req: http.Request, ctx: api.projects.Member) -> Result<(), bloodline.Fault> {
    let id = bloodline.number(req, "id")?
    if id != ctx.project_id { return .Err(.Denied) }
    .Ok(())
}
''')

COMMAND_RULES = string.Template('''
@derive(std.Json)
priv struct $record { note: str }

priv fn $validate(draft: $record) -> Result<(), bloodline.Fault> {
    if draft.note.trim().is_empty() || draft.note.len() > $field_max {
        return .Err(.Field { field: "note" })
    }
    .Ok(())
}
''')

HANDLER = string.Template('''namespace api.$stem

priv fn $handler(req: http.Request, ctx: api.projects.Member) -> Result<http.Response, bloodline.Fault> {
    let draft = bloodline.json<$record>(req, $validate)?
    .Ok(http.Response.json(200, draft))
}
''')

COMMAND_HANDLER = string.Template('''
priv fn $handler(req: http.Request, ctx: api.projects.Member) -> Result<http.Response, bloodline.Fault> {
    let draft = bloodline.json<$record>(req, $validate)?
    .Ok(http.Response.json(200, draft))
}
''')

CONTRACT = string.Template('''namespace api.$stem

priv fn $builder() -> bloodline.Contract {
    let draft = bloodline.Shape.new().text("$field", 1, $field_max)
    bloodline.Contract {
        arguments: [bloodline.argument("id", .Path).integer(1, std.u64.MAX)],
        input: .Some(draft.clone()), output: .Some(move draft),
    }
}
''')

COMMAND_CONTRACT = string.Template('''
priv fn $builder() -> bloodline.Contract {
    let draft = bloodline.Shape.new().text("$field", 1, $field_max)
    bloodline.Contract {
        arguments: [bloodline.argument("id", .Path).integer(1, std.u64.MAX)],
        input: .Some(draft.clone()), output: .Some(move draft),
    }
}
''')

ROUTES = string.Template('''namespace api.$stem

pub fn routes(scope: bloodline.Feature<api.projects.Member>) -> bloodline.Feature<api.projects.Member> {
    scope.clone()
        .post("$step")
        .require($owns)
        .limit_body($body_max)$contract_step
        .handle($handler)
}
''')

HEADERS = string.Template("namespace api.$stem\n")

TESTS = string.Template('''namespace api.$stem

// Each test rebuilds the real application, so the projects guard and the scope join run exactly as
// they do at boot. Only the identity source changes: anonymous, then a member of tenant $member.
priv layer Slice(move app: bloodline.Locked<api.projects.Member>): http.App needs { bloodline.Backend } {
    fn routes(mut b: http.RouterBuilder) fails { http.RouteConflict } { app.register(mut b)? }
    fn handle(mut req: http.Request) -> http.Response { app.handle(req) }
}

priv fn site(guard: fn(http.Request) -> Result<api.projects.Member, bloodline.Fault>) -> bloodline.Locked<api.projects.Member> {
    bloodline.locked(api.projects.routes(guard))
}

priv fn anonymous(req: http.Request) -> Result<api.projects.Member, bloodline.Fault> { .Err(.Denied) }

priv fn tenant(req: http.Request) -> Result<api.projects.Member, bloodline.Fault> {
    .Ok(api.projects.Member { project_id: $member })
}
''')

DENIAL_TEST = string.Template('''
test "$label denies anonymous callers" {
    provide { bloodline.Unconfigured, Slice(site(anonymous)) } {
        let hidden = http.call_req(http.TestReq.post("$path").body_json(r#"{"note":"private"}"#))
        assert hidden.status == 403
        assert hidden.header("Cache-Control") == .Some("no-store")
        assert hidden.header("X-Content-Type-Options") == .Some("nosniff")
        assert http.call_req(http.TestReq.get("/openapi.json")).status == 404
        assert http.call_req(http.TestReq.get("/health")).body_text()? == "ready"
    }
}
''')

TENANT_TEST = string.Template('''
test "$label rejects a foreign tenant" {
    provide { bloodline.Unconfigured, Slice(site(tenant)) } {
        let mine = r#"{"note":"paid"}"#
        assert http.call_req(http.TestReq.post("$foreign").body_json(mine)).status == 403
        assert http.call_req(http.TestReq.post("$foreign").body_json("{}")).status == 403
        assert http.call_req(http.TestReq.post("$path").body_json(mine)).status == 200
    }
}
''')

INVALID_TEST = string.Template('''
test "$label rejects invalid bodies" {
    provide { bloodline.Unconfigured, Slice(site(tenant)) } {
        assert http.call_req(http.TestReq.post("$path").body_json("{")).status == 422
        assert http.call_req(http.TestReq.post("$path").body_json(r#"{"note":"   "}"#)).status == 422
        assert http.call_req(http.TestReq.post("$path").body_json(r#"{"note":"paid","extra":true}"#)).status == 422
    }
}
''')

SUCCESS_TEST = string.Template('''
test "$label accepts the owned record" {
    provide { bloodline.Unconfigured, Slice(site(tenant)) } {
        let data = r#"{"note":"paid"}"#
        let ok = http.call_req(http.TestReq.post("$path").body_json(data))
        assert ok.status == 200
        assert ok.body_text()? == data
        assert ok.header("Cache-Control") == .Some("no-store")
        assert http.call_req(http.TestReq.get("/health")).body_text()? == "ready"
    }
}
''')

LANES = (("denies anonymous callers", DENIAL_TEST),
         ("rejects a foreign tenant", TENANT_TEST),
         ("rejects invalid bodies", INVALID_TEST),
         ("accepts the owned record", SUCCESS_TEST))


# ---------------------------------------------------------------- workspace reading

def load(root):
    """Read every api source, refusing anything that is not the generated starter."""
    for marker in ("workspace.blood", "api/package.blood", "api/main.blood", "api/projects.blood"):
        path = root / marker
        if path.is_symlink():
            fail(f"{path} is a symlink, so this is not a workspace slice.py may edit.")
        if not path.is_file():
            fail(f"{root} is not a generated starter workspace (missing {marker}). "
                 "Run new.py first or pass --root.")
    sources, groups = {}, {}
    for path in sorted((root / "api").glob("*.blood")):
        if path.is_symlink():
            fail(f"Refusing to read or edit the symlink {path}.")
        relative = path.relative_to(root).as_posix()
        text = path.read_text(encoding="utf-8")
        head = NAMESPACE.findall(text)
        if not head and relative == "api/package.blood":
            continue
        if len(head) != 1:
            fail(f"{relative} declares {len(head)} namespace lines; a slice file needs exactly one.")
        sources[relative] = text
        groups.setdefault(head[0], []).append((relative, text))
    if "api.projects" not in groups:
        fail("No `namespace api.projects` source declares the projects guard this slice must reuse.")
    if not MEMBER_TYPE.search("".join(text for _, text in groups["api.projects"])):
        fail("api.projects declares no `pub struct Member`, so a slice could not type its rules.")
    for marker in (root / ".bloodline", root / ".bloodline" / "slices"):
        if marker.is_symlink():
            fail(f"{marker} is a symlink, so slice.py will not write manifests through it.")
    return sources, groups


def module_of(namespace):
    return namespace.rsplit(".", 1)[-1]


def modules(groups):
    """Map the module name a mount or scope refers to onto its namespace."""
    found = {}
    for namespace in groups:
        key = module_of(namespace)
        if key in found:
            fail(f"{found[key]} and {namespace} both answer to module {key!r}, so a mount of "
                 f"api.{key}.routes would be ambiguous.")
        found[key] = namespace
    return found


def routes_file(groups, namespace):
    """Return the (path, text) of the one file in a namespace that declares routes()."""
    files = [(relative, text) for relative, text in groups[namespace] if ROUTES_HEAD.search(text)]
    if len(files) != 1:
        fail(f"{namespace} declares {len(files)} `pub fn routes(` blocks across its files; a slice "
             "needs exactly one, so its mount and chain are unambiguous.")
    return files[0]


def chain_lines(text, relative):
    """Return the routes() chain lines in order, head step first."""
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
        fail(f"{relative} has an unterminated routes() body.")
    body = [(index, lines[index]) for index in range(head + 1, close)
            if lines[index].strip() and not lines[index].strip().startswith("//")]
    if not body or any(not line.lstrip().startswith(".") for _, line in body[1:]):
        fail(f"{relative} returns something other than one dotted chain, so there is no safe "
             "insertion point. Register the scope or route inside routes() by hand.")
    if not any(HANDLE_STEP.match(line) for _, line in body):
        fail(f"{relative} has no .handle(...) step completing its chain.")
    return body


def prefixes(groups):
    """Join the mount prefixes that lead from projects.routes to each reachable namespace."""
    keyed = modules(groups)
    found = {}
    pending = [("projects", "", False)]
    while pending:
        key, inherited, scoped = pending.pop(0)
        namespace = keyed.get(key)
        if namespace is None:
            fail(f"api.{key}.routes is mounted, but no `namespace api.{key}` source exists.")
        if namespace in found:
            fail(f"{namespace} is mounted more than once, so its registered path is ambiguous.")
        body = "".join(text for _, text in groups[namespace])
        relative, chain_text = routes_file(groups, namespace)
        if scoped:
            head = chain_lines(chain_text, relative)[0][1].strip()
            if not re.match(r"^(?:move\s+)?\w+\.clone\(\)$", head):
                fail(f"{relative} starts its routes() chain from {head!r} instead of the inherited "
                     "scope, so it cannot be mounted with .scope().")
        own = GUARD_STEP.search(body)
        if not scoped and not own:
            fail(f"{namespace} declares no bloodline.guard or bloodline.guarded prefix, so anything "
                 "mounted under it would have no verified context.")
        found[namespace] = inherited if scoped else join_path(inherited, own.group(1))
        for pattern, inherits in ((MOUNTED, False), (SCOPED, True)):
            pending.extend((child, join_path(found[namespace], mount), inherits)
                           for mount, child in pattern.findall(body))
    return found


def registered(groups):
    """Map every reachable method and full path onto the file that owns it."""
    found = {}
    for namespace, base in prefixes(groups).items():
        for relative, text in groups[namespace]:
            for line in text.splitlines():
                step = ROUTE_STEP.match(line)
                if step:
                    key = (step.group(1), join_path(base, step.group(2)))
                    if key in found:
                        fail("{0} {1} would fail with http.RouteConflict: {2} and {3} both claim it"
                             .format(step.group(1).upper(), key[1], found[key], relative))
                    found[key] = relative
    return found


def membership(groups, namespace):
    """Reuse the slice's existing tenant rule for a new command route."""
    relative, text = routes_file(groups, namespace)
    for _, line in chain_lines(text, relative):
        found = REQUIRE_STEP.match(line)
        if found:
            return found.group(1)
    fail(f"{relative} registers no .require(...) check, so a new command would have no tenant rule. "
         "Add one inside routes() first.")


def contract_support(root, groups):
    """True when this workspace's bloodline declares route contracts."""
    library = sorted((root / "bloodline").glob("*.blood"))
    if library:
        return any(CONTRACT_LANE.search(path.read_text(encoding="utf-8", errors="replace"))
                   for path in library)
    return ".contract(" in "".join(text for _, text in groups["api.projects"])


def fixture_member(sources):
    """Agree with the identity the starter's own tests already address."""
    found = FIXTURE_MEMBER.search(sources.get("api/tests.blood", ""))
    return int(found.group(1)) if found else DEFAULT_MEMBER


# ---------------------------------------------------------------- writing

def insert_chain(text, relative, steps):
    """Append chain steps after the chain's last line, keeping its indentation."""
    body = chain_lines(text, relative)
    tail = body[-1][0]
    indent = body[-1][1][:len(body[-1][1]) - len(body[-1][1].lstrip())]
    lines = text.splitlines()
    lines[tail + 1:tail + 1] = [indent + step for step in steps]
    return "\n".join(lines) + ("\n" if text.endswith("\n") else "")


def append(text, block):
    return text.rstrip("\n") + "\n" + block


def write_all(root, targets, overwrite):
    """Apply every write, or leave the workspace exactly as it was."""
    for relative in targets:
        path = root / relative
        if path.is_symlink():
            fail(f"{path} is a symlink.")
        if path.exists() and relative not in overwrite:
            fail(f"refusing to overwrite {relative}.")
    before, created = {}, []
    try:
        for relative in targets:
            path = root / relative
            if path.is_file():
                before[path] = path.read_text(encoding="utf-8")
            else:
                created.append(path)
                if path.parent != root:
                    path.parent.mkdir(parents=True, exist_ok=True)
        for relative, text in targets.items():
            (root / relative).write_text(text, encoding="utf-8")
    except BaseException as fault:
        for path, text in before.items():
            path.write_text(text, encoding="utf-8")
        for path in created:
            path.unlink(missing_ok=True)
        if isinstance(fault, Refusal):
            raise
        fail("rolled the workspace back after {0}: {1}".format(type(fault).__name__, fault))


# ---------------------------------------------------------------- slices and commands

def parse_slice(parser, value):
    segments = value.split("/")
    if not 1 <= len(segments) <= 3:
        parser.error(f"slice id {value!r} must be 1 to 3 path segments, such as finance/invoices")
    for segment in segments:
        if not IDENT.match(segment):
            parser.error(f"slice segment {segment!r} must be 2 to 32 characters of lower case "
                         "letters, digits or underscores, starting with a letter")
        if segment in RESERVED:
            parser.error(f"slice segment {segment!r} collides with a Blood or starter name")
    return segments


def parse_name(parser, value, kind):
    if not IDENT.match(value):
        parser.error(f"{kind} name {value!r} must be 2 to 32 characters of lower case letters, "
                     "digits or underscores, starting with a letter")
    if value in RESERVED:
        parser.error(f"{kind} name {value!r} collides with a Blood or starter name")


def layout(segments):
    """Names slice.py derives from one slice id."""
    stem = "_".join(segments)
    return {"segments": segments, "stem": stem, "namespace": "api." + stem,
            "mount": "/" + "/".join(segments), "label": " ".join(segments),
            "manifest": ".bloodline/slices/" + "/".join(segments) + ".json",
            "files": {part: "api/{0}_{1}.blood".format(stem, part) for part in PARTS}}


def declared(groups, namespace):
    names, titles = set(), set()
    for _, text in groups.get(namespace, ()):
        names.update(DECLARE.findall(text))
        titles.update(TEST_TITLE.findall(text))
    return names, titles


def test_blocks(groups, label, path, member):
    """Four lanes: denial, a foreign tenant, invalid bodies and success on the owned resource."""
    owned = path.replace("{id}", str(member))
    foreign = path.replace("{id}", str(member + 1))
    taken = set()
    for members in groups.values():
        for _, text in members:
            taken.update(TEST_TITLE.findall(text))
    blocks = []
    for ending, template in LANES:
        title = label + " " + ending
        if title in taken:
            fail(f'A workspace test is already named "{title}".')
        blocks.append(template.substitute(label=label, path=owned, foreign=foreign))
    return blocks


def manifest_body(plan, routes, commands=()):
    """The five recorded fields, in the order the manifest documents them."""
    return {"slice": "/".join(plan["segments"]),
            "files": [plan["files"][part] for part in PARTS],
            "commands": list(commands),
            "routes": [{"method": method.upper(), "path": path} for method, path in routes],
            "test_filter": plan["label"]}


def read_manifest(root, plan, groups):
    """Return (record, namespace) for an already generated slice."""
    relative = plan["manifest"]
    path = root / relative
    if path.is_symlink():
        fail(f"{path} is a symlink.")
    if not path.is_file():
        fail(f"{relative} is missing, so there is no generated slice to extend. Run: "
             f"slice.py --root {root} slice {'/'.join(plan['segments'])}")
    try:
        record = json.loads(path.read_text(encoding="utf-8"))
    except ValueError as fault:
        fail(f"{relative} is not readable JSON: {fault}")
    if not isinstance(record, dict):
        fail(f"{relative} holds {type(record).__name__}, not a slice record.")
    for field in FIELDS:
        if field not in record:
            fail(f"{relative} has no {field!r} field, so slice.py cannot extend it safely.")
    if record["slice"] != "/".join(plan["segments"]):
        fail(f"{relative} describes slice {record['slice']!r}, not {'/'.join(plan['segments'])}.")
    namespace = plan["namespace"]
    if namespace not in groups:
        fail(f"{relative} claims files in {namespace}, but no api source declares that namespace.")
    members = {item for item, _ in groups[namespace]}
    for listed in record["files"]:
        if listed not in members:
            fail(f"{relative} lists {listed}, which is not a {namespace} source in this workspace.")
    if any(part not in record["files"] for part in plan["files"].values()):
        fail(f"{relative} is missing one of the slice files {sorted(plan['files'].values())}.")
    if not isinstance(record["commands"], list) or not all(isinstance(item, str)
                                                           for item in record["commands"]):
        fail(f"{relative} commands must be a list of names.")
    if not isinstance(record["routes"], list) or not all(
            isinstance(item, dict) and {"method", "path"} <= set(item) for item in record["routes"]):
        fail(f"{relative} routes must be a list of {{method, path}} objects.")
    if plan["files"]["tests"] not in members:
        fail(f"{plan['files']['tests']} is missing, so generated tests have no lane to join.")
    wiring = dict(groups[namespace])[plan["files"]["tests"]]
    for marker in TEST_WIRING:
        if marker not in wiring:
            fail(f"{plan['files']['tests']} no longer declares {marker!r}, so a generated test would "
                 "not compile. Restore the slice test wiring or extend it by hand.")
    routes_file(groups, namespace)
    return record, namespace


def make_slice(root, sources, groups, plan):
    """Write a whole slice: five sources, one projects mount, one manifest."""
    stem = plan["stem"]
    namespace = plan["namespace"]
    for relative in plan["files"].values():
        if (root / relative).exists() or (root / relative).is_symlink():
            fail(f"{relative} already exists, so slice.py would overwrite generated work.")
    if namespace in groups:
        fail(f"namespace {namespace} is already declared by other sources.")
    if (root / plan["manifest"]).exists():
        fail(f"{plan['manifest']} already records this slice.")
    for other in sorted((root / ".bloodline" / "slices").rglob("*.json")) \
            if (root / ".bloodline" / "slices").is_dir() else []:
        try:
            recorded = json.loads(other.read_text(encoding="utf-8"))
        except ValueError:
            fail(f"{other.relative_to(root).as_posix()} is not readable JSON, so slice.py cannot "
                 "check it for conflicts.")
        if not isinstance(recorded, dict):
            continue
        if set(recorded.get("files") or ()) & set(plan["files"].values()):
            fail(f"{other.relative_to(root).as_posix()} already owns one of this slice's files.")
        if recorded.get("test_filter") == plan["label"] and recorded.get("slice") != \
                "/".join(plan["segments"]):
            fail(f"{other.relative_to(root).as_posix()} already claims the test filter {plan['label']!r}.")
    projects_base = prefixes(groups)["api.projects"]
    projects_body = "".join(text for _, text in groups["api.projects"])
    guard = GUARD_STEP.search(projects_body)
    if not guard:
        fail("api.projects declares no bloodline.guard, so a slice mounted under it would be public.")
    if re.search(r'\.scope\(\s*"%s"' % re.escape(plan["mount"]), projects_body):
        fail(f'api.projects already opens a scope at "{plan["mount"]}".')
    member = fixture_member(sources)
    lane = contract_support(root, groups)
    values = {"stem": stem, "record": camel(stem) + "Draft", "validate": "validate_" + stem,
              "owns": "owns_" + stem, "handler": "create", "builder": "text_contract",
              "field": "note", "field_max": FIELD_MAX, "body_max": BODY_MAX, "member": member,
              "step": "/{id}", "mount": plan["mount"], "label": plan["label"],
              "contract_step": "\n        .contract(text_contract())" if lane else ""}
    for key in ("record", "validate", "owns", "handler", "builder"):
        if values[key] in RESERVED:
            fail(f"The slice item name {values[key]!r} collides with a Blood or starter keyword.")
    full = join_path(projects_base, values["mount"] + values["step"])
    claims = registered(groups)
    if ("post", full) in claims:
        fail(f"POST {full} is already registered by {claims[('post', full)]}.")
    blocks = test_blocks(groups, plan["label"], full, member)
    targets = {plan["files"]["rules"]: RULES.substitute(**values),
               plan["files"]["handler"]: HANDLER.substitute(**values),
               plan["files"]["contract"]: (CONTRACT.substitute(**values) if lane else
                                           HEADERS.substitute(**values)),
               plan["files"]["routes"]: ROUTES.substitute(**values),
               plan["files"]["tests"]: TESTS.substitute(**values) + "".join(blocks),
               "api/projects.blood": insert_chain(sources["api/projects.blood"],
                                                  "api/projects.blood",
                                                  ['.scope("{0}", api.{1}.routes)'
                                                   .format(plan["mount"], stem)])}
    targets[plan["manifest"]] = json.dumps(manifest_body(plan, [("post", full)]), indent=2) + "\n"
    write_all(root, targets, overwrite={"api/projects.blood"})
    return full, sorted(targets), lane


def make_command(root, sources, groups, plan, name):
    """Add one more protected POST route, its rules, handler, contract and four tests."""
    record, namespace = read_manifest(root, plan, groups)
    if name in record["commands"]:
        fail(f"{plan['manifest']} already lists the command {name!r}.")
    relative, _ = routes_file(groups, namespace)
    owns = membership(groups, namespace)
    names, _ = declared(groups, namespace)
    member = fixture_member(sources)
    values = {"stem": plan["stem"], "record": camel(name) + "Draft", "validate": "validate_" + name,
              "handler": name, "builder": name + "_contract", "field": "note",
              "field_max": FIELD_MAX, "body_max": BODY_MAX, "owns": owns, "member": member,
              "step": "/{id}/" + name, "label": plan["label"] + " " + name}
    for key in ("record", "validate", "handler", "builder"):
        if values[key] in names:
            fail(f"The {namespace} {key} name {values[key]!r} is already declared in that namespace.")
    base = prefixes(groups)[namespace]
    full = join_path(base, values["step"])
    claims = registered(groups)
    if ("post", full) in claims:
        fail(f"POST {full} is already registered by {claims[('post', full)]}.")
    blocks = test_blocks(groups, values["label"], full, member)
    lane = contract_support(root, groups)
    steps = ['.post("{0}")'.format(values["step"]), ".require({0})".format(owns),
             ".limit_body({0})".format(BODY_MAX)]
    if lane:
        steps.append(".contract({0}())".format(values["builder"]))
    steps.append(".handle({0})".format(name))
    targets = {relative: insert_chain(sources[relative], relative, steps),
               plan["files"]["rules"]: append(sources[plan["files"]["rules"]],
                                              COMMAND_RULES.substitute(**values)),
               plan["files"]["handler"]: append(sources[plan["files"]["handler"]],
                                                COMMAND_HANDLER.substitute(**values)),
               plan["files"]["tests"]: append(sources[plan["files"]["tests"]], "".join(blocks))}
    if lane:
        targets[plan["files"]["contract"]] = append(sources[plan["files"]["contract"]],
                                                    COMMAND_CONTRACT.substitute(**values))
    routes = [(item["method"], item["path"]) for item in record["routes"]] + [("post", full)]
    targets[plan["manifest"]] = json.dumps(
        manifest_body(plan, routes, list(record["commands"]) + [name]), indent=2) + "\n"
    write_all(root, targets, overwrite=set(targets))
    return full, sorted(targets), lane


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--root", type=Path, default=Path.cwd(),
                        help="generated starter workspace (default: the current directory)")
    lanes = parser.add_subparsers(dest="lane", required=True)
    new_slice = lanes.add_parser("slice", help="generate a new guarded .scope() slice")
    new_slice.add_argument("slice", help="slice path, such as finance/invoices")
    new_command = lanes.add_parser("command", help="add a guarded command route to a slice")
    new_command.add_argument("slice", help="existing slice path, such as finance/invoices")
    new_command.add_argument("name", help="command name for its path, handler and contract")
    args = parser.parse_args(argv)

    root = args.root.expanduser().resolve()
    if not root.is_dir():
        parser.error(f"{root} is not a directory")
    plan = layout(parse_slice(parser, args.slice))
    sources, groups = load(root)
    if args.lane == "slice":
        path, touched, lane = make_slice(root, sources, groups, plan)
    else:
        parse_name(parser, args.name, "command")
        path, touched, lane = make_command(root, sources, groups, plan, args.name)
    print("Registered POST {0} behind the projects guard".format(path))
    print("  contracts {0}".format("declared" if lane else "validator only"))
    for relative in touched:
        print("  wrote " + relative)
    print("Next: blood test -k {0!r} && blood check && blood lint".format(plan["label"]))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Refusal as refusal:
        print("slice.py: " + str(refusal), file=sys.stderr)
        sys.exit(1)
