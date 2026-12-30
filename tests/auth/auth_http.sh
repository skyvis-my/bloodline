#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
export PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
work=$(mktemp -d /tmp/bl-login.XXXXXXXX)
cleanup() {
    if [ -f "$work/db/postmaster.pid" ]; then
        pg_ctl -D "$work/db" -m fast -w stop >/dev/null
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
cp -R bloodline workspace.blood package.lock "$work/"
cp -R extensions/auth/postgres "$work/authpg"
cp -R extensions/borm/session "$work/borm_db"
cp tests/auth/auth_http.blood "$work/authpg/smoke.blood"
rm -f "$work"/bloodline/extension_auth*.blood
mkdir "$work/bloodline/login"
for source in extensions/auth/src/*/*.blood; do
    case "$source" in *_tests.blood) continue ;; esac
    cp "$source" "$work/bloodline/login/"
done
sed 's|"bloodline_core", "examples/sample", "examples/plain"|"authpg", "borm_db"|' workspace.blood > "$work/workspace.blood"
port=${AUTH_TEST_PORT:-45964}
openssl rand -hex 24 > "$work/password"
initdb -D "$work/db" -U auth_test -A scram-sha-256 --pwfile="$work/password" --locale=C -E UTF8 >/dev/null
pg_ctl -D "$work/db" -o "-k $work -h 127.0.0.1 -p $port" -l "$work/server.log" -w start >/dev/null
export PGHOST="$work" PGPORT="$port" PGUSER=auth_test PGDATABASE=postgres
export PGPASSWORD="$(cat "$work/password")"
for migration in extensions/auth/sql/00[1-7].sql; do
    psql -Xq -v ON_ERROR_STOP=1 -f "$migration"
done
psql -Xq -v ON_ERROR_STOP=1 -c "INSERT INTO auth.accounts(id,method,identifier) VALUES ('0123456789abcdef','email','member@example.com')"
cd "$work"
blood pkg lock
AUTH_TEST_URL="postgres://auth_test:$PGPASSWORD@127.0.0.1:$port/postgres?sslmode=disable" blood run authpg.main
test "$(psql -XAt -c 'SELECT count(*), count(revoked_at) FROM auth.sessions')" = '1|1'
echo 'PostgreSQL email login, replay refusal, session read and revocation passed'
