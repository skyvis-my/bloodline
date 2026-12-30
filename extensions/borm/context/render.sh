#!/bin/sh
set -eu
root=$1
dest=$2
profile=$3
src=$root/extensions/borm/context
borm=${BORM_ROOT:-}
if [ -z "$borm" ]; then
    borm=$root/bin/borm-source
    if [ ! -x "$borm/bin/repository" ]; then borm=$root/borm; fi
    if [ ! -x "$borm/bin/repository" ]; then borm=$root/../borm; fi
    if [ ! -x "$borm/bin/repository" ] && command -v borm >/dev/null 2>&1; then
        borm=$(dirname "$(command -v borm)")/..
    fi
fi
if [ ! -x "$borm/bin/repository" ]; then
    echo "Run git submodule update --init borm from Bloodline or set BORM_ROOT to a checkout with bin/repository." >&2
    exit 2
fi
borm=$(CDPATH='' cd "$borm" && pwd -P)
sh "$src/bundle.sh" "$borm" "$dest"
mkdir "$dest/tools"
cp "$borm/bin/codegen" "$borm/bin/policy-sql" "$borm/bin/repository" "$dest/tools/"
mv "$dest/tools/repository" "$dest/tools/repository-cli"
cat > "$dest/tools/repository" <<'SH'
#!/bin/sh
set -eu
exec ./tools/repository-cli "$@"
SH
chmod +x "$dest/tools/repository"
printf '%s\n' "$profile" > "$dest/.bloodline-profile"
cp "$src/project.md" "$dest/README.md"
cp "$src/savepoints.in" "$dest/hp/savepoints.blood"
cp "$src/server/handler.in" "$dest/hp/handler.blood"
cp "$root/extensions/borm/starter/inventory.in" "$dest/hp/inventory.blood"
variant=$src/server/ordinary
if [ "$profile" = borm-tenant ]; then
    variant=$root/extensions/multi-tenant/tenant
    cp "$src/adapter.in" "$dest/hp/adapter.blood"
    cp "$src/jobs.in" "$dest/hp/jobs.blood"
    mkdir "$dest/isolation"
    cp "$src/isolation/run" "$dest/isolation/"
    cp "$src/isolation/tests.in" "$dest/hp/isolation_tests.blood"
    sed '/^    entry:/a\
    test_caps: [.Clock, .Env, .Fs, .Net, .Process, .Random, .Scheduler, .Stdio]
' "$dest/hp/package.blood" > "$dest/hp/package.tmp"
    mv "$dest/hp/package.tmp" "$dest/hp/package.blood"
fi
cp "$variant.in" "$dest/hp/main.blood"
cp "$variant.model" "$dest/hp/model.blood"
cp "$variant.json" "$dest/hp/model.borm.json"
# Resolve the vendored graph before the native installer supplies Bloodline.
cp -R "$root/bloodline" "$dest/bloodline"
(cd "$dest" && tools/repository generate && blood pkg lock)
rm -rf "$dest/bloodline"
