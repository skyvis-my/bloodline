#!/bin/sh
# Exercise a feature after moving private declarations across source files.
set -eu
cd "$(dirname "$0")/.."
cli=$PWD/bloodline-cli
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"$cli" new "$tmp/shop"
cd "$tmp/shop"
"$cli" make feature orders
"$cli" make controller orders
"$cli" make validator orders.create
"$cli" make policy orders
"$cli" add route orders archive
dir=api/features/orders
for part in routes controller validator policy orders_tests; do test -s "$dir/$part.blood"; done
cp "$dir/controller.blood" "$tmp/controller"
if "$cli" make controller orders; then exit 1; fi
if "$cli" add route orders create; then exit 1; fi
cmp "$tmp/controller" "$dir/controller.blood"
"$cli" test orders
blood check
blood lint
"$cli" routes | grep -F '/projects/orders/{id}/archive'
