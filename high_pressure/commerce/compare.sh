# Sourced by run.sh so its cleanup trap owns the Medusa process.
export MEDUSA_DISABLE_TELEMETRY=true
export FIXTURE="$work/fixture.json"
export JWT_SECRET=$(openssl rand -hex 32) COOKIE_SECRET=$(openssl rand -hex 32)
medpass=$(openssl rand -hex 20)
psql -Xq -v ON_ERROR_STOP=1 -c "CREATE ROLE medusa LOGIN PASSWORD '$medpass'"
createdb -O medusa medusa
export DATABASE_URL="postgresql://medusa:$medpass@127.0.0.1:$PGPORT/medusa"
mkdir "$work/medusa"
cp -R medusa/package*.json medusa/medusa-config.js medusa/src "$work/medusa/"
(
    cd "$work/medusa" || exit 1
    npm ci --legacy-peer-deps --no-audit --no-fund --ignore-scripts || exit 1
    unset PGPASSWORD PGUSER PGDATABASE HP_DATABASE_URL SHOP_URL
    export NODE_ENV=production
    node_modules/.bin/medusa db:migrate || exit 1
    node_modules/.bin/medusa exec ./src/scripts/seed.js
) >"$work/setup.log" 2>&1 || { tail -30 "$work/setup.log"; exit 1; }
(
    cd "$work/medusa"
    unset PGPASSWORD PGUSER PGDATABASE HP_DATABASE_URL SHOP_URL
    export NODE_ENV=production
    exec node_modules/.bin/medusa start -H 127.0.0.1 -p 18529
) >"$work/medusa.log" 2>&1 &
medusa=$!
curl -fs --retry 30 --retry-connrefused --retry-delay 1 --max-time 3 http://127.0.0.1:18529/health >/dev/null ||
    { tail -15 "$work/medusa.log"; exit 1; }
kill -0 "$medusa"
node medusa.mjs "$base" || { tail -10 "$work/medusa.log"; exit 1; }
psql -Xq -v ON_ERROR_STOP=1 -d medusa <<'SQL'
DO $$
BEGIN
    IF (SELECT count(*) FROM "order") <> 33
       OR (SELECT count(*) FROM order_cart) <> 33
       OR (SELECT count(*) FROM payment_session WHERE status='authorized') <> 33
       OR (SELECT sum(reserved_quantity) FROM inventory_level) IS DISTINCT FROM 33::numeric
    THEN RAISE EXCEPTION 'Medusa checkout evidence mismatch'; END IF;
    RAISE NOTICE 'Medusa verified 33 orders, authorized sessions and reserved units';
END $$;
SQL
