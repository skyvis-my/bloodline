#!/bin/sh
# Exercise the CLI, generated sources, manifests and server inventory together.
set -eu
cd "$(dirname "$0")/.."
cli="$PWD/bloodline-cli"
verify="$PWD/tests/slice_cli.blood"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$cli" new "$tmp/app"
cd "$tmp/app"
"$cli" add slice finance/invoices
"$cli" add command finance/invoices approve
"$cli" inspect finance/invoices > "$tmp/named.json"
"$cli" inspect > "$tmp/all.json"
"$cli" routes finance/invoices > "$tmp/table"
blood pkg fetch
"$cli" test finance/invoices
"$cli" openapi > "$tmp/spec.json"
blood run "$verify" -- "$tmp"
