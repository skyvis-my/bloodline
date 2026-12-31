#!/bin/sh
set -eu
unset STAGE_SOCKET
if [ "${STAGE_ACTIVE:-0}" = 1 ]; then
    [ "${STAGE_UNIX:-0}" = 1 ] || exit 2
fi
if [ "${STAGE_ISOLATED:-0}" = 1 ]; then
    [ "${STAGE_SEQUENTIAL:-0}" = 1 ] || exit 2
    export STAGE_QUIET=1
fi
if [ "${STAGE_UNIX:-0}" = 1 ]; then
    [ "${STAGE_SEQUENTIAL:-0}" = 1 ] || exit 2
    export STAGE_SERIAL=on
fi
if [ "${STAGE_SEQUENTIAL:-0}" = 1 ]; then
    if [ "${1:-}" != --low ] || [ "${STAGE_PIPELINE:-1}" != 1 ] || [ "${STAGE_TRACE:-0}" != 0 ]; then
        echo "Sequential mode requires --low, pipeline depth one and tracing off" >&2
        exit 2
    fi
fi
export PATH="${PG_BIN:-/opt/homebrew/opt/postgresql@18/bin}:$PATH"
mkdir -p bench/local
out=$(mktemp -d "$PWD/bench/local/stages.XXXXXXXX")
echo "$out"
uptime >"$out/host.txt"
echo "statement_cache=${STAGE_PREPARED:-0}" >>"$out/host.txt"
work=$(mktemp -d /tmp/stages.XXXXXXXX)
cleanup() {
    if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null || true; fi
    if [ -f "$work/db/postmaster.pid" ]; then pg_ctl -D "$work/db" -m fast -w stop >/dev/null; fi
    if [ -f "$work/db.log" ]; then cp "$work/db.log" "$out/postgres.log"; fi
    uptime >>"$out/host.txt"
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM
sh examples/critical/setup.sh "$work/app" state
if [ "${1:-}" = --low ] && [ "${STAGE_TRACE:-0}" = 1 ]; then
    cp bench/critical/timing.in "$work/app/hp/timing.blood"
    sed '/^pub fn main()/,$s/bloodline_borm.Session(pool)/Timed(pool)/' bench/critical/main.in >"$work/app/hp/stages.blood"
else
    cp bench/critical/main.in "$work/app/hp/stages.blood"
fi
cp bench/critical/stages.in "$work/app/critical/stages.blood"
if [ "${1:-}" = --unlimited ]; then
    # Only the temporary loopback fixture omits command quota charging.
    admission="$work/app/critical/admission.blood"
    grep -Fq 'charge(limits, c, write, bloodline.now_ms())' "$admission"
    sed 's/charge(limits, c, write, bloodline.now_ms())/true/' "$admission" >"$work/fixture"
    mv "$work/fixture" "$admission"
fi
{
    cp bench/critical/driver.in "$work/app/hp/driver_floor.blood"
    sed -n '/Dep { name: "pg"/p; /Dep { name: "sql.pg"/p' "$work/app/runtime/package.blood" >"$work/deps"
    sed "/deps: \\[/{
r $work/deps
}" "$work/app/hp/package.blood" >"$work/pkg"
    mv "$work/pkg" "$work/app/hp/package.blood"
    if [ "${1:-}" = --low ]; then
        cp bench/critical/http_load.in "$work/app/hp/http_load.blood"
        (cd "$work/app" && blood build hp.http_load.main --release -o http_load)
        # Share only the SQL literal. The reference executes it directly via sql.pg.
        { cat bench/critical/matched.in
          sed -n '/^priv const STATE_WRITE:/,/^.*FROM input"#$/p' "$work/app/critical/state_write.blood"
          grep '^priv const STATE_ONCE:' "$work/app/critical/state_once.blood"
        } >"$work/app/hp/matched.blood"
        (cd "$work/app" && blood build hp.matched.main --release -o matched)
    else
        (cd "$work/app" && blood build hp.driver_floor.main --release -o floor)
    fi
}
if [ "${STAGE_UNIX:-0}" = 1 ]; then
    # Use only the pinned package already fetched by the client build.
    hash=f5ffc6d8b65db77945d09d02f06f6831aa0c194062d2b468979c3ae94b0bf827
    grep -Fq "blake3:$hash" "$work/app/package.lock"
    cp -R "${BLOOD_PKG_CACHE:-$HOME/.cache/blood/v1/pkgs}/$hash" "$work/app/http"
    chmod -R u+w "$work/app/http"
    listener=bench/critical/unix.in
    if [ "${STAGE_ACTIVE:-0}" = 1 ]; then
        cp bench/critical/direct.in "$work/app/http/direct.blood"
        listener=bench/critical/active.in
    else
        patch -d "$work/app/http" -p1 -F0 <bench/critical/http-0.0.27.patch
    fi
    sed "/Optional Unix listener/r $listener
    " bench/critical/main.in >"$work/app/hp/stages.blood"
    (
        cd "$work/app"
        sed 's/members: \[/members: ["http", /; /Grant { via: \["http"/d' workspace.blood >workspace.tmp
        mv workspace.tmp workspace.blood
        for package in critical hp bloodline; do
            sed 's/name: "http", source: .Blood,/name: "http",/' "$package/package.blood" >package.tmp
            mv package.tmp "$package/package.blood"
        done
        sed -E 's/Dep \{ name: "([^"]+)"/Dep { name: "\1", source: .Blood/; s@pkg/http/refusals@http/refusals@' http/package.blood >package.tmp
        mv package.tmp http/package.blood
        blood pkg update --offline
    )
fi
if [ "${1:-}" != --driver ]; then
    (cd "$work/app" && blood build hp.stages.main --release -o server)
fi
PGPORT=$(blood run tests/runtime/free_port.blood)
export PGPORT PGHOST="$work" PGDATABASE=postgres PGUSER=bench
openssl rand -hex 16 >"$work/pass"
initdb -D "$work/db" -U bench --auth-host=scram-sha-256 --auth-local=trust --pwfile="$work/pass" >/dev/null
if [ "${STAGE_WRITE_HEAVY:-0}" = 1 ]; then
    cat bench/critical/write-heavy.conf >>"$work/db/postgresql.conf"
fi
if [ "${1:-}" = --low ]; then
    echo "shared_preload_libraries = 'pg_stat_statements'" >>"$work/db/postgresql.conf"
    echo "pg_stat_statements.track_planning = on" >>"$work/db/postgresql.conf"
fi
if [ "${1:-}" = --unlimited ]; then
    echo "max_connections = 210" >>"$work/db/postgresql.conf"
fi
pg_ctl -D "$work/db" -o "-p $PGPORT -h 127.0.0.1 -k $work" -l "$work/db.log" -w start
psql -XqAt -v ON_ERROR_STOP=1 -c "SELECT name,setting,unit FROM pg_settings WHERE name IN ('shared_buffers','max_wal_size','fsync','synchronous_commit','full_page_writes','checkpoint_completion_target')" >"$out/postgres-settings.txt"
for file in examples/critical/sql/*.sql; do psql -Xq -v ON_ERROR_STOP=1 -f "$file"; done
psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE reader LOGIN PASSWORD '$(cat "$work/pass")';
GRANT USAGE ON SCHEMA hp TO reader;
GRANT SELECT ON hp.grants, hp.receipts TO reader;
GRANT UPDATE(lock_token) ON hp.grants TO reader;
INSERT INTO hp.grants(tenant,subject,resource,permission,enabled) VALUES ('test','worker','item','project.state.read',true);
INSERT INTO hp.receipts(tenant,subject,operation,request_key,resource,expected,semantic)
VALUES ('test','worker','project.state','once','item',1,'order-17|v1:true');
SQL
if [ "${STAGE_SINGLE:-0}" = 1 ]; then
    psql -Xq -v ON_ERROR_STOP=1 -f examples/critical/maintenance/state_once.sql
    psql -Xq -v ON_ERROR_STOP=1 -c 'GRANT EXECUTE ON FUNCTION hp.state_once_v1(text,text,text,text,bigint,boolean,text,text,bigint) TO reader'
fi
export HP_DATABASE_URL="postgresql://reader:$(cat "$work/pass")@127.0.0.1:$PGPORT/postgres?sslmode=disable"
if [ "${1:-}" = --driver ]; then
    zsh bench/critical/driver.zsh "$work" "$out"
    exit
fi
case "${1:-}" in
    --low) levels="" ;;
    --throughput) levels="1 4" ;;
    --sustained) levels="8 16 32"; if [ "${STAGE_SOAK:-0}" = 1 ]; then levels=32; fi ;;
    --unlimited) levels="64 128"; if [ "${STAGE_WRITES_ONLY:-0}" = 1 ]; then levels="128 192"; fi ;;
    *) levels=1 ;;
esac
if [ -n "$levels" ]; then
    PG_LEVELS="$levels" PG_SECONDS="${PG_SECONDS:-5}" zsh bench/critical/driver.zsh "$work" "$out" paired
fi
CRITICAL_TEST_PORT=$(blood run tests/runtime/free_port.blood)
export CRITICAL_TEST_PORT
base=http://127.0.0.1:$CRITICAL_TEST_PORT
if [ "${1:-}" = --low ]; then
    zsh bench/critical/low.zsh "$work" "$out" "$base"
    rounds=2
    if [ "${STAGE_ISOLATED:-0}" = 1 ]; then rounds=6; fi
    compare_rates() {
        awk -v rounds="$rounds" '$3=="raw" {raw[$2,$4]+=1/$5;nr[$2,$4]++}
            $3=="full" {t[$2,$4]+=1/$5;n[$2,$4]++}
            END {for(k in n){split(k,a,SUBSEP);if(n[k]!=rounds||nr[k]!=rounds)exit 1;r=rounds/t[k];p=rounds/raw[k];printf "%d %s %d %d %.1f\n",a[1],a[2],p,r,100*r/p}}' "$out/$1.txt" >"$work/ratios"
        { echo 'clients op raw_pg_tx_per_s full_per_s full_pct_of_raw'; sort -n "$work/ratios"; } | tee "$out/$2.txt"
    }
    compare_rates low comparison
    compare_rates steady steady-comparison
    if [ "$rounds" = 6 ]; then
        awk 'BEGIN {print "repeat op raw_rps full_rps percent meets_95"}
            {i=int(($1+1)/2); t[i,$4,$3]+=1/$5; n[i,$4,$3]++}
            END {for(i=1;i<=3;i++) for(j=1;j<=2;j++){
                op=j==1?"write":"read"
                if(n[i,op,"raw"]!=2 || n[i,op,"full"]!=2) exit 1
                raw=2/t[i,op,"raw"]; full=2/t[i,op,"full"]
                printf "%d %s %.0f %.0f %.2f %s\n",i,op,raw,full,100*full/raw,(full>=0.95*raw?"yes":"no")
            }}' "$out/steady.txt" >"$out/repeats.txt"
        cat "$out/repeats.txt"
    fi
    exit
fi
if [ "${1:-}" = --unlimited ]; then
    zsh bench/critical/unlimited.zsh "$work" "$out" "$base"
    exit
fi
if [ "${1:-}" = --sustained ]; then
    zsh bench/critical/sustained.zsh "$work" "$out" "$base"
    exit
fi
if [ "${1:-}" = --throughput ]; then
    zsh bench/critical/throughput.zsh "$work" "$out" "$base"
    exit
fi
for round in $(seq 1 20); do
    order="core guard schema command borm full"
    if [ $((round % 2)) = 0 ]; then order="full borm command schema guard core"; fi
    for stage in $order; do
        STAGE=$stage "$work/app/server" >"$out/$stage.log" 2>&1 &
        pid=$!
        sleep 0.08
        curl -fs --retry 3 --retry-connrefused --retry-delay 1 "$base/health" >/dev/null
        kill -0 "$pid"
        file="$out/$stage-$round.txt"
        set -- -fsS --max-time 3 -H 'Authorization: Bearer test-worker' -H 'Idempotency-Key: once' -H 'If-Match: "1"' -H 'Business-Id: order-17' -w ' %{http_code} %{time_total}\n'
        for i in $(seq 1 110); do set -- "$@" "$base/projects/item/state/status"; done
        curl "$@" >"$file"
        test "$(grep -c '^{"result":"confirmed"} 200 ' "$file")" = 110
        kill "$pid"
        wait "$pid" || true
        pid=
    done
done
for stage in core guard schema command borm full; do
    awk 'FNR>10 {print $3}' "$out/$stage-"*.txt | LC_ALL=C sort -n |
        awk -v stage="$stage" '{t[NR]=$1*1000000} END {print stage,NR,t[NR/2],t[NR*0.95],t[NR*0.99]}'
done >"$out/summary.txt"
cat "$out/summary.txt"
