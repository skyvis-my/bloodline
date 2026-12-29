#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp -R bloodline package.lock "$work/"
cp -R extensions/auth/postgres "$work/authpg"
cp bench/auth/anonymous.blood "$work/authpg/main.blood"
mkdir "$work/bloodline/login"
for source in extensions/auth/src/*/*.blood; do
    case "$source" in *_tests.blood) continue ;; esac
    cp "$source" "$work/bloodline/login/"
done
sed 's|"examples/sample", "examples/plain"|"authpg"|' workspace.blood > "$work/workspace.blood"
cd "$work"
blood pkg lock
blood build authpg.main --release -o "$work/anonymous"
"$work/anonymous"
