set -euo pipefail
zmodload zsh/datetime
work=$1 out=$2 base=$3
[[ $PGHOST == "$work" && -f "$work/db/postmaster.pid" ]]
trap 'if [[ -n ${server:-} ]]; then kill "$server" || true; fi' EXIT
db() { psql -XqAt -v ON_ERROR_STOP=1 "$@"; }
db <<'SQL'
CREATE EXTENSION pg_stat_statements;
GRANT SELECT, UPDATE ON hp.projects TO reader;
GRANT INSERT ON hp.receipts,hp.audit,hp.outbox,hp.business_claims TO reader;
GRANT SELECT ON hp.business_claims TO reader;
INSERT INTO hp.grants(tenant,subject,resource,permission,enabled)
SELECT 'test'||(i%1024),'worker'||((i/1024)%4),'item'||i,'project.state.'||op,true
FROM generate_series(0,4095) i CROSS JOIN (VALUES ('read'),('write')) AS modes(op);
ANALYZE hp.grants;
SQL
export STAGE_WORKERS=${STAGE_WORKERS:-20} STAGE_LOAD=on
[[ $STAGE_WORKERS == <2-40> ]]
if [[ ${STAGE_LEAN:-0} == 1 ]]; then
  db -f examples/critical/maintenance/retire_legacy_pending.sql
fi
curl_args=()
echo "client=blood-http isolated=${STAGE_ISOLATED:-0} active=${STAGE_ACTIVE:-0} unix=${STAGE_UNIX:-0} serial=${STAGE_SERIAL:-off} sequential=${STAGE_SEQUENTIAL:-0} local_pools=${STAGE_LOCAL:-0} pipeline=${STAGE_PIPELINE:-1} dedicated=${STAGE_DEDICATED:-0} workers=$STAGE_WORKERS lean=${STAGE_LEAN:-0} trace=${STAGE_TRACE:-0} single=${STAGE_SINGLE:-0}" >>"$out/host.txt"
echo "round clients stage op rps mean_us p50_us p95_us p99_us" >"$out/low.txt"
levels=(1 2 4 8 16)
if [[ ${STAGE_SEQUENTIAL:-0} == 1 ]]; then
  [[ ${STAGE_PIPELINE:-1} == 1 && ${STAGE_TRACE:-0} == 0 ]] || exit 2
  levels=(1)
  export STAGE_FULL_ONLY=1
fi
if [[ ${STAGE_TRACE:-0} == 1 ]]; then levels=(1); export STAGE_SERIAL=on; fi
for clients in $levels; do

  rounds=(1 2)
  if [[ ${STAGE_ISOLATED:-0} == 1 ]]; then rounds=(1 2 3 4 5 6); fi
  for round in $rounds; do
    stages=(core guard schema command borm full)
    if [[ $round == 2 ]]; then stages=(full borm command schema guard core); fi
    if [[ ${STAGE_TRACE:-0} == 1 || ${STAGE_FULL_ONLY:-0} == 1 ]]; then stages=(full); fi
    if [[ ${STAGE_SINGLE:-0} == 1 && ${STAGE_SEQUENTIAL:-0} != 1 && ${STAGE_TRACE:-0} != 1 ]]; then
      if [[ $round == 1 ]]; then stages=(three $stages); else stages=($stages three); fi
    fi
    if (( round % 2 )); then stages=(raw $stages); else stages=($stages raw); fi
    for stage in $stages; do
      prefix="$out/$round-$clients-$stage"
      if [[ $stage == three || $stage == borm || $stage == full || $stage == raw ]]; then
        db <<'SQL'
TRUNCATE hp.projects,hp.receipts,hp.audit,hp.outbox,hp.business_claims;
INSERT INTO hp.projects(tenant,id) SELECT 'test'||(i%1024),'item'||i FROM generate_series(0,4095) i;
ANALYZE hp.projects;
SQL
      fi
      if [[ ${STAGE_QUIET:-0} == 1 ]]; then
        source bench/critical/quiet.zsh
        quiet_start "$round" "$clients" "$stage"
      fi
      if [[ $stage != raw ]]; then
        if [[ ${STAGE_UNIX:-0} == 1 ]]; then
          export STAGE_SOCKET="$work/http-$round.sock"
          curl_args=(--unix-socket "$STAGE_SOCKET")
        fi
        if [[ $stage == three ]]; then
          STAGE=full STAGE_SINGLE=0 "$work/app/server" >"$prefix.log" 2>&1 &
        else
          STAGE=$stage "$work/app/server" >"$prefix.log" 2>&1 &
        fi
        server=$!
        sleep 0.15
        curl "${curl_args[@]}" -fs --retry 3 --retry-connrefused --retry-delay 1 "$base/health" >/dev/null
        kill -0 "$server"
        # Let PostgreSQL publish the startup permission probe before reset.
        if [[ ${STAGE_UNIX:-0} == 1 ]]; then sleep 1.1; fi
      fi
      for op in write read; do
        db -c 'SELECT pg_stat_statements_reset()' >/dev/null
        jobs_list=()
        start=$EPOCHREALTIME
        for ((i=0;i<clients;i++)); do
          if [[ $stage == raw ]]; then
            PG_OP=$op CLIENTS=$clients CLIENT_ID=$i "$work/app/matched" >"$prefix-$op-$i.txt" &
          else
            PG_OP=$op CLIENTS=$clients CLIENT_ID=$i "$work/app/http_load" >"$prefix-$op-$i.txt" &
          fi
          jobs_list+=($!)
        done
        for job in $jobs_list; do wait "$job"; done
        elapsed=$((EPOCHREALTIME-start))
        LC_ALL=C sort -n "$prefix-$op-"*.txt | awk -v d=$elapsed -v cols="$round $clients $stage $op" '
          {if(NF!=3||$1<=0||$3<=$2)bad++;a[NR]=$1/1000}
          {sum+=a[NR]}
          END{if(bad||NR!=4096)exit 1;print cols,int(NR/d),int(sum/NR),a[2048],a[3892],a[4056]}' >>"$out/low.txt"
        # Exclude the first 1/16 per client, retaining scheduling and idle gaps.
        awk -v c=$clients -v cols="$round $clients $stage $op" '
          FNR>256/c {if(!n||$2<lo)lo=$2;if($3>hi)hi=$3;n++}
          END{if(n!=3840||hi<=lo)exit 1; print cols,int(n*1e9/(hi-lo))}' "$prefix-$op-"*.txt >>"$out/steady.txt"
        db -c "SELECT calls,round(total_plan_time::numeric,3),round(total_exec_time::numeric,3),wal_bytes,replace(query,chr(10),' ') FROM pg_stat_statements WHERE userid='reader'::regrole ORDER BY total_exec_time DESC" >"$prefix-$op.sqlstats"
      done
      # Untimed probes. Each must leave the five durable counts unchanged.
      if [[ $stage == full || $stage == borm ]]; then
        probe() {
          local code
          code=$(curl "${curl_args[@]}" -sS --max-time 5 -o "$prefix-$1.json" -w '%{http_code}' \
            -H 'Authorization: Bearer test-worker' -H 'X-Bench-Tenant: test0' \
            -H 'X-Bench-Worker: worker0' -H "Idempotency-Key: $2" \
            -H "Business-Id: $3" -H "If-Match: \"$4\"" \
            -H 'Content-Type: application/json' -d "{\"archived\":$5}" "$base/projects/item0/state")
          print "$1 $code" >>"$prefix-checks.txt"
          [[ $code == $6 ]]
        }
        probe stale stale-check stale-check 1 false 412
        probe replay k0 b0 1 true 200
        grep -Fxq '{"result":"replayed"}' "$prefix-replay.json"
        probe mismatch k0 b0 1 false 409
        probe duplicate new-key b0 2 false 409
        db -c "UPDATE hp.grants SET enabled=false WHERE tenant='test0' AND resource='item0'"
        probe denied k0 b0 1 true 403
        db -c "UPDATE hp.grants SET enabled=true WHERE tenant='test0' AND resource='item0'"
        # Cause a real outbox failure after the update, without affecting timed work.
        db -c "ALTER TABLE hp.outbox ADD CONSTRAINT reject_test_event CHECK (resource <> 'item0') NOT VALID"
        probe evidence no-event no-event 2 false 500
        db -c 'ALTER TABLE hp.outbox DROP CONSTRAINT reject_test_event'
      fi
      if [[ $stage == three || $stage == borm || $stage == full || $stage == raw ]]; then
        [[ $(db -c 'SELECT count(*),(SELECT count(*) FROM hp.receipts),(SELECT count(*) FROM hp.audit),(SELECT count(*) FROM hp.outbox),(SELECT count(*) FROM hp.business_claims) FROM hp.projects WHERE version=2 AND archived') == '4096|4096|4096|4096|4096' ]]
      fi
      if [[ $stage == full && $clients == 1 ]] && (( round % 2 )); then
        if [[ ${STAGE_SINGLE:-0} == 1 ]]; then
          db -f bench/critical/deadline.sql >"$prefix-deadline.txt"
          [[ $(<"$prefix-deadline.txt") == $'expired\n4096|4096|4096|4096|4096' ]]
        fi
        # Race two restores without a business ID. Only one may commit.
        probe first restore "" 2 false 200 &
        first=$!
        probe second restore "" 2 false 200 &
        second=$!
        wait "$first"
        wait "$second"
        grep -Fxq '{"result":"applied"}' "$prefix-first.json" "$prefix-second.json"
        grep -Fxq '{"result":"replayed"}' "$prefix-first.json" "$prefix-second.json"
        [[ $(db -c "SELECT count(*),(SELECT count(*) FROM hp.receipts),(SELECT count(*) FROM hp.audit),(SELECT count(*) FROM hp.outbox),(SELECT count(*) FROM hp.business_claims) FROM hp.projects WHERE id='item0' AND version=3 AND NOT archived") == '1|4097|4097|4097|4096' ]]
      fi
      if [[ $stage != raw ]]; then
        kill "$server"; wait "$server" || true
        server=
      fi
    done
    # Compare PostgreSQL's observed statements and counts, including BEGIN and COMMIT.
    # A reused prepared grant can retain literal LIMIT 1 after stats reset.
    for op in write read; do
      expected=4
      if [[ $op == write ]]; then
        expected=3
        if [[ ${STAGE_SINGLE:-0} == 1 ]]; then expected=1; fi
      fi
      if [[ ${STAGE_SINGLE:-0} == 1 && ${STAGE_SEQUENTIAL:-0} != 1 && ${STAGE_TRACE:-0} != 1 && $op == write ]]; then
        awk -F'|' '$1!=4096 {bad++} END{if(bad||NR!=3)exit 1}' "$out/$round-$clients-three-write.sqlstats"
      fi
      for arm in raw full; do
        awk -F'|' -v expected="$expected" '$1!=4096 {bad++} {sub(/LIMIT 1 FOR SHARE$/, "LIMIT $6 FOR SHARE", $5);print $5} END{if(bad||NR!=expected)exit 1}' \
          "$out/$round-$clients-$arm-$op.sqlstats" | LC_ALL=C sort >"$work/$arm.statements"
      done
      diff -u "$work/raw.statements" "$work/full.statements"
    done
  done
done
