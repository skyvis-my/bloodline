#!/bin/sh
set -eu
cd "$(dirname "$0")"
export PATH="${PG_BIN:-$(pg_config --bindir)}:$PATH"
export PGHOST=127.0.0.1 PGUSER=postgres PGDATABASE=postgres
export PGPORT=18528 HP_PORT=18526 SHOP_PORT=18527
work=$(mktemp -d /tmp/critical-commerce.XXXXXXXX)
cleanup() {
    for pid in ${medusa:-} ${shop:-} ${critical:-}; do
        kill "$pid" 2>/dev/null || true
        wait "$pid" 2>/dev/null || true
    done
    if [ -f "$work/db/postmaster.pid" ]; then pg_ctl -D "$work/db" -m fast -w stop; fi
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
mkdir "$work/source"
revision=a065a8dfcfbbc58da2207a9fff2a792f60a63ee5
borm_dir=$(git -C ../../.. ls-tree -r --name-only "$revision" | awk -F/ 'NF == 2 && $2 == "borm.rev" { print $1 }')
[ -n "$borm_dir" ]
git -C ../../.. archive "$revision" bloodline bloodline-cli addons "$borm_dir" skills LICENSE package.lock workspace.blood > "$work/source.tar"
tar -xf "$work/source.tar" -C "$work/source"
BLOOD_TOOLCHAIN=0.0.25 "$work/source/bloodline-cli" new "$work/app" --profile high-pressure --critical --db postgres
mkdir -p "$work/commerce/app"
cp package.blood app/*.blood "$work/commerce/app/"
cp package.lock "$work/commerce/"
cp workspace.blood.in "$work/commerce/workspace.blood"
cp -R ../session "$work/commerce/borm_db"
(cd "$work/commerce" && blood pkg fetch && blood test commerce && blood run commerce.configure.main -- "$work/app")
(export BLOOD_TOOLCHAIN=0.0.25; cd "$work/app" && blood pkg fetch && blood test hp && blood check hp && blood lint hp && blood build hp.main --release -o server)
(cd "$work/commerce" && blood build commerce.store.main --release -o "$work/store")
export PGPASSWORD=$(openssl rand -hex 20)
echo "$PGPASSWORD" > "$work/pass"
initdb -D "$work/db" -U postgres -A scram-sha-256 --pwfile="$work/pass" >/dev/null
pg_ctl -D "$work/db" -o "-h 127.0.0.1 -p $PGPORT -k $work" -l "$work/log" -w start
for migration in "$work"/app/sql/*.sql sql/shop.sql; do
    psql -Xq -v ON_ERROR_STOP=1 -f "$migration"
done
psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE checkout LOGIN PASSWORD '$PGPASSWORD';
CREATE ROLE storefront LOGIN PASSWORD '$PGPASSWORD';
GRANT USAGE ON SCHEMA hp TO checkout, storefront;
GRANT SELECT ON hp.products, hp.carts, hp.lines TO checkout, storefront;
GRANT SELECT, UPDATE (lock_token) ON hp.grants TO checkout;
GRANT SELECT ON hp.enforcement, hp.capabilities, hp.receipts TO checkout;
GRANT INSERT ON hp.receipts, hp.audit, hp.outbox, hp.orders TO checkout;
GRANT UPDATE (stock) ON hp.products TO checkout;
GRANT UPDATE (version, completed) ON hp.carts TO checkout;
GRANT SELECT ON hp.orders TO storefront;
GRANT INSERT (tenant,id), UPDATE (version,email,address,shipping,payment) ON hp.carts TO storefront;
GRANT INSERT, DELETE, UPDATE (quantity) ON hp.lines TO storefront;
SQL
export HP_DATABASE_URL="postgresql://checkout:$PGPASSWORD@127.0.0.1:$PGPORT/postgres?sslmode=disable"
export SHOP_URL="postgresql://storefront:$PGPASSWORD@127.0.0.1:$PGPORT/postgres?sslmode=disable"
"$work/app/server" &
critical=$!
ready() {
    curl -fs --retry 5 --retry-connrefused --retry-delay 1 --max-time 3 -H 'Authorization: Bearer demo' "$1" >/dev/null
}
ready "http://127.0.0.1:$HP_PORT/health"
"$work/store" &
shop=$!
base="http://127.0.0.1:$SHOP_PORT"
ready "$base/store/products"
case ${1:-verify} in
    serve) echo "Listening at $base"; wait "$shop" ;;
    verify|compare)
        if [ "${1:-verify}" = compare ]; then
            . ./compare.sh
        fi
        for program in client race bench; do
            (cd "$work/commerce" && blood run "commerce.$program.main" --release -- "$base")
        done ;;
    *) exit 2 ;;
esac
psql -Xq -v ON_ERROR_STOP=1 -f sql/evidence.sql
