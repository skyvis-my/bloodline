#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out="$PWD/bin/http-suite"
mkdir -p "$out"
old=$(mktemp -d)
trap 'rm -rf "$old"' EXIT
git -C "$(git rev-parse --show-toplevel)" archive 352f4ab bloodline sample plain workspace.blood package.lock >"$old/baseline.tar"
tar -xf "$old/baseline.tar" -C "$old"
cp sample/route_scale.blood "$old/sample/"
build_suite() {
    blood pkg fetch
    blood build sample.fixture.main --release -o "$out/$1"
    blood build sample.route_scale.main --release -o "$out/$1-routes"
}
(cd "$old" && build_suite before)
# Pin all application handlers, including the JSON and guarded paths.
mkdir "$old/current"
cp -R bloodline "$old/sample" "$old/plain" workspace.blood package.lock "$old/current/"
(cd "$old/current" && build_suite after && blood build plain.main --release -o "$out/plain")
(cd bench/elysia && bun install --frozen-lockfile)
# An isolated checkout keeps optional instrumentation out of the core.
mkdir "$old/telemetry"
cp -R bloodline "$old/sample" "$old/plain" workspace.blood package.lock "$old/telemetry/"
cp addons/observability/*.blood "$old/telemetry/bloodline/"
cp bench/http/telemetry.blood "$old/telemetry/sample/"
cd "$old/telemetry"
blood pkg fetch
blood build sample.instrument.main --release -o "$out/instrument"
