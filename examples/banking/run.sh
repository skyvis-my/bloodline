#!/bin/sh
set -eu
cd "$(dirname "$0")"
mode=${1:-verify}
case "$mode" in verify|serve|blood) ;; *) echo 'usage: sh run.sh [verify|serve|blood COMMAND...]' >&2; exit 2 ;; esac
export PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
work=$(mktemp -d /tmp/banking.XXXXXXXX)
pid=
cleanup() {
    if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
    if [ -f "$work/db/postmaster.pid" ]; then pg_ctl -D "$work/db" -m fast -w stop >/dev/null; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
build="$work/build"
mkdir -p "$build/ledger"
cp workspace.blood.in "$build/workspace.blood"
cp -R ../../bloodline bank "$build/"
cp -R ../../extensions/borm/session "$build/borm_db"
for file in package money ids journal; do
    cp "../../extensions/ledger/$file.blood" "$build/ledger/"
done
run_blood() (cd "$build" && blood "$@")
run_blood pkg lock
if [ "$mode" = blood ]; then shift; run_blood "$@"; exit; fi
if [ "$mode" = verify ]; then run_blood test bank; fi
run_blood build bank.main -o "$work/server"
unset PGSERVICE PGHOSTADDR PGOPTIONS PGPASSWORD
. ./database.sh
psql -Xq -v ON_ERROR_STOP=1 -1 \
    -c 'CREATE ROLE banking_owner NOLOGIN; GRANT CREATE ON DATABASE banking TO banking_owner; SET ROLE banking_owner' \
    -f ../../extensions/ledger/ledger.sql -f ../../extensions/controls/controls.sql \
    -f sql/holds.sql -f sql/transfers.sql -f sql/commands.sql
if [ "$mode" = verify ]; then
    psql -Xq -v ON_ERROR_STOP=1 -f checks/grants.sql -f checks/rollback.sql
fi
BANK_MAKER=$(openssl rand -hex 24)
BANK_CHECKER=$(openssl rand -hex 24)
BANK_AUDITOR=$(openssl rand -hex 24)
export BANK_MAKER BANK_CHECKER BANK_AUDITOR BANK_PORT=${BANK_PORT:-19631}
base="http://127.0.0.1:$BANK_PORT"
"$work/server" &
pid=$!
curl -fs --max-time 5 --noproxy '*' --retry 5 --retry-connrefused --retry-delay 1 "$base/health" >/dev/null
kill -0 "$pid"
if [ "$mode" = serve ]; then
    printf 'Banking fixture %s\nexport BANK_MAKER=%s BANK_CHECKER=%s BANK_AUDITOR=%s\n' "$base" "$BANK_MAKER" "$BANK_CHECKER" "$BANK_AUDITOR"
    wait "$pid"
else
    . ./checks/wire.sh
fi
