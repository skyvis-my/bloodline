#!/bin/sh
set -eu
clang -O2 -dynamiclib workloads/db.c -lsqlite3 -o "$B/libbenchdb.dylib"
cp workloads/db.c database.blood extra.blood "$B/src/sample/"
cd "$B/src"
if ! grep -q 'ffi:' sample/package.blood; then
    sed -i '' '/name: "sample"/a\
    ffi: Ffi { symbols: ["increment"], common: Link { c_sources: ["db.c"], libs: ["sqlite3"] } }
' sample/package.blood
fi
blood build --release sample.extra.main -o ../extra
blood build --release sample.database.main -o ../database
