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
    if [ "${MARKET_LOCATION_SUITE:-}" = 1 ]; then
        mkdir -p src/api/admin/fixture-location-service
        cp "$work/upstream/locations/location-service.cjs" src/api/admin/fixture-location-service/route.js || exit 1
    fi
    if [ "${MARKET_CURRENCY_SUITE:-}" = 1 ]; then
        mkdir -p src/api/admin/fixture-currency-service
        cp "$work/upstream/currency/currency-service.cjs" src/api/admin/fixture-currency-service/route.js || exit 1
    fi
    if [ "${MARKET_REGION_SUITE:-}" = 1 ]; then
        mkdir -p src/api/admin/fixture-region-service
        cp "$work/upstream/regions/region-service.cjs" src/api/admin/fixture-region-service/route.js || exit 1
    fi
    if [ -n "${MARKET_CART_FIELDS:-}" ]; then
        mkdir -p src/api/admin/fixture-cart-lock
        cp "$work/upstream/cart/cart-lock.cjs" src/api/admin/fixture-cart-lock/route.js || exit 1
        node -e 'const fs=require("fs"),ts=require("typescript");fs.writeFileSync("src/api/middlewares.js",ts.transpile(fs.readFileSync(process.env.MARKET_CART_FIELDS,"utf8"),{module:ts.ModuleKind.CommonJS}))' || exit 1
    fi
    if [ -n "${MARKET_PENDING_PROVIDER:-}" ]; then
        cp "$work/upstream/authorize.cjs" src/scripts/authorize.js || exit 1
        node -e 'const fs=require("fs"),ts=require("typescript"); for(const name of ["provider","index"]) fs.writeFileSync(name+".js",ts.transpile(fs.readFileSync(process.env.MARKET_PENDING_PROVIDER+"/"+name+".ts","utf8"),{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}))' || exit 1
    fi
    if [ "${MARKET_SHIPPING_SUITE:-}" = 1 ]; then
        cp -R "$work/upstream/fulfillment/fulfillment-manual-calculated" fixture-fulfillment-calculated || exit 1
        node -e 'const fs=require("fs"),path=require("path"),ts=require("typescript"),dir="fixture-fulfillment-calculated"; for(const name of ["index","services/manual-fulfillment"]) fs.writeFileSync(path.join(dir,name+".js"),ts.transpile(fs.readFileSync(path.join(dir,name+".ts"),"utf8"),{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,esModuleInterop:true}))' || exit 1
    fi
    unset PGPASSWORD PGUSER PGDATABASE HP_DATABASE_URL SHOP_URL
    export NODE_ENV=production
    node_modules/.bin/medusa db:migrate || exit 1
    node_modules/.bin/medusa exec ./src/scripts/seed.js
) >"$work/setup.log" 2>&1 || { tail -30 "$work/setup.log"; exit 1; }
(
    cd "$work/medusa"
    unset PGPASSWORD PGUSER PGDATABASE HP_DATABASE_URL SHOP_URL
    export NODE_ENV=production
    exec node_modules/.bin/medusa start -H 127.0.0.1 -p "${MARKET_REFERENCE_PORT:-18529}"
) >"$work/medusa.log" 2>&1 &
medusa=$!
curl -fs --retry 30 --retry-connrefused --retry-delay 1 --max-time 3 "http://127.0.0.1:${MARKET_REFERENCE_PORT:-18529}/health" >/dev/null ||
    { tail -15 "$work/medusa.log"; exit 1; }
kill -0 "$medusa"
