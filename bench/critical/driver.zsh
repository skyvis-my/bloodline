set -euo pipefail
zmodload zsh/datetime
zmodload zsh/mathfunc
work=$1 out=$2
[[ $PGHOST == "$work" && -f "$work/db/postmaster.pid" ]]
export PG_SECONDS=${PG_SECONDS:-30}
[[ $PG_SECONDS == <1-600> ]]
db() { psql -XqAt -v ON_ERROR_STOP=1 "$@"; }
db <<'SQL'
CREATE TABLE hp.driver_floor(id bigint PRIMARY KEY,v bigint NOT NULL) WITH (fillfactor=75);
GRANT SELECT,UPDATE ON hp.driver_floor TO reader;
SQL
echo 'UPDATE hp.driver_floor SET v=v+1 WHERE id=:client_id;' >"$work/floor.sql"
echo 'clients arm commits seconds tps' >"$out/floor.txt"
arms=(blood prepared pgbench)
limit=64
if [[ ${3:-} == paired ]]; then
  arms=(write read)
  limit=192
  echo 'clients op operations seconds ops_per_s' >"$out/floor.txt"
fi
for clients in ${=PG_LEVELS:-1 20 40}; do
  [[ $clients == <1-192> && $clients -le $limit ]]
  for arm in $arms; do
    db -c "TRUNCATE hp.driver_floor; INSERT INTO hp.driver_floor SELECT i,0 FROM generate_series(0,$clients-1) i; ANALYZE hp.driver_floor;"
    if [[ ${STAGE_QUIET:-0} == 1 ]]; then
      source bench/critical/quiet.zsh
      quiet_start raw "$clients" "$arm"
    fi
    uptime >>"$out/host.txt"
    jobs_list=()
    start=$EPOCHREALTIME
    if [[ $arm == pgbench ]]; then
      PGHOST=127.0.0.1 PGUSER=reader PGPASSWORD=$(<"$work/pass") pgbench -n -M prepared -j "$clients" -c "$clients" -T "$PG_SECONDS" -f "$work/floor.sql" >"$out/pgbench-$clients.txt"
    else
      cache=0
      reading=0
      if [[ $arm == read ]]; then reading=1; fi
      if [[ ${3:-} == paired && ${STAGE_PREPARED:-0} != 0 ]]; then cache=1; fi
      if [[ $arm == prepared ]]; then cache=1; fi
      for ((i=0; i<clients; i++)); do
        CLIENT_ID=$i PG_READ=$reading PG_CACHE=$cache "$work/app/floor" >"$out/$arm-$clients-$i.count" &
        jobs_list+=($!)
      done
      for job in $jobs_list; do wait "$job"; done
    fi
    elapsed=$(( EPOCHREALTIME-start ))
    if [[ $arm == pgbench ]]; then
      count=$(awk '/transactions actually processed/ {print $NF}' "$out/pgbench-$clients.txt")
      grep -q 'failed transactions: 0 ' "$out/pgbench-$clients.txt"
    else
      count=$(awk '{n+=$1} END{print n}' "$out/$arm-$clients-"*.count)
    fi
    if [[ $arm == read ]]; then
      awk 'NF!=1 || $1<=0 {exit 1}' "$out/$arm-$clients-"*.count
      [[ $(db -c 'SELECT sum(v) FROM hp.driver_floor') == 0 ]]
    else
      [[ $(db -c 'SELECT sum(v), count(*) FILTER (WHERE v>0) FROM hp.driver_floor') == "$count|$clients" ]]
    fi
    echo "$clients $arm $count $elapsed $((int(count/elapsed)))" | tee -a "$out/floor.txt"
  done
done
