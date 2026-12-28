#!/bin/sh
set -eu
"$D" publish more -c Release -p:NuGetAudit=false -o "$B/jit"
"$D" publish more -c Release -r osx-arm64 -p:PublishAot=true -p:NuGetAudit=false -o "$B/aot"
for target in jit aot; do cp "$B/libbenchdb.dylib" "$B/$target/"; done
