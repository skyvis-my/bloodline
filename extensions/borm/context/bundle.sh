#!/bin/sh
# Bundle the Borm packages used by the PostgreSQL tenant starter.
set -eu

if [ "$#" -ne 2 ]; then
    echo "usage: bundle.sh BORM_ROOT DEST" >&2
    exit 2
fi
borm_root=$1
dest=$2

mkdir "$dest/vendor"
members=
for package_dir in \
    features/typed-queries/borm \
    features/typed-queries/select \
    features/typed-queries/expressions \
    features/run-transactions/transactions \
    features/write-records/mutations \
    features/define-schema/schema \
    features/load-relations/relations \
    shared/sql-adapter \
    shared/codecs
do
    package_name=${package_dir##*/}
    cp -R "$borm_root/$package_dir" "$dest/vendor/"
    package="$dest/vendor/$package_name"
    members="$members, \"vendor/$package_name\""

    # Upstream test dependencies include engines absent from this starter.
    find "$package" -type f -name '*_tests.blood' -exec rm -f {} +
    manifest="$package/package.blood"
    awk '
        /^[[:space:]]*test_deps:/ { test_deps = $0 !~ /\]/; next }
        test_deps { if ($0 ~ /^[[:space:]]*\]/) test_deps = 0; next }
        /^[[:space:]]*test_caps:/ { next }
        { print }
    ' "$manifest" > "$manifest.tmp"
    mv "$manifest.tmp" "$manifest"
done

# Leave the package names and capability grants intact when switching to local
# workspace members.
for manifest in "$dest/hp/package.blood" "$dest/runtime/package.blood"; do
    sed -E 's|, source: \.Git \{ url: "https://github.com/skyvis-my/borm\.git", [^}]*\}||g' \
        "$manifest" > "$manifest.tmp"
    if grep -q '\.Git' "$manifest.tmp"; then
        echo "unexpected Git dependency in $manifest" >&2
        exit 1
    fi
    mv "$manifest.tmp" "$manifest"
done

manifest="$dest/hp/package.blood"
sed '/^[[:space:]]*deps: \[/a\
        Dep { name: "borm.sql_driver", caps: [.Clock] }
' "$manifest" > "$manifest.tmp"
mv "$manifest.tmp" "$manifest"

workspace="$dest/workspace.blood"
sed "/^[[:space:]]*members: /s|]|$members]|" "$workspace" > "$workspace.tmp"
mv "$workspace.tmp" "$workspace"
