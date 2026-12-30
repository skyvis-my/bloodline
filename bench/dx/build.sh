#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
mkdir -p bin
blood pkg fetch
for target in dx logged sampled traced buffered queued quick; do
    blood build "sample.$target.main" --release -o "bin/$target"
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/examples"
cp -R examples/sample examples/plain "$tmp/examples/"
cp -R bloodline bloodline_core workspace.blood package.lock "$tmp/"
sh bench/dx/bench.sh setters-source "$tmp/bloodline/main.blood"
dest="$PWD/bin/setters"
(cd "$tmp" && blood build sample.dx.main --release -o "$dest")
