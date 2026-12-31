#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
out="$PWD/bin/http-suite"
mkdir -p "$out"
old=$(mktemp -d)
trap 'rm -rf "$old"' EXIT
# Use the first complete 0.0.28 baseline. Both releases need the same
# request schema, including the current name bound and unknown-field rule.
git archive 5e1d55ecb416e9abcd139e6a662230817b50c345 bloodline bloodline_core examples/sample examples/plain workspace.blood package.lock >"$old/baseline.tar"
tar -xf "$old/baseline.tar" -C "$old"
cp examples/sample/features/users.blood "$old/examples/sample/features/"
build_suite() {
    blood pkg fetch
    blood build sample.fixture.main --release -o "$out/$1"
    blood build sample.route_scale.main --release -o "$out/$1-routes"
}
(cd "$old" && build_suite before)
build_suite after
blood build plain.main --release -o "$out/plain"
(cd bench/elysia && bun install --frozen-lockfile)
mkdir "$old/telemetry"
cp -R bloodline bloodline_core workspace.blood package.lock "$old/telemetry/"
mkdir "$old/telemetry/examples"
cp -R examples/sample examples/plain "$old/telemetry/examples/"
cp extensions/instrumentation/*.blood "$old/telemetry/bloodline/"
cp bench/http/telemetry.blood "$old/telemetry/examples/sample/"
cd "$old/telemetry"
blood pkg fetch
blood build sample.instrument.main --release -o "$out/instrument"
