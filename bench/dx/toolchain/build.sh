#!/bin/sh
# Build an isolated Apple Silicon toolchain with a matching sealed std-store.
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)
out=${1:?usage: sh build.sh NEW_DIRECTORY}
[ "$(uname -sm)" = "Darwin arm64" ] || { echo 'Requires Darwin arm64' >&2; exit 2; }
mkdir "$out"
cd "$out"
out=$PWD
git clone --depth 1 --branch v0.0.25 https://github.com/anomalyco/blood.git src
cd src
test "$(git rev-parse HEAD)" = 427981f4d5a53da52eaa1f70b75170bd23c2de46
git apply "$here/blood-0.0.25.patch"
blood load --stage-only .
blood build --release blood.drive.main -o "$out/blood"
mkdir "$out/std-store"
BLOOD_STD_STORE=0 "$out/blood" build --std-store "$out/std-store"
cd "$out"
mkdir -p probe/api
cd probe
printf '%s\n' 'Workspace { members: ["api"] }' >workspace.blood
printf '%s\n' 'Package { name: "api", version: "0.1.0", entry: "api.main" }' >api/package.blood
cp "$here/crc.blood" api/main.blood
BLOOD_STD_STORE="$out/std-store" BLOOD_DEV_BACKEND=arm64 BLOOD_DEV_STATS="$PWD/stats" \
    "$out/blood" build --dev --no-fallback api.main -o crc
grep '^backend=arm64 ' stats
codesign --verify --strict crc
./crc
