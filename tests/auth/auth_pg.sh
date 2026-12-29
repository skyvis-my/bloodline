#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
root=$PWD
sql_dir=${AUTH_SQL_DIR:-$root/extensions/auth/sql}
contract=${AUTH_CONTRACT_SQL:-$root/tests/auth/auth_contract.sql}
reviewed='001 002 003 004 005 006 007'
first_four='001 002 003 004'
fail_at=005
export PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
for tool in initdb pg_ctl psql; do
    command -v "$tool" >/dev/null || {
        printf 'PostgreSQL tool %s is missing; set PG_BIN to its bindir\n' "$tool" >&2
        exit 1
    }
done

work=$(mktemp -d /tmp/authpg.XXXXXXXX)
cluster="$work/db"
dbname=postgres
cleanup() {
    if [ -f "$cluster/postmaster.pid" ]; then
        pg_ctl -D "$cluster" -m fast -w stop >/dev/null 2>&1 || true
    fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

db() { psql -XqAt -v ON_ERROR_STOP=1 -d "$dbname" "$@"; }
admin() { psql -XqAt -v ON_ERROR_STOP=1 -d postgres "$@"; }

expect() {
    label=$1
    want=$2
    got=$3
    if [ "$want" != "$got" ]; then
        printf '%s\n  expected: %s\n  actual:   %s\n' "$label" "$want" "$got" >&2
        exit 1
    fi
    printf '%s\n' "$label"
}

no_grants() {
    db <<'SQL'
SELECT count(*) FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname NOT IN ('pg_catalog', 'pg_toast', 'information_schema', 'auth_runner', 'public')
  AND c.relacl IS NOT NULL
SQL
}

owned_schemas() {
    db <<'SQL'
SELECT count(*) FROM pg_namespace
WHERE nspname NOT IN ('pg_catalog', 'pg_toast', 'information_schema', 'public', 'auth_runner')
  AND nspname !~ '^pg_'
SQL
}

public_objects() {
    db <<'SQL'
SELECT count(*) FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind IN ('r', 'p', 't', 'v', 'm', 'S')
SQL
}

catalog_lines() {
    db <<'SQL'
SELECT line
FROM (
    SELECT n.nspname || '|' || c.relname || '|' || c.relkind::text AS line
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname NOT IN ('pg_catalog', 'pg_toast', 'information_schema', 'auth_runner', 'public')
      AND c.relkind IN ('r', 'p', 't', 'v', 'm', 'i', 'S')
    UNION ALL
    SELECT n.nspname || '|' || c.relname || '|col|' || a.attname || '|'
        || format_type(a.atttypid, a.atttypmod) || '|' || a.attnotnull::text || '|'
        || coalesce(pg_get_expr(d.adbin, d.adrelid), '')
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    LEFT JOIN pg_attrdef d ON d.adrelid = a.attrelid AND d.adnum = a.attnum
    WHERE a.attnum > 0 AND NOT a.attisdropped
      AND n.nspname NOT IN ('pg_catalog', 'pg_toast', 'information_schema', 'auth_runner', 'public')
      AND c.relkind IN ('r', 'p', 't', 'v', 'm')
    UNION ALL
    SELECT n.nspname || '|con|' || con.conname || '|' || pg_get_constraintdef(con.oid)
    FROM pg_constraint con
    JOIN pg_namespace n ON n.oid = con.connamespace
    WHERE n.nspname NOT IN ('pg_catalog', 'pg_toast', 'information_schema', 'auth_runner', 'public')
) objects
ORDER BY line
SQL
}

schema_snapshot() {
    catalog_lines >"$1"
}

expect_schema() {
    label=$1
    if cmp -s "$2" "$3"; then
        printf '%s\n' "$label"
    else
        printf '%s\n' "$label" >&2
        diff -u "$2" "$3" >&2
        exit 1
    fi
}

pick() {
    dir=$1
    version=$2
    set -- "$dir/$version"*.sql
    if [ "$#" -gt 1 ]; then
        printf 'more than one migration for reviewed version %s in %s\n' "$version" "$dir" >&2
        exit 1
    fi
    if [ ! -e "$1" ]; then
        printf 'missing reviewed migration %s.sql in %s\n' "$version" "${dir#"$root"/}" >&2
        exit 1
    fi
    path=$1
    name=${1##*/}
}

check_reviewed_range() {
    dir=$1
    found=0
    for file in "$dir"/*.sql; do
        [ -e "$file" ] || break
        found=1
        base=${file##*/}
        version=${base%%[!0-9]*}
        case " $reviewed " in *" $version "*) continue ;; esac
        printf 'unreviewed migration %s: only %s are reviewed, extend the range explicitly\n' "$base" "$reviewed" >&2
        exit 1
    done
    if [ "$found" = 0 ]; then
        printf 'no auth migrations found in %s\n' "${dir#"$root"/}" >&2
        exit 1
    fi
    for version in $reviewed; do
        pick "$dir" "$version"
    done
    printf 'Reviewed range %s resolves to one file each in %s\n' "$reviewed" "${dir#"$root"/}"
}

check_reviewed_range "$sql_dir"

password=$(openssl rand -hex 24)
printf '%s\n' "$password" >"$work/password"
initdb -D "$cluster" -U auth_test -A scram-sha-256 --pwfile="$work/password" --locale=C -E UTF8 >/dev/null
mkdir "$work/sock"
cat >>"$cluster/postgresql.conf" <<CONF
listen_addresses = ''
unix_socket_directories = '$work/sock'
max_connections = 32
shared_buffers = 64MB
fsync = on
synchronous_commit = on
CONF
pg_ctl -D "$cluster" -l "$work/log" -w start >/dev/null || {
    tail -20 "$work/log" >&2
    exit 1
}
export PGHOST="$work/sock" PGUSER=auth_test PGPASSWORD=$password
expect 'Cluster accepts a socket connection only' '' "$(db -At -c 'SHOW listen_addresses')"
printf 'PostgreSQL %s on a disposable cluster\n' "$(db -At -c 'SHOW server_version')"

prepare_db() {
    admin -c "CREATE DATABASE $1" >/dev/null
    dbname=$1
    db <<'SQL' >/dev/null
CREATE SCHEMA auth_runner;
CREATE TABLE auth_runner.applied (
    version    text        PRIMARY KEY,
    file       text        NOT NULL,
    checksum   text        NOT NULL,
    applied_at timestamptz NOT NULL DEFAULT now()
);
CREATE FUNCTION auth_runner.is_pending(p_version text, p_checksum text) RETURNS boolean
LANGUAGE plpgsql AS $fn$
DECLARE
    stored text;
BEGIN
    SELECT checksum INTO stored FROM auth_runner.applied WHERE version = p_version;
    IF stored IS NULL THEN
        RETURN true;
    END IF;
    IF stored <> p_checksum THEN
        RAISE EXCEPTION 'auth migration % changed after it was applied', p_version;
    END IF;
    RETURN false;
END
$fn$;
SQL
}

apply_one() {
    dir=$1
    version=$2
    pick "$dir" "$version"
    sum=$(openssl dgst -r -sha256 "$path" | cut -d' ' -f1)
    psql -Xq -v ON_ERROR_STOP=1 -d "$dbname" \
        -v version="$version" -v file="$name" -v checksum="$sum" <<SQL || exit 1
BEGIN;
SELECT pg_advisory_xact_lock(hashtext('bloodline auth migrate')) AS locked \\gset
SELECT auth_runner.is_pending(:'version', :'checksum') AS todo \\gset
\\if :todo
\\i $path
INSERT INTO auth_runner.applied (version, file, checksum) VALUES (:'version', :'file', :'checksum');
\\endif
COMMIT;
SQL
}

migrate_all() {
    for version in $reviewed; do
        apply_one "$1" "$version"
    done
}

copy_reviewed() {
    mkdir "$1"
    for version in $reviewed; do
        pick "$sql_dir" "$version"
        cp "$path" "$1/$name"
    done
}

versions() {
    db -c 'SELECT string_agg(version, chr(32) ORDER BY version) FROM auth_runner.applied'
}

prepare_db auth_forward
migrate_all "$sql_dir"
schema_snapshot "$work/clean"
expect 'Applied 001-007 once, in order' "$reviewed" "$(versions)"

migrate_all "$sql_dir"
expect 'Second run applied nothing new' "$reviewed" "$(versions)"
schema_snapshot "$work/repeat"
expect_schema 'Second run left the schema identical' "$work/clean" "$work/repeat"

expect 'Migrations declared no grants' 0 "$(no_grants)"
owned=$(owned_schemas)
if [ "$owned" -lt 1 ]; then
    printf 'Migrations created no schema of their own\n' >&2
    exit 1
fi
expect 'Migrations left the shared public schema clean' 0 "$(public_objects)"
printf 'Owned schemas: %s\n' "$(db -c "SELECT string_agg(nspname, ', ' ORDER BY nspname) FROM pg_namespace WHERE nspname NOT IN ('pg_catalog', 'pg_toast', 'information_schema', 'public', 'auth_runner') AND nspname !~ '^pg_'")"

db -f "$root/tests/auth/auth_lifecycle.sql"
if [ -f "$contract" ]; then
    if ! psql -Xq -v ON_ERROR_STOP=1 -d "$dbname" -f "$contract" >"$work/contract.log" 2>&1; then
        printf 'auth contract failed against the migrated schema\n' >&2
        cat "$work/contract.log" >&2
        exit 1
    fi
    printf 'Ran %s against the migrated schema\n' "${contract#"$root"/}"
    cat "$work/contract.log"
else
    printf 'Skipped contract: %s is not present\n' "${contract#"$root"/}"
fi

db <<'SQL' >/dev/null
INSERT INTO auth.accounts(id, method, identifier) VALUES ('aaaaaaaaaaaaaaaa', 'email', 'race@example.com');
SELECT auth.issue_code('race@example.com', decode(repeat('ab',32),'hex'),
    repeat('d',32), decode('abcd','hex'), 100);
SQL
consume_once() {
    db -c "SELECT auth.consume_code('race@example.com',decode(repeat('ab',32),'hex'),
        decode(repeat('$1',32),'hex'),repeat('c',64),101,200)"
}
consume_once 12 >"$work/first" & first=$!
consume_once 34 >"$work/second" & second=$!
wait "$first"
wait "$second"
expect 'Concurrent consumers returned one subject' aaaaaaaaaaaaaaaa "$(cat "$work/first" "$work/second" | tr -d '\n')"
expect 'Concurrent consumers created one session' 1 "$(db -c "SELECT count(*) FROM auth.sessions WHERE account_id='aaaaaaaaaaaaaaaa'")"

copy_reviewed "$work/tampered"
pick "$sql_dir" 003
printf -- '-- edited after it was applied\n' >>"$work/tampered/$name"
if ( migrate_all "$work/tampered" ) >"$work/tampered.log" 2>&1; then
    printf 'Runner accepted a migration edited after it was applied\n' >&2
    exit 1
fi
grep -q 'changed after it was applied' "$work/tampered.log" || {
    cat "$work/tampered.log" >&2
    exit 1
}
expect 'Rejected a migration edited after apply' "$reviewed" "$(versions)"
schema_snapshot "$work/tampered-schema"
expect_schema 'Rejected migration left the schema identical' "$work/clean" "$work/tampered-schema"

prepare_db auth_concurrent
( migrate_all "$sql_dir" >"$work/racer-a.log" 2>&1 ) & racer_a=$!
( migrate_all "$sql_dir" >"$work/racer-b.log" 2>&1 ) & racer_b=$!
for racer in "$racer_a" "$racer_b"; do
    if ! wait "$racer"; then
        cat "$work/racer-a.log" "$work/racer-b.log" >&2
        exit 1
    fi
done
expect 'Two concurrent runners applied 001-007 once' "$reviewed" "$(versions)"
schema_snapshot "$work/concurrent"
expect_schema 'Concurrent runners reached the clean schema' "$work/clean" "$work/concurrent"

prepare_db auth_resume
copy_reviewed "$work/broken"
for version in $first_four; do
    apply_one "$sql_dir" "$version"
done
schema_snapshot "$work/upto-004"
pick "$sql_dir" "$fail_at"
printf '\nSELECT * FROM auth_test_objects_that_do_not_exist;\n' >>"$work/broken/$name"
if ( migrate_all "$work/broken" ) >"$work/broken.log" 2>&1; then
    printf 'Runner committed a failing migration\n' >&2
    exit 1
fi
grep -q 'auth_test_objects_that_do_not_exist' "$work/broken.log" || {
    cat "$work/broken.log" >&2
    exit 1
}
expect 'Failing migration stopped the run' "$first_four" "$(versions)"
schema_snapshot "$work/after-failure"
expect_schema 'Failed migration left no partial objects' "$work/upto-004" "$work/after-failure"

migrate_all "$sql_dir"
expect 'Resumed run finished 001-007' "$reviewed" "$(versions)"
schema_snapshot "$work/resumed"
expect_schema 'Resumed run reached the clean schema' "$work/clean" "$work/resumed"

prepare_db auth_bounded
copy_reviewed "$work/extra"
printf 'CREATE TABLE auth_unreviewed_probe (probe text);\n' >>"$work/extra/008_unreviewed.sql"
migrate_all "$work/extra"
expect 'Runner ignored a migration outside the reviewed range' "$reviewed" "$(versions)"
expect 'Unreviewed migration created nothing' 'absent' \
    "$(db -c "SELECT coalesce(to_regclass('public.auth_unreviewed_probe')::text, 'absent')")"

admin -c 'CREATE DATABASE auth_cli'
(
    cd "$work"
    export PGDATABASE=auth_cli
    "$root/bloodline-cli" new "$work/starter" --with auth >/dev/null
    cd starter
    "$root/bloodline-cli" auth init --preset email-code --store postgres
    cp sql/007.sql "$work/reviewed.sql"
    printf '\n-- app edit\n' >>sql/007.sql
    if "$root/bloodline-cli" auth migrate; then
        echo 'CLI accepted an edited migration' >&2
        exit 1
    fi
    expect 'CLI rejected drift before applying any version' 0 "$(psql -XAt -c "SELECT count(*) FROM pg_namespace WHERE nspname = 'auth'")"
    cp "$work/reviewed.sql" sql/007.sql
    "$root/bloodline-cli" auth migrate
    "$root/bloodline-cli" auth migrate
    expect 'CLI applied exactly seven versions' 7 "$(psql -XAt -c 'SELECT count(*) FROM auth_runner.applied')"
    if AUTH_ORIGIN='' "$root/bloodline-cli" auth doctor; then
        echo 'CLI accepted missing origin' >&2
        exit 1
    fi
)

printf 'auth migrations 001-007 apply, repeat, resume and stay inside their range\n'
