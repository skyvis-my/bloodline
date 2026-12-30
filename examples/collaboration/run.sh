#!/bin/sh
set -eu
example=$(CDPATH='' cd "$(dirname "$0")" && pwd)
repo=$(CDPATH='' cd "$example/../.." && pwd)
mode=${1:-serve}
[ "$#" -eq 0 ] || shift
case "$mode" in
    serve|test|build) ;;
    *) echo "Usage: $0 [serve | test | build OUTPUT]" >&2; exit 2 ;;
esac
if [ "$mode" = build ]; then
    [ "$#" -eq 1 ] || { echo 'An output path is required.' >&2; exit 2; }
    case "$1" in /*) output=$1 ;; *) output=$PWD/$1 ;; esac
elif [ "$#" -ne 0 ]; then
    echo "Usage: $0 [serve | test | build OUTPUT]" >&2
    exit 2
fi

tmp=$(mktemp -d)
server=
cleanup() {
    if [ -n "$server" ]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    rm -rf "$tmp"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
mkdir "$tmp/bloodline" "$tmp/collaboration"
cp -R "$repo/bloodline/." "$tmp/bloodline/"
cp "$repo/package.lock" "$tmp/"
cp "$example/workspace.blood.in" "$tmp/workspace.blood"
cp "$example/"*.blood "$tmp/collaboration/"
cd "$tmp"
case "$mode" in
    test) blood test collaboration ;;
    build) blood build collaboration.main -o "$output" ;;
    serve)
        blood build collaboration.main -o "$tmp/server"
        "$tmp/server" &
        server=$!
        wait "$server"
        ;;
esac
