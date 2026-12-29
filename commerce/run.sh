#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
export PGHOST=127.0.0.1 PGPORT=18661 PGUSER=postgres PGDATABASE=postgres
work=$(mktemp -d /tmp/market.XXXXXXXX)
cleanup() {
    if [ -n "${medusa:-}" ]; then kill "$medusa" 2>/dev/null || true; wait "$medusa" 2>/dev/null || true; fi
    if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; fi
    if [ -f "$work/db/postmaster.pid" ]; then pg_ctl -D "$work/db" -m fast -w stop; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
mkdir "$work/critical"
blood run ../high_pressure/render_critical.blood -- ../high_pressure "$work" core
sed 's/namespace hp/namespace critical/' ../high_pressure/hp/key.blood >"$work/critical/key.blood"
for source in core postgres key; do cmp "$work/critical/$source.blood" "critical/$source.blood"; done
blood pkg fetch
entry=shop.main
if [ "${1:-verify}" = compare ]; then entry=shop.benchmark.main; fi
blood build "$entry" --release -o "$work/server"
export PGPASSWORD=$(openssl rand -hex 24)
echo "$PGPASSWORD" > "$work/pass"
initdb -D "$work/db" -U postgres -A scram-sha-256 --pwfile="$work/pass" >/dev/null
pg_ctl -D "$work/db" -o "-h 127.0.0.1 -p $PGPORT -k $work" -l "$work/log" -w start
for migration in sql/*.sql shop/seed.sql; do psql -Xq -v ON_ERROR_STOP=1 -f "$migration"; done
password=$(openssl rand -hex 24)
psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE shop LOGIN PASSWORD '$password';
GRANT SELECT ON market.receipts TO shop;
GRANT SELECT, INSERT ON market.payment_captures, market.credit_activities TO shop;
GRANT SELECT, INSERT ON critical.commands TO shop;
GRANT INSERT ON critical.journal TO shop;
GRANT USAGE ON SCHEMA critical, market TO shop;
GRANT SELECT, INSERT ON market.products, market.carts, market.lines, market.orders, market.outbox TO shop;
GRANT SELECT, INSERT ON market.audit TO shop;
GRANT USAGE ON SEQUENCE market.outbox_seq_seq TO shop;
GRANT UPDATE(stock) ON market.products TO shop;
GRANT SELECT ON market.product_options TO shop;
GRANT UPDATE(customer_subject, version, completed, quote, details, email, shipping_address) ON market.carts TO shop;
GRANT UPDATE(quantity), DELETE ON market.lines TO shop;
GRANT UPDATE(status, subject) ON market.orders TO shop;
GRANT USAGE ON ALL SEQUENCES IN SCHEMA market TO shop;
SELECT format('GRANT SELECT, INSERT, UPDATE, DELETE ON market.%I TO shop', tablename)
FROM pg_tables WHERE schemaname='market' AND tablename NOT IN ('products','carts','lines','orders','legacy_receipts','payment_captures','credit_activities','outbox','audit') \\gexec
SQL
MARKET_URL="postgresql://shop:$password@127.0.0.1:$PGPORT/postgres?sslmode=disable" "$work/server" &
pid=$!
curl -fs --retry 6 --retry-connrefused --retry-delay 1 --max-time 3 -H 'Authorization: Bearer alice' http://127.0.0.1:18660/store/products >/dev/null
kill -0 "$pid"
case ${1:-verify} in
    serve) echo 'Shop listening on http://127.0.0.1:18660'; wait "$pid" ;;
    verify) psql -Xq -v ON_ERROR_STOP=1 -f shop/admin_seed.sql; blood run shop.verify.main --release; psql -Xq -v ON_ERROR_STOP=1 -f shop/evidence.sql ;;
    compare)
        base=http://127.0.0.1:18660
        cd ../high_pressure/commerce
        export BLOOD_STORE_PROFILE=market
        . ./compare.sh
        psql -Xq -v ON_ERROR_STOP=1 -f ../../commerce/shop/benchmark.sql ;;
    *) echo 'Usage: sh run.sh [serve|verify|compare]' >&2; exit 2 ;;
esac
