#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
work=$(mktemp -d /tmp/bloodline-ledger.XXXXXXXX)
cleanup() {
    if [ -f "$work/db/postmaster.pid" ]; then pg_ctl -D "$work/db" -m fast -w stop; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
unset PGSERVICE PGHOSTADDR
export PGHOST="$work" PGUSER=postgres PGDATABASE=postgres PGPORT=5432
initdb -U postgres -D "$work/db" --locale=C -E UTF8 --auth-local=trust --auth-host=reject >/dev/null
pg_ctl -D "$work/db" -o "-h '' -k $work" -l "$work/log" -w start
psql -Xq -v ON_ERROR_STOP=1 -1 -f install.sql
psql -Xq -v ON_ERROR_STOP=1 -f verify.sql
pgbench -n -c 8 -j 4 -t 25 -f race.sql
psql -Xq -v ON_ERROR_STOP=1 -f check_race.sql
