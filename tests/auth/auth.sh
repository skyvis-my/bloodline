#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
export LC_ALL=C
cli="$PWD/bloodline-cli"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

reject() {
    printf '%s\n' "$1" >&2
    exit 1
}

digest() {
    cksum < "$1" | cut -d' ' -f1
}

app_files() {
    find . -type f -not -path './bloodline/*' -not -path './.bloodline-extensions' | sort
}

lib_files() {
    find bloodline -type f | sort
}

state_of() {
    while IFS= read -r path; do
        [ -n "$path" ] || continue
        printf '%s %s\n' "$(digest "$path")" "$path"
    done | sort
}

file_diff() {
    comm -23 "$1" "$2" > "$3"
    comm -13 "$1" "$2" > "$4"
}

unchanged() {
    moved=$(comm -13 "$1" "$2" | head -n 1)
    [ -z "$moved" ] || reject "$3 changed ${moved#* }"
    moved=$(comm -23 "$1" "$2" | head -n 1)
    [ -z "$moved" ] || reject "$3 dropped ${moved#* }"
}

"$cli" new "$tmp/app" > "$tmp/new"
cd "$tmp/app"
blood pkg fetch

leftover=$(find . -not -path './bloodline/*' -iname '*auth*' | head -n 1)
[ -z "$leftover" ] || reject "A starter without auth shipped $leftover"
"$cli" routes > "$tmp/routes"
if grep -qE '^[A-Z]+ /auth' "$tmp/routes"; then
    cat "$tmp/routes" >&2
    reject 'A starter without auth mounted auth routes'
fi
"$cli" policy check > "$tmp/policy"
if grep -qE '"path": "/auth' "$tmp/policy"; then
    reject 'A starter without auth exposed a public auth route'
fi
blood test api
echo 'Excluded auth from a clean starter'

"$cli" extensions list > "$tmp/list"
grep -q '^auth: disabled$' "$tmp/list" || { cat "$tmp/list" >&2; reject 'extensions list does not offer auth'; }
lib_files > "$tmp/names-0"
lib_files | state_of > "$tmp/state-0"
app_files > "$tmp/app-0"
"$cli" extensions enable auth > "$tmp/enable-1"
lib_files > "$tmp/names-1"
lib_files | state_of > "$tmp/state-1"
file_diff "$tmp/names-0" "$tmp/names-1" "$tmp/lost" "$tmp/gained"
if [ -s "$tmp/lost" ]; then
    cat "$tmp/lost" >&2
    reject 'Enabling auth removed library sources'
fi
comm -13 "$tmp/state-0" "$tmp/state-1" > "$tmp/installed"
test -s "$tmp/installed" || reject 'extensions enable auth installed no source'
"$cli" extensions list > "$tmp/list-2"
grep -Fxq 'auth: enabled (explicit)' "$tmp/list-2" || { cat "$tmp/list-2" >&2; reject 'auth is not listed as explicitly enabled'; }
"$cli" extensions enable auth > "$tmp/enable-2"
cmp "$tmp/enable-1" "$tmp/enable-2" || reject 'A second enable reported a different result'
lib_files | state_of > "$tmp/state-2"
unchanged "$tmp/state-1" "$tmp/state-2" 'A second enable'
app_files > "$tmp/app-1"
cmp "$tmp/app-0" "$tmp/app-1" || reject 'Enabling auth wrote app-owned files'
"$cli" routes > "$tmp/routes-enabled"
cmp "$tmp/routes" "$tmp/routes-enabled" || reject 'Enabling auth changed the route inventory'
blood check
echo 'Enabled auth repeatedly with the same result'

app_files > "$tmp/app-init"
"$cli" auth init --preset email-code --store postgres > "$tmp/init-1"
app_files > "$tmp/app-generated"
file_diff "$tmp/app-init" "$tmp/app-generated" "$tmp/removed" "$tmp/generated"
if [ -s "$tmp/removed" ]; then
    cat "$tmp/removed" >&2
    reject 'auth init removed starter files'
fi
test -s "$tmp/generated" || reject 'auth init generated no files'
lib_files | state_of > "$tmp/state-3"
unchanged "$tmp/state-2" "$tmp/state-3" 'auth init'
composition=''
migration=''
template=''
while IFS= read -r path; do
    base=${path##*/}
    case "$path" in
        *.blood)
            if grep -q 'fn auth_gate(' "$path" && grep -q 'fn auth_verify(' "$path"; then
                composition=$path
            fi ;;
    esac
    case "$base" in
        *migration*|*sql*|*.sql)
            if [ -z "$migration" ]; then migration=$path; fi ;;
    esac
    case "$base" in
        .env*|*.env|*env.example|*environment*)
            if [ -z "$template" ]; then template=$path; fi ;;
    esac
    if [ -z "$template" ] && grep -q '^AUTH_[A-Z_]*=' "$path" 2>/dev/null; then
        template=$path
    fi
done < "$tmp/generated"
test -n "$composition" || reject 'auth init generated no composition file with both login gates'
grep -Fxq 'email-code' .bloodline-auth || reject 'auth init did not record the email-code preset'
grep -Fq '.with_login("/auth", auth_gate, auth_verify)' api/main.blood || reject 'auth init did not connect the login gates'
test -n "$migration" || reject 'auth init generated no migration files'
test -n "$template" || reject 'auth init generated no environment template'
"$cli" routes > "$tmp/routes-auth"
grep -qE '^[A-Z]+ /auth[^[:space:]]+[[:space:]].*guarded' "$tmp/routes-auth" ||
    { cat "$tmp/routes-auth" >&2; reject 'auth init generated no protected auth route'; }
"$cli" policy check --allowlist auth-public.txt > "$tmp/auth-policy"
"$cli" auth plan > "$tmp/auth-plan"
grep -q 'POST /auth/email/request' "$tmp/auth-plan" || reject 'Missing public route in auth plan'
blood check

printf '%s\n' '// auth-smoke edit' >> "$composition"
printf '%s\n' 'AUTH_SMOKE_KEEP=1' >> "$template"
{
    printf '%s\n' "$composition"
    printf '%s\n' "$template"
} | sort > "$tmp/edited"
comm -23 "$tmp/generated" "$tmp/edited" | state_of > "$tmp/kept-1"
"$cli" auth init --preset email-code --store postgres > "$tmp/init-2"
app_files > "$tmp/app-repeat"
file_diff "$tmp/app-generated" "$tmp/app-repeat" "$tmp/second-removed" "$tmp/second-added"
if [ -s "$tmp/second-removed" ] || [ -s "$tmp/second-added" ]; then
    cat "$tmp/second-removed" "$tmp/second-added" >&2
    reject 'Repeated auth init changed the generated file set'
fi
grep -q 'auth-smoke edit' "$composition" || reject 'Repeated auth init overwrote edits to the composition file'
grep -q 'AUTH_SMOKE_KEEP=1' "$template" || reject 'Repeated auth init overwrote edits to the environment template'
comm -23 "$tmp/generated" "$tmp/edited" | state_of > "$tmp/kept-2"
unchanged "$tmp/kept-1" "$tmp/kept-2" 'Repeated auth init'
blood check
echo 'Repeated auth init preserved edits'
