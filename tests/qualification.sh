#!/bin/sh
# Run from repository root. Output files stay in an isolated directory.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
blood pkg fetch
blood build sample.catalog.main --release -o "$tmp/catalog"
blood build sample.user_allocations.main --release -o "$tmp/alloc"
blood run sample.catalog_contract.main > "$tmp/catalog.json"
blood run tools/qualify_http.blood -- contract "$tmp/catalog.json"
blood run tools/openapi_diff.blood -- site/catalog.json "$tmp/catalog.json"
(
    cd deploy/edge
    go test -race ./...
    go vet ./...
    go build -trimpath -o "$tmp/edge" .
)
blood run tools/qualify_http.blood -- edge "$tmp/catalog" "$tmp/edge"
blood run tools/qualify_http.blood -- quotas "$tmp/catalog" "$tmp/edge"
blood run tools/qualify_http.blood -- reload "$PWD/tools/reload.blood"
blood run tools/qualify_http.blood -- "$tmp/catalog" "$tmp/alloc" "$tmp/run.jsonl"
cat "$tmp/run.jsonl"
