"""Check reviewed public paths, bindings and JSON schemas independent of exporter metadata."""

import json
import sys
from pathlib import Path


def contract(doc):
    result = {}
    for path, methods in doc["paths"].items():
        for name, operation in methods.items():
            result[name + " " + path] = {
                key: operation.get(key)
                for key in (
                    "x-bloodline-guarded",
                    "x-bloodline-max-body",
                    "parameters",
                    "requestBody",
                    "responses",
                )
            }
    return result


baseline = contract(json.loads(Path("site/catalog.json").read_text()))
candidate = contract(json.load(sys.stdin))
if baseline != candidate:
    for key in sorted(set(baseline) | set(candidate)):
        if baseline.get(key) != candidate.get(key):
            print("Review changed operation", key, file=sys.stderr)
    raise SystemExit(
        "Regenerate site/catalog.json only after reviewing the wire contract"
    )
print("Catalog contract matches", len(candidate), "reviewed operations")
