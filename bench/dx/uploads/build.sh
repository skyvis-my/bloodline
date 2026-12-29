#!/bin/sh
set -eu
cd "$(dirname "$0")/../../.."
root=$PWD
mkdir -p bin
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cp bench/dx/uploads/blust/* "$tmp/"
for name in headers multipart; do
    sed 's/^namespace bloodline/namespace blustbench/' "bloodline/http/$name.blood" > "$tmp/$name.blood"
done
(cd "$tmp" && blood pkg fetch && blood build blustbench.main --release -o "$root/bin/blust-files")
sed 's/let app = site()/let app = nested_site()/;s/18491/18493/g' bench/dx/uploads/blust/main.blood > "$tmp/main.blood"
(cd "$tmp" && blood build blustbench.main --release -o "$root/bin/blust-nested")
blood build sample.files.main --release -o bin/files
blood build sample.stream_files.main --release -o bin/stream-files
blood build sample.nested.main --release -o bin/nested
./bloodline-cli new "$tmp/file-storage" --template minimal --with file-storage
cp extensions/file-storage/example/main.in "$tmp/file-storage/api/worker.blood"
output="$PWD/bin/store-files"
(cd "$tmp/file-storage" && blood build api.worker.main --release -o "$output")
