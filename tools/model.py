#!/usr/bin/env python3
"""Emit Bloodline source for one flat typed POST input model, from its field list alone.

The output is one declaration read five ways: the struct, the ``bloodline.Shape``, the closed input
contract, the handler adapter and the chain step all come from the same ``--field`` list, so a route
cannot validate one document and describe another. Standard library only, no compiler run.

Usage
-----
    python3 -B tools/model.py --namespace api.users --name CreateUser \
        --field name:text:1:80 --field age:uint:1:130 > api/users.blood

Inputs
------
``--namespace``  Dotted Blood namespace the file declares, e.g. ``api.users``. ``bloodline``, ``std``
                 and ``http`` are refused, so a model never shadows the library it wires to.
``--name``       PascalCase model name, e.g. ``CreateUser``. It becomes the struct name and, in snake
                 case, the stem of every emitted function.
``--field``      ``name:type:minimum:maximum``, repeatable, at least once, emitted in order. ``flag``
                 is ``name:flag`` with no bounds. Names are snake_case and unique.

Field types
-----------
    text   str    bounded by Unicode code point count, matching minLength and maxLength
    uint   u64    whole number that cannot be negative
    int    i64    whole number that may be negative
    real   f64    any finite JSON number, bounds written as plain decimals
    flag   bool   true or false, no bounds

Output
------
One Blood 0.0.25 module on stdout, ending in a newline, byte-identical for the same arguments.

Guarantees
----------
The emitted shape is strict, so ``Shape.schema`` exports ``additionalProperties:false`` and
``Contract.input`` refuses an unlisted member before the handler runs. The chain step caps the
buffered body at the largest document the contract can describe -- six bytes per text code point,
the widest JSON escape, plus a 64-byte allowance per number -- floored at 4096 bytes. A declaration
needing more than the 65536-byte feature default is refused rather than emitted as a route that
answers 413 to its own valid input. Bounds that would void a shape (minimum above maximum, more than
64 members) are refused here instead of reaching ``Shape``.

Exit codes
----------
    0  source written to stdout
    2  the declaration was rejected; the reason is on stderr
"""

import argparse
import re
import sys

PROG = "model.py"
EXIT_OK = 0
EXIT_USAGE = 2

NAMESPACE = re.compile(r"^[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)*$")
MODEL = re.compile(r"^[A-Z][A-Za-z0-9]*$")
FIELD_NAME = re.compile(r"^[a-z][a-z0-9_]*$")
SNAKE = re.compile(r"^[a-z][a-z0-9_]*$")
INTEGER = re.compile(r"^-?[0-9]+$")
DECIMAL = re.compile(r"^-?(?:[0-9]+\.[0-9]+|[0-9]+)$")

# Ceilings bloodline/shape.blood enforces by voiding the declaration, which would leave a contract
# that accepts nothing. MAX_FIELDS is the shape ceiling; a longer model belongs in two declarations.
MAX_FIELDS = 64
MAX_NAME = 128
MODEL_MAX = 64

U64_MAX = 18446744073709551615
I64_MIN = -9223372036854775808
I64_MAX = 9223372036854775807

BODY_FLOOR = 4096
FEATURE_BODY_CAP = 65536  # Feature.max_body, which a chain step cannot raise
NUMBER_ALLOWANCE = 64
ESCAPE_FACTOR = 6  # one code point widens to six bytes when JSON escapes it

TYPES = ("text", "uint", "int", "real", "flag")
BLOOD_TYPE = {"text": "str", "uint": "u64", "int": "i64", "real": "f64", "flag": "bool"}
SHADOWED = ("bloodline", "std", "http")

# Blood keywords and primitive type names: a member may not be spelled as one.
RESERVED = set("""as break continue derive else enum fails fn for if import in layer let loop match
move mut namespace needs priv pub provide return self struct test true false type use while
bool str u8 u16 u32 u64 i8 i16 i32 i64 f32 f64 Option Result Vec Map Set""".split())


class DeclarationError(Exception):
    """The requested model cannot be emitted as written."""


def snake(name):
    """CreateUser to create_user, CreateHTTPUser to create_http_user."""
    held = re.sub(r"(?<=[a-z0-9])(?=[A-Z])", "_", name)
    held = re.sub(r"(?<=[A-Z])(?=[A-Z][a-z])", "_", held)
    return held.lower()


def whole(text, name, kind, low, high):
    if not INTEGER.match(text):
        raise DeclarationError(
            "field {0} is {1}, so {2!r} is not a whole number bound".format(name, kind, text))
    value = int(text)
    if not low <= value <= high:
        raise DeclarationError("field {0} has a {1} bound {2} outside {3}..{4}".format(
            name, kind, text, low, high))
    return value


def decimal(text, name):
    if not DECIMAL.match(text):
        raise DeclarationError(
            "field {0} has {1!r}; real bounds are plain decimals such as 0.5 or -2".format(name, text))
    return float(text)


def literal(value):
    """A f64 bound as the shortest decimal Blood reads back as the same value."""
    text = repr(float(value))
    if "e" in text or "inf" in text or "nan" in text:
        raise DeclarationError(
            "real bound {0} has no plain decimal spelling; choose a closer bound".format(text))
    return text


def parse_field(spec):
    """Read one 'name:type' or 'name:type:minimum:maximum' declaration."""
    parts = spec.split(":", 2)
    name = parts[0]
    kind = parts[1] if len(parts) > 1 else ""
    if len(parts) < 2 or not FIELD_NAME.match(name) or not SNAKE.match(kind):
        raise DeclarationError(
            "field {0!r} is not 'name:type' or 'name:type:minimum:maximum'".format(spec))
    if kind not in BLOOD_TYPE:
        raise DeclarationError("field {0} has type {1!r}; choose {2}".format(
            name, kind, " ".join(TYPES)))
    bounds = parts[2] if len(parts) == 3 else None
    if kind == "flag":
        if bounds is not None:
            raise DeclarationError("field {0} is flag, which takes no bounds".format(name))
        return {"name": name, "kind": "flag", "type": BLOOD_TYPE["flag"]}
    if bounds is None:
        raise DeclarationError("field {0} is {1}, which needs minimum:maximum".format(name, kind))
    halves = bounds.rsplit(":", 1)
    if len(halves) != 2:
        raise DeclarationError("field {0} has one bound {1!r}; {2} needs minimum:maximum".format(
            name, bounds, kind))
    low, high = halves
    if kind in ("text", "uint"):
        minimum = whole(low, name, kind, 0, U64_MAX)
        maximum = whole(high, name, kind, 0, U64_MAX)
    elif kind == "int":
        minimum = whole(low, name, kind, I64_MIN, I64_MAX)
        maximum = whole(high, name, kind, I64_MIN, I64_MAX)
    else:
        minimum, maximum = decimal(low, name), decimal(high, name)
    if minimum > maximum:
        raise DeclarationError("field {0} has minimum {1} above maximum {2}".format(
            name, minimum, maximum))
    return {"name": name, "kind": kind, "type": BLOOD_TYPE[kind],
            "minimum": minimum, "maximum": maximum}


def parse_fields(specs):
    if not specs:
        raise DeclarationError("declare at least one --field")
    if len(specs) > MAX_FIELDS:
        raise DeclarationError("one shape holds at most {0} members, got {1}".format(
            MAX_FIELDS, len(specs)))
    fields = []
    seen = set()
    for spec in specs:
        field = parse_field(spec)
        if field["name"] in seen:
            raise DeclarationError("field {0} is declared twice".format(field["name"]))
        if field["name"] in RESERVED:
            raise DeclarationError("field {0} is a reserved word".format(field["name"]))
        if len(field["name"].encode("utf-8")) > MAX_NAME:
            raise DeclarationError("field {0} exceeds {1} bytes".format(field["name"], MAX_NAME))
        seen.add(field["name"])
        fields.append(field)
    return fields


def check_namespace(namespace):
    if not NAMESPACE.match(namespace):
        raise DeclarationError(
            "namespace {0!r} is not dotted snake_case such as api.users".format(namespace))
    for stem in namespace.split("."):
        if stem in SHADOWED:
            raise DeclarationError("namespace {0!r} would shadow {1}".format(namespace, stem))
    return namespace


def check_name(name):
    if not MODEL.match(name):
        raise DeclarationError("model {0!r} is not a PascalCase name such as CreateUser".format(name))
    if len(name) > MODEL_MAX:
        raise DeclarationError("model {0!r} is longer than {1} characters".format(name, MODEL_MAX))
    stem = snake(name)
    if not SNAKE.match(stem):
        raise DeclarationError("model {0} generates no callable name {1}".format(name, stem))
    return stem


def body_bytes(fields):
    """Largest buffered body the contract can describe, so 413 never refuses valid input."""
    total = 2  # the braces
    for field in fields:
        total += 3 + len(field["name"].encode("utf-8"))  # "name":
        if field["kind"] == "text":
            total += 2 + ESCAPE_FACTOR * field["maximum"]
        elif field["kind"] == "flag":
            total += 5  # false
        else:
            total += NUMBER_ALLOWANCE
        total += 1  # separator, counted once more than a document needs
    return total


def shape_args(field):
    if field["kind"] == "flag":
        return '"{0}"'.format(field["name"])
    if field["kind"] == "real":
        return '"{0}", {1}, {2}'.format(field["name"], literal(field["minimum"]),
                                        literal(field["maximum"]))
    return '"{0}", {1}, {2}'.format(field["name"], field["minimum"], field["maximum"])


def body_cap(fields):
    cap = max(BODY_FLOOR, body_bytes(fields))
    if cap > FEATURE_BODY_CAP:
        raise DeclarationError(
            "these bounds allow a {0}-byte body, above the {1}-byte feature default; lower a maximum "
            "or raise the feature limit before registering this model".format(
                cap, FEATURE_BODY_CAP))
    return cap


def shape_lines(stem, fields):
    steps = [".{0}({1})".format(field["kind"], shape_args(field)) for field in fields]
    flat = "    bloodline.Shape.new()" + "".join(steps)
    if len(flat) <= 100:
        return [flat]
    return ["    bloodline.Shape.new()"] + ["        " + step for step in steps]


def emit(namespace, stem, name, fields, cap):
    lines = [
        "// Generated by tools/model.py from one field list. Change the declaration and regenerate.",
        "namespace " + namespace,
        "",
        "/// One flat POST body. A member this model does not name is refused before the handler runs.",
        "@derive(std.Json)",
        "priv struct {0} {{".format(name),
    ]
    for field in fields:
        lines.append("    {0}: {1},".format(field["name"], field["type"]))
    lines += [
        "}",
        "",
        "/// The one declaration: it validates the request and exports the OpenAPI request body.",
        "pub fn {0}_shape() -> bloodline.Shape {{".format(stem),
    ]
    lines += shape_lines(stem, fields)
    lines += [
        "}",
        "",
        "/// Closed contract, so the body a route accepts is the body it documents.",
        "pub fn {0}_contract() -> bloodline.Contract {{".format(stem),
        "    bloodline.Contract {{ input: .Some({0}_shape()) }}".format(stem),
        "}",
        "",
        "/// Domain rules a shape cannot state. Every bound above already holds when this runs.",
        "priv fn check_{0}(input: {1}) -> Result<(), bloodline.Fault> {{".format(stem, name),
        "    .Ok(())",
        "}",
        "",
        "/// Decode one body under the contract. Use this from a callback handler of your own.",
        "pub fn {0}_input(req: http.Request) -> Result<{1}, bloodline.Fault> {{".format(stem, name),
        "    bloodline.json<{0}>(req, check_{1})".format(name, stem),
        "}",
        "",
        "/// Business step the application owns. Replace this body, or write your own adapter.",
        "priv fn on_{0}<C>(input: {1}, ctx: C) -> Result<http.Response, bloodline.Fault> {{".format(
            stem, name),
        "    .Ok(http.Response.json(201, input))",
        "}",
        "",
        "/// Adapter that hands a chain a fn(http.Request, C) over the typed input.",
        "pub fn {0}_handler<C>(req: http.Request, ctx: C) -> Result<http.Response, bloodline.Fault> {{".format(stem),
        "    let input = {0}_input(req)?".format(stem),
        "    on_{0}(input, ctx)".format(stem),
        "}",
        "",
        "/// Chain step: body cap, input contract and OpenAPI all come from {0}_shape.".format(stem),
        "pub fn {0}_route<C>(move chain: bloodline.Chain<C>) -> bloodline.Feature<C> {{".format(stem),
        "    chain.limit_body({0}).contract({1}_contract()).handle({1}_handler)".format(cap, stem),
        "}",
    ]
    return "\n".join(lines) + "\n"


def build(namespace, name, specs):
    stem = check_name(name)
    check_namespace(namespace)
    fields = parse_fields(specs)
    return emit(namespace, stem, name, fields, body_cap(fields))


def main(argv=None):
    parser = argparse.ArgumentParser(
        prog=PROG, description="Emit Bloodline source for one flat typed POST input model.",
        epilog="Exit codes: 0 source written, 2 declaration rejected. Reads nothing but its arguments.",
        formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--namespace", required=True, help="dotted namespace, e.g. api.users")
    parser.add_argument("--name", required=True, help="PascalCase model name, e.g. CreateUser")
    parser.add_argument("--field", action="append", metavar="NAME:TYPE:MIN:MAX",
                        help="one member, repeatable; flag is NAME:flag")
    args = parser.parse_args(argv)
    try:
        source = build(args.namespace, args.name, args.field or [])
    except DeclarationError as exc:
        sys.stderr.write("{0}: {1}\n".format(PROG, exc))
        return EXIT_USAGE
    sys.stdout.write(source)
    return EXIT_OK


if __name__ == "__main__":
    raise SystemExit(main())
