#!/bin/sh
set -eu
cd "$(dirname "$0")"
: "${B:?Set B to the absolute path of a fresh build directory}"
: "${D:?Set D to the .NET 11 executable}"
mkdir "$B/src"
archive="$B/source.tar"
git -C ../.. archive -o "$archive" 842b244d92d763271e2c8b209a661bb34dd1515a bloodline sample plain workspace.blood package.lock
tar -xf "$archive" -C "$B/src"
rm "$archive"
(
    cd "$B/src"
    blood pkg fetch
    for name in business dx logged traced; do
        blood build --release "sample.$name.main" -o "../$name"
    done
)
sh extras.sh
(cd "$B/src" && blood check && blood lint)
blood run --release build.blood -- builds
sh more.sh
