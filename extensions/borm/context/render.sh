#!/bin/sh
set -eu
root=$1
dest=$2
profile=$3
src=$root/extensions/borm/context
borm=${BORM_ROOT:-}
if [ -z "$borm" ]; then
    if [ -x "$root/bin/borm-source/bin/repository" ]; then
        borm=$root/bin/borm-source
    else
        borm=$(mktemp -d /tmp/bloodline-borm.XXXXXXXX)
        trap 'rm -rf "$borm"' EXIT
        git init -q "$borm"
        git -C "$borm" fetch -q --depth=1 https://github.com/skyvis-my/borm.git refs/tags/v0.3.0
        test "$(git -C "$borm" rev-parse 'FETCH_HEAD^{commit}')" = "$(cat "$root/extensions/borm/borm.rev")" || {
            echo "Borm v0.3.0 does not match borm.rev" >&2
            exit 1
        }
        git -C "$borm" checkout -q --detach FETCH_HEAD
    fi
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
variant=ordinary
if [ "$profile" = borm-tenant ]; then
    variant=tenant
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
cp "$src/server/$variant.in" "$dest/hp/main.blood"
cp "$src/server/$variant.model" "$dest/hp/model.blood"
cp "$src/server/$variant.json" "$dest/hp/model.borm.json"
(cd "$dest" && tools/repository generate && blood pkg lock)
