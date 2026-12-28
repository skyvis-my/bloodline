#!/bin/sh
set -eu
export LC_ALL=C
entry=$1
shift
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
(cd bench/harness && blood build "$entry" --release -o "$tmp/bench") >&2
"$tmp/bench" "$@"
