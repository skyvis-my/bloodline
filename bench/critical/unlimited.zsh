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
duration=${STAGE_SECONDS:-60}
[[ $duration == <1-600> ]]
default_workers=32
if [[ ${STAGE_WRITE_HEAVY:-0} == 1 ]]; then default_workers=20; fi
export STAGE_WORKERS=${STAGE_WORKERS:-$default_workers}
if [[ ${STAGE_LEAN:-0} == 1 ]]; then
  db -f examples/critical/maintenance/retire_legacy_pending.sql
fi
echo "workers=$STAGE_WORKERS lean=${STAGE_LEAN:-0} seconds=$duration write_heavy=${STAGE_WRITE_HEAVY:-0}" >"$out/settings.txt"
echo 'clients op seconds valid invalid goodput p50_us p95_us p99_us' >"$out/results.txt"
drive() {
  local template=$(<"$work/$op-$1.cfg")
  local version=1 flag=true cfg
  while (( EPOCHREALTIME < deadline )); do
    cfg=${template//VERSION/$version}
    print -r -- "${cfg//FLAG/$flag}" | curl -sS -K - || return 1
    if [[ $op == write ]]; then
      (( ++version ))
      if [[ $flag == true ]]; then flag=false; else flag=true; fi
    fi
  done
}
levels=(64 128)
ops=(write read)
if [[ ${STAGE_WRITES_ONLY:-0} == 1 ]]; then
  levels=(128 192)
  ops=(write)
fi
for clients in $levels; do
  STAGE_UNLIMITED=1 STAGE_WORK="$work" CLIENTS=$clients blood run bench/critical/load.blood
  rows=$((clients*256))
  db <<SQL
TRUNCATE hp.projects,hp.receipts,hp.audit,hp.outbox,hp.business_claims;
INSERT INTO hp.projects(tenant,id) SELECT 'test'||(i%1024),'item'||i FROM generate_series(0,$rows-1) i;
ANALYZE hp.projects;
SQL
  STAGE=full STAGE_LOAD=on "$work/app/server" >"$out/server-$clients.log" 2>&1 &
  server=$!
  sleep 0.3
  curl -fs --retry 3 --retry-connrefused --retry-delay 1 "$base/health" >/dev/null
  kill -0 "$server"
  for op in $ops; do
    label=applied
    if [[ $op == read ]]; then label=confirmed; fi
    jobs_list=()
    start=$EPOCHREALTIME
    deadline=$((start+duration))
    for ((i=0; i<clients; i++)); do
      drive "$i" >"$out/$clients-$op-$i.txt" &
      jobs_list+=($!)
    done
    for job in $jobs_list; do wait "$job"; done
    seconds=$(( EPOCHREALTIME - start ))
    files=("$out"/$clients-$op-*.txt)
    LC_ALL=C awk -v body="{\"result\":\"$label\"}" -v c=$clients -v op=$op -v d=$seconds '
      $1==body && $2==200 && NF==3 {n++; hist[int($3*1000000+0.5)]++; next}
      {bad++; errors[$(NF-1)]++}
      END {
        for(code in errors) print code,errors[code] > "/dev/stderr"
        if(n==0)exit 1
        for(i=0; i<=5000000; i++){
          if(!(i in hist))continue
          seen+=hist[i]
          if(!p50 && seen>=n*.50)p50=i
          if(!p95 && seen>=n*.95)p95=i
          if(seen>=n*.99)break
        }
        print c,op,d,n,bad+0,int(n/d),p50,p95,i
      }' $files | tee -a "$out/results.txt"
    if [[ $op == write ]]; then writes=$(tail -1 "$out/results.txt" | cut -d' ' -f4); fi
  done
  kill "$server"; wait "$server" || true
  server=
  db -c 'SELECT sum(version-1),count(*) FILTER (WHERE archived <> (version%2=0)),(SELECT count(*) FROM hp.receipts),(SELECT count(*) FROM hp.audit),(SELECT count(*) FROM hp.outbox),(SELECT count(*) FROM hp.business_claims) FROM hp.projects' >"$out/evidence-$clients.txt"
  [[ $(<"$out/evidence-$clients.txt") == "$writes|0|$writes|$writes|$writes|$writes" ]]
done
awk -v expected=$((1+${#levels}*${#ops})) 'NR>1 && $5!=0 {exit 1} END{if(NR!=expected)exit 1}' "$out/results.txt"
