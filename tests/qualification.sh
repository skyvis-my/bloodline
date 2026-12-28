#!/bin/sh
# Run from repository root. Output files stay in an isolated directory.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
blood pkg fetch
blood build sample.catalog.main --release -o "$tmp/catalog"
blood build sample.user_allocations.main --release -o "$tmp/alloc"
blood run sample.catalog_contract.main > "$tmp/catalog.json"
python3 tests/catalog_contract.py < "$tmp/catalog.json"
python3 tools/openapi_diff.py site/catalog.json "$tmp/catalog.json"
(
    cd deploy/edge
    go test -race ./...
    go vet ./...
    go build -trimpath -o "$tmp/edge" .
)
python3 tests/edge.py "$tmp/catalog" "$tmp/edge"
python3 tests/quotas.py "$tmp/catalog" "$tmp/edge"
python3 tests/reload.py
python3 tools/qualify_http.py "$tmp/catalog" "$tmp/alloc" "$tmp/run.jsonl"
cat "$tmp/run.jsonl"
