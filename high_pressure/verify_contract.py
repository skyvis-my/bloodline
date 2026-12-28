"""Compare the generated route inventory, OpenAPI and policy without a server.

Every gate raises explicitly instead of asserting, so the profile check still
refuses a drifted project under `python -O` and `PYTHONOPTIMIZE=1`. Exit 0 means
the generated surface agrees with the reviewed fixtures, 1 means a contract
mismatch and 2 means a reviewed input could not be read.
"""
import json
import re
import sys
from pathlib import Path

POLICY_SCHEMA = "bloodline-policy/1"
CRITICAL_MIGRATIONS = ("01_commands.sql", "02_delivery.sql", "03_capabilities.sql", "04_enforcement.sql")
HTTP_METHODS = ("connect", "delete", "get", "head", "options", "patch", "post", "put", "query", "trace")
TEXT = "text/plain"
JSON = "application/json"
RESULT = "Command result"
UNCERTAIN = "Unavailable or uncertain. Check status with the original key."
STATE_INPUT = {"type": "object", "required": ["archived"], "additionalProperties": False,
               "properties": {"archived": {"type": "boolean"}}}
CRITICAL_OPERATIONS = {
    "archiveProject": {"permission": "project.archive", "operation": "project.archive"},
    "commandStatus": {"permission": "project.receipt.read", "operation": "project.archive"},
    "setProjectState": {"permission": "project.state.write", "operation": "project.state",
                        "max-body": 256, "input": STATE_INPUT},
    "projectStateStatus": {"permission": "project.state.read", "operation": "project.state"},
}
COMMAND_PARAMETERS = (("path", "id", 128), ("header", "Idempotency-Key", 128), ("header", "If-Match", 21))
_SQL_NOISE = re.compile(r"'(?:''|[^'])*'|--[^\n]*|/\*.*?\*/", re.S)
_SQL_NAME = re.compile(r"\d\d_[a-z0-9_]+\.sql")
_PROCEDURAL = re.compile(
    r"(?:create|alter)\s+(?:or\s+replace\s+)?(?:function|procedure|aggregate|trigger"
    r"|event\s+trigger|rule|extension|text\s+search)|\blanguage\s+(?:sql|plpgsql|c|perl"
    r"|python\w*)|\$\w*\$|\bdo\b\s*(?:\$|;)|^\s*\\", re.I | re.M)
_NON_FORWARD = re.compile(r"\bdrop\b|\btruncate\b|\bdelete\s+from\b|\bupdate\s+\w", re.I)


def body(schema, description):
    return {"description": description, "content": {TEXT: {"schema": schema}}}


def refusal(description):
    return {"description": description}


def command_error(description, label):
    schema = {"type": "object", "const": {"error": label}}
    return {"description": description, "content": {JSON: {"schema": schema}}}


def labels_schema(*labels):
    return ({"type": "string", "enum": list(labels)} if len(labels) > 1
            else {"type": "string", "const": labels[0]})


def outcome(description, *labels):
    """A projected result carries only its bounded labels, never a raw body."""
    return body(labels_schema(*labels), description)


def projected(description, result):
    """A bounded result field travels as JSON instead of a bare text label."""
    return {"description": description,
            "content": {JSON: {"schema": {"type": "object", "required": ["result"],
                                          "additionalProperties": False,
                                          "properties": {"result": result}}}}}


RESPONSES = {
    "health": {"200": body({"type": "string", "const": "ready"}, "Process is serving")},
    "getProject": {
        "200": body({"type": "string"}, "Project title"),
        "403": refusal("Denied"),
        "404": refusal("Project missing"),
        "500": refusal("Internal error"),
        "503": refusal("Database unavailable"),
    },
    "archiveProject": {
        "200": outcome(RESULT, "applied", "replayed"),
        "403": command_error("Denied", "denied"),
        "409": outcome(RESULT, "conflict"),
        "412": outcome(RESULT, "stale"),
        "413": command_error("Body not permitted", "too_large"),
        "422": command_error("Invalid request", "invalid"),
        "429": outcome(RESULT, "rate_limited"),
        "500": command_error("Internal error", "internal"),
        "503": outcome(UNCERTAIN, "outcome_unknown", "unavailable"),
    },
    "commandStatus": {
        "200": outcome(RESULT, "confirmed"),
        "403": command_error("Denied", "denied"),
        "409": outcome(RESULT, "conflict"),
        "413": command_error("Body not permitted", "too_large"),
        "422": command_error("Invalid request", "invalid"),
        "429": outcome(RESULT, "rate_limited"),
        "500": command_error("Internal error", "internal"),
        "503": outcome(UNCERTAIN, "outcome_unknown", "unavailable"),
    },
    "setProjectState": {
        "200": projected(RESULT, labels_schema("applied", "replayed")),
        "403": command_error("Denied", "denied"),
        "409": outcome(RESULT, "conflict"),
        "412": outcome(RESULT, "stale"),
        "413": command_error("Body not permitted", "too_large"),
        "422": command_error("Invalid request", "invalid"),
        "429": outcome(RESULT, "rate_limited"),
        "500": command_error("Internal error", "internal"),
        "503": outcome(UNCERTAIN, "outcome_unknown", "unavailable"),
    },
    "projectStateStatus": {
        "200": projected(RESULT, labels_schema("confirmed")),
        "403": command_error("Denied", "denied"),
        "409": outcome(RESULT, "conflict"),
        "413": command_error("Body not permitted", "too_large"),
        "422": command_error("Invalid request", "invalid"),
        "429": outcome(RESULT, "rate_limited"),
        "500": command_error("Internal error", "internal"),
        "503": outcome(UNCERTAIN, "outcome_unknown", "unavailable"),
    },
}


class Problem(Exception):
    """The generated project disagrees with a reviewed fixture."""


class Usage(Exception):
    """A reviewed input is missing or unreadable, so nothing was compared."""


def fail(detail):
    raise Problem(detail)


def check(condition, detail):
    if not condition:
        raise Problem(detail)


def field(node, name, where):
    check(isinstance(node, dict), f"{where} is a JSON {type(node).__name__}, not an object")
    check(name in node, f"{where} has no '{name}'")
    return node[name]


def unique(pairs):
    result = {}
    for key, value in pairs:
        check(key not in result, f"duplicate key {key}")
        result[key] = value
    return result


def read(path, label):
    try:
        return path.read_text()
    except OSError as problem:
        raise Usage(f"cannot read {label}: {problem.strerror or problem}") from problem


def load(name):
    """Parse a reviewed document, rejecting duplicate keys at every depth."""
    try:
        return json.loads(read(Path(name), name), object_pairs_hook=unique)
    except ValueError as problem:
        raise Usage(f"{name} is not valid JSON: {problem}") from problem


def verify_critical_migrations(shipped=Path("sql")):
    """Exactly four reviewed, forward-only, routine-free Critical migrations in order."""
    shipped = Path(shipped)
    names = sorted(p.name for p in shipped.glob("*.sql"))
    check(names == sorted(CRITICAL_MIGRATIONS), f"Critical ships {names}, not {list(CRITICAL_MIGRATIONS)}")
    templates = Path(__file__).resolve().parent / "critical"
    for position, name in enumerate(CRITICAL_MIGRATIONS, start=1):
        check(_SQL_NAME.fullmatch(name) and name.startswith(f"{position:02d}_"),
              f"{name} is not migration {position:02d} in NN_snake_case.sql order")
        template = templates / name
        check(template.exists(), f"{name} has no reviewed template under high_pressure/critical")
        reviewed, generated = read(template, f"template {name}"), read(shipped / name, f"shipped {name}")
        check(reviewed == generated, f"{name} drifted from new.sh")
        body = _SQL_NOISE.sub(" ", generated)
        if name == "04_enforcement.sql":
            normalized = " ".join(body.lower().split())
            for table in ("receipts", "audit", "outbox"):
                check(f"alter table hp.{table} add column semantic text not null default" in normalized,
                      f"{table} lacks semantic evidence")
            check("enabled boolean not null default false" in normalized, "grant must default to disabled")
        check(body.strip(), f"{name} declares nothing outside comments")
        for probe, label in ((_PROCEDURAL, "procedural SQL"), (_NON_FORWARD, "non-forward statement")):
            hit = probe.search(body)
            if hit:
                fail(f"{name} contains {label}: {hit.group(0).strip()!r}")


def openapi_operations(document):
    paths = field(document, "paths", "OpenAPI document")
    check(isinstance(paths, dict), f"OpenAPI paths is a JSON {type(paths).__name__}, not an object")
    operations = {}
    for path, item in paths.items():
        check(isinstance(item, dict), f"OpenAPI path {path} is a JSON {type(item).__name__}, not an object")
        for method, operation in item.items():
            check(method in HTTP_METHODS, f"OpenAPI {path} declares '{method}', not a lowercase HTTP method")
            where = f"OpenAPI {method.upper()} {path}"
            check(isinstance(operation, dict), f"{where} is a JSON {type(operation).__name__}, not an object")
            check((method.upper(), path) not in operations, f"duplicate OpenAPI operation {where}")
            operations[method.upper(), path] = operation
    return operations


def route_inventory(text):
    inventory = {}
    for line in text.splitlines():
        parts = line.split()
        check(len(parts) >= 4, f"routes.txt line is not 'METHOD PATH OWNER ACCESS ...': {line!r}")
        method, path, owner, access = parts[:4]
        check((method, path) not in inventory, f"duplicate route {method} {path}")
        inventory[method, path] = (owner, access)
    return inventory


def policy_decisions(report):
    check(field(report, "schema", "policy report") == POLICY_SCHEMA,
          f"policy report is {field(report, 'schema', 'policy report')!r}, not {POLICY_SCHEMA!r}")
    check(field(report, "findings", "policy report") == [], "policy findings must be empty")
    check(field(report, "ok", "policy report") is True, "the policy gate reported findings")
    rows = field(report, "operations", "policy report")
    check(isinstance(rows, list), f"policy operations is a JSON {type(rows).__name__}, not an array")
    decisions = {}
    for row in rows:
        method = field(row, "method", "policy operation")
        path = field(row, "path", "policy operation")
        status = field(row, "status", "policy operation")
        check(isinstance(method, str) and isinstance(path, str), "invalid policy route")
        check(field(row, "guarded", "policy operation") is (status == "guarded"),
              f"inconsistent guard for {method} {path}")
        check(field(row, "reviewed", "policy operation") is (status == "reviewed-public"),
              f"inconsistent public review for {method} {path}")
        check((method, path) not in decisions, f"duplicate policy route {method} {path}")
        decisions[method, path] = status
    return decisions


def compare_parameters(where, parameters):
    check(isinstance(parameters, list), f"{where} parameters is a JSON {type(parameters).__name__}, not an array")
    binding = [(field(p, "in", f"{where} parameter"), field(p, "name", f"{where} parameter")) for p in parameters]
    reviewed = [(position, name) for position, name, _ in COMMAND_PARAMETERS]
    check(binding == reviewed, f"{where} binds {binding}, not {reviewed}")
    for parameter, (position, name, limit) in zip(parameters, COMMAND_PARAMETERS):
        check(field(parameter, "required", f"{where} {name}") is True, f"{where} {position} {name} is optional")
        schema = field(parameter, "schema", f"{where} {name}")
        expected = {"type": "string", "maxLength": limit}
        if name == "If-Match":
            expected["pattern"] = '^"[1-9][0-9]{0,18}"$'
        else:
            expected.update(pattern="^[A-Za-z0-9._-]+$", minLength=1)
        check(schema == expected, f"{where} {name} validation differs from the reviewed contract")


def compare_request_body(where, declared, reviewed):
    """An accepted payload is one required JSON media type over a strict reviewed schema."""
    check(isinstance(declared, dict), f"{where} requestBody is a JSON {type(declared).__name__}, not an object")
    check(field(declared, "required", f"{where} requestBody") is True, f"{where} accepts an absent body")
    content = field(declared, "content", f"{where} requestBody")
    check(isinstance(content, dict), f"{where} body content is a JSON {type(content).__name__}, not an object")
    check(list(content) == [JSON], f"{where} accepts {sorted(content)}, not {[JSON]}")
    media = field(content, JSON, f"{where} requestBody")
    check(field(media, "schema", f"{where} {JSON}") == reviewed,
          f"{where} body schema differs from the reviewed contract")


def compare_responses(name, actual):
    expected = RESPONSES[name]
    check(isinstance(actual, dict), f"{name} responses is a JSON {type(actual).__name__}, not an object")
    check(set(actual) == set(expected), f"{name} declares responses {sorted(actual)}, not the reviewed {sorted(expected)}")
    drift = [code for code in sorted(expected) if actual[code] != expected[code]]
    check(not drift, f"{name} response bodies differ from the reviewed contract for {drift}")


def compare_operation(route, name, operations, inventory, decisions):
    where = f"{route[0]} {route[1]}"
    operation = operations[route]
    guarded = name != "health"
    access = "guarded" if guarded else "public"
    verdict = access if guarded else "reviewed-public"
    check(field(operation, "operationId", where) == name, f"{where} is operation {operation['operationId']!r}")
    check(field(operation, "x-bloodline-guarded", where) is guarded, f"{where} is not marked {access}")
    check(inventory[route] == (field(operation, "x-bloodline-owner", where), access),
          f"{where} inventory says {inventory[route]}, not {(operation['x-bloodline-owner'], access)}")
    check(decisions[route] == verdict, f"{where} policy says {decisions[route]}, not {verdict}")
    compare_responses(name, field(operation, "responses", where))
    reviewed = CRITICAL_OPERATIONS.get(name)
    if reviewed is None:
        return
    limit = reviewed.get("max-body", 0)
    if limit == 0:
        check("requestBody" not in operation, f"{where} declares a request body")
        check(field(operation, "x-bloodline-max-body", where) == 0, f"{where} accepts a body")
    else:
        check(field(operation, "x-bloodline-max-body", where) == limit,
              f"{where} accepts {operation['x-bloodline-max-body']!r} bytes, not {limit}")
        compare_request_body(where, field(operation, "requestBody", where), reviewed["input"])
    check(field(operation, "x-critical-permission", where) == reviewed["permission"],
          f"{where} is granted {operation['x-critical-permission']!r}, not {reviewed['permission']!r}")
    check(field(operation, "x-critical-operation", where) == reviewed["operation"],
          f"{where} is bound to {operation['x-critical-operation']!r}, not {reviewed['operation']!r}")
    compare_parameters(where, field(operation, "parameters", where))


def main(argv):
    if len(argv) != 1 or not argv[0]:
        raise Usage("usage: verify_contract.py high-pressure|borm|critical")
    profile = argv[0]
    if profile not in ("critical", "high-pressure", "borm"):
        raise Usage(f"unknown profile {profile}")
    expected = {("GET", "/health"): "health"}
    if profile == "critical":
        verify_critical_migrations()
        RESPONSES["health"]["503"] = outcome("Probe capacity exhausted", "unavailable")
        check(not Path("roles.sql").exists(), "Critical ships roles.sql")
        expected[("GET", "/projects/{id}/status")] = "commandStatus"
        expected[("POST", "/projects/{id}/archive")] = "archiveProject"
        expected[("POST", "/projects/{id}/state")] = "setProjectState"
        expected[("GET", "/projects/{id}/state/status")] = "projectStateStatus"
    else:
        expected[("GET", "/projects/{id}")] = "getProject"
    names = set(expected.values())
    check(names <= set(RESPONSES), f"no reviewed response contract for {sorted(names - set(RESPONSES))}")
    if profile == "critical":
        check(names - {"health"} == set(CRITICAL_OPERATIONS),
              f"reviewed grants cover {sorted(CRITICAL_OPERATIONS)}, not {sorted(names - {'health'})}")
    operations = openapi_operations(load("openapi.json"))
    inventory = route_inventory(read(Path("routes.txt"), "routes.txt"))
    decisions = policy_decisions(load("policy.json"))
    for label, routes in (("OpenAPI", operations), ("inventory", inventory), ("policy", decisions)):
        check(routes.keys() == expected.keys(), f"{label} routes {sorted(routes)}, not {sorted(expected)}")
    for route, name in expected.items():
        compare_operation(route, name, operations, inventory, decisions)
    print(f"{profile} route inventory, OpenAPI, policy and response contracts agree")


if __name__ == "__main__":
    try:
        main(sys.argv[1:])
    except Problem as problem:
        print(f"contract mismatch: {problem}", file=sys.stderr)
        sys.exit(1)
    except Usage as problem:
        print(f"cannot verify: {problem}", file=sys.stderr)
        sys.exit(2)
    sys.exit(0)
