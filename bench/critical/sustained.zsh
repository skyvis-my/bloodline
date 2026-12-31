set -euo pipefail
zmodload zsh/datetime
work=$1 out=$2 base=$3
[[ $PGHOST == "$work" && -f "$work/db/postmaster.pid" ]]
trap 'if [[ -n ${server:-} ]]; then kill "$server" || true; fi' EXIT
db() { psql -XqAt -v ON_ERROR_STOP=1 "$@"; }
db <<'SQL'
GRANT SELECT, UPDATE ON hp.projects TO reader;
GRANT INSERT ON hp.receipts,hp.audit,hp.outbox,hp.business_claims TO reader;
GRANT SELECT ON hp.business_claims TO reader;
INSERT INTO hp.grants(tenant,subject,resource,permission,enabled)
SELECT 'test'||(i%1024),'worker'||((i/1024)%4),'item'||i,'project.state.'||op,true
FROM generate_series(0,65535) i CROSS JOIN (VALUES ('read'),('write')) AS modes(op);
ANALYZE hp.grants;
SQL
echo 'clients operation seconds rps p50_us p95_us p99_us' >"$out/load.txt"
if [[ ${STAGE_LEAN:-0} == 1 ]]; then
  db -f examples/critical/maintenance/retire_legacy_pending.sql
fi
levels=(8 16 32)
pace=()
if [[ ${STAGE_SOAK:-0} == 1 ]]; then
  levels=(32)
  pace=(--rate 32/s)
fi
for clients in $levels; do
  STAGE_WORK="$work" CLIENTS=$clients blood run bench/critical/load.blood
  db <<'SQL'
TRUNCATE hp.projects,hp.receipts,hp.audit,hp.outbox,hp.business_claims;
INSERT INTO hp.projects(tenant,id) SELECT 'test'||(i%1024),'item'||i FROM generate_series(0,65535) i;
ANALYZE hp.projects;
SQL
  STAGE=full STAGE_LOAD=on "$work/app/server" >"$out/server-$clients.log" 2>&1 &
  server=$!
  sleep 0.2
  curl -fs --retry 3 --retry-connrefused --retry-delay 1 "$base/health" >/dev/null
  kill -0 "$server"
  for op in write read; do
    label=applied
    if [[ $op == read ]]; then label=confirmed; fi
    jobs_list=()
    start=$EPOCHREALTIME
    for ((i=0; i<clients; i++)); do
      curl -sS "${pace[@]}" -K "$work/$op-$i.cfg" >"$out/$clients-$op-$i.txt" &
      jobs_list+=($!)
    done
    for job in $jobs_list; do wait "$job"; done
    seconds=$(( EPOCHREALTIME - start ))
    files=("$out"/$clients-$op-*.txt)
    [[ $(grep -h "^{\"result\":\"$label\"} 200 " $files | wc -l) -eq 65536 ]] || { grep -hv "^{\"result\":\"$label\"} 200 " $files | head; exit 1; }
    LC_ALL=C sort -nk3 $files | awk -v c=$clients -v op=$op -v d=$seconds '{a[NR]=$3*1000000} END{if(NR!=65536)exit 1;print c,op,d,int(NR/d),a[32768],a[62260],a[64881]}' | tee -a "$out/load.txt"
  done
  db -c "SELECT count(*) FROM pg_stat_activity WHERE usename='reader' AND backend_type='client backend'" >"$out/connections-$clients.txt"
  kill "$server"; wait "$server" || true
  server=
  [[ $(db -c 'SELECT count(*),(SELECT count(*) FROM hp.receipts),(SELECT count(*) FROM hp.audit),(SELECT count(*) FROM hp.outbox),(SELECT count(*) FROM hp.business_claims) FROM hp.projects WHERE version=2 AND archived') == '65536|65536|65536|65536|65536' ]]
  db -c "select indexrelname,pg_relation_size(indexrelid),idx_scan from pg_stat_user_indexes where schemaname='hp' order by 1" >"$out/indexes-$clients.txt"
done

db -c "ANALYZE hp.outbox"
db -c "EXPLAIN (ANALYZE, BUFFERS) SELECT event_id, tenant, operation, resource, expected, generation FROM hp.outbox WHERE delivered=false AND quarantined=false AND event_id<>'' AND lease_until<=1 ORDER BY lease_until,event_id LIMIT 1" >"$out/dispatch.txt"
grep -q hp_delivery_pending "$out/dispatch.txt"
if [[ ${STAGE_LEAN:-0} == 1 ]]; then
  db -f examples/critical/maintenance/restore_legacy_pending.sql
  [[ $(db -c "SELECT indisvalid FROM pg_index WHERE indexrelid='hp.outbox_pending'::regclass") == t ]]
fi
