#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
root=$PWD
mkdir -p bin
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp bench/dx/uploads/blust/* "$tmp/"
for name in headers multipart; do
    sed 's/^namespace bloodline/namespace blustbench/' "bloodline/$name.blood" > "$tmp/$name.blood"
done
(cd "$tmp" && "${BLOOD25:?absolute path to Blood 0.0.25}" build blustbench.main --release -o "$root/bin/blust-files")
sed 's/let app = site()/let app = nested_site()/;s/18491/18493/g' bench/dx/uploads/blust/main.blood > "$tmp/main.blood"
(cd "$tmp" && "$BLOOD25" build blustbench.main --release -o "$root/bin/blust-nested")
blood build sample.files.main --release -o bin/files
blood build sample.stream_files.main --release -o bin/stream-files
blood build sample.nested.main --release -o bin/nested
blood build sample.store_files.main --release -o bin/store-files
