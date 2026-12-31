# Called only by run.sh against its disposable cluster.
set -eu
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
SELECT 'test'||i,'worker','item','project.state.'||op,true FROM generate_series(1,256) i CROSS JOIN (VALUES ('read'),('write')) AS modes(op);
ANALYZE hp.grants;
SQL
STAGE_WORK="$work" blood run bench/critical/workload.blood
echo 'round stage fill clients operation requests_per_second' >"$out/rates.txt"
for round in {1..4}; do
  stages=(core guard schema command borm full)
  fills=(100 80)
  if (( round % 2 == 0 )); then stages=(full borm command schema guard core); fills=(80 100); fi
  for stage in $stages; do
    STAGE=$stage "$work/app/server" >"$out/$stage.log" 2>&1 &
    server=$!
    sleep 0.1
    curl -fs --retry 3 --retry-connrefused --retry-delay 1 "$base/health" >/dev/null
    kill -0 "$server"
    for fill in $fills; do
      if [[ $stage != borm && $stage != full && $fill != 100 ]]; then continue; fi
      for clients in 1 4; do
        if [[ $stage == borm || $stage == full ]]; then
          db <<SQL
TRUNCATE hp.projects,hp.receipts,hp.audit,hp.outbox,hp.business_claims;
ALTER TABLE hp.projects SET (fillfactor=$fill);
INSERT INTO hp.projects(tenant,id) SELECT 'test'||i,'item' FROM generate_series(1,256) i;
ANALYZE hp.projects;
SQL
        fi
        for op in write read; do
          file="$out/$round-$stage-$fill-$clients-$op.txt"
          start=$EPOCHREALTIME
          curl -sS --parallel --parallel-max "$clients" -K "$work/$op.cfg" >"$file"
          elapsed=$(( EPOCHREALTIME - start ))
          label=applied
          if [[ $op == read ]]; then label=confirmed; fi
          [[ $(grep -c '^ 200 ' "$file") == 256 ]] || { sort "$file" | head; exit 1; }
          for i in {1..256}; do
            [[ $(<"$work/body-$i") == "{\"result\":\"$label\"}" ]] || exit 1
          done
          rm "$work"/body-*
          echo "$round $stage $fill $clients $op $((256.0 / elapsed))" >>"$out/rates.txt"
        done
        if [[ $stage == borm || $stage == full ]]; then
          [[ $(db -c 'SELECT count(*),(SELECT count(*) FROM hp.receipts),(SELECT count(*) FROM hp.audit),(SELECT count(*) FROM hp.outbox),(SELECT count(*) FROM hp.business_claims) FROM hp.projects WHERE version=2 AND archived') == '256|256|256|256|256' ]]
        fi
      done
    done
    kill "$server"; wait "$server" || true
    server=
  done
done
STAGE_RESULTS="$out" blood run bench/critical/report.blood
