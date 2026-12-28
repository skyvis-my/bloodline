#!/bin/sh
set -eu
src=$(dirname "$0")
root=${BORM_ROOT:-$HOME/Projects/bloodflow}
rev=$(cat "$src/borm.rev")
target=$1
shift
git -C "$root" archive --format=tar "$rev" -- "$@" >"$target/borm.tar"
tar -xf "$target/borm.tar" -C "$target"
rm "$target/borm.tar"
