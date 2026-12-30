#!/bin/sh
# Run in the disposable cluster prepared by extensions/borm/verify.sh.
set -eu
root=$1
work=$2
cli=$root/bloodline-cli
database=example_units
createdb "$database"
export BORM_DB_URL="postgresql://$PGUSER:$PGPASSWORD@127.0.0.1:$PGPORT/$database?sslmode=disable"
export HP_DATABASE_URL="postgresql://hp_app:$PGPASSWORD@127.0.0.1:$PGPORT/$database?sslmode=disable"
db() { psql -XqAt -v ON_ERROR_STOP=1 -d "$database" "$@"; }

"$cli" new "$work/units" --with borm
cd "$work/units"
blood pkg fetch --frozen
cmp borm.rev "$root/extensions/borm/borm.rev"
runtime_rev=$(sed -n 's/.*rev: "\([a-f0-9]*\)".*/\1/p' store/package.blood | sort -u)
test "${#runtime_rev}" = 40
grep -q "$runtime_rev" package.lock
"$cli" add entity stock units:i64 frozen:bool label:str
if "$cli" add entity stock amount:i64; then exit 1; fi
if "$cli" add entity invalid tenant:str; then exit 1; fi
"$cli" add slice warehouse/stock
"$cli" add command warehouse/stock reserve
"$cli" verify warehouse/stock
"$cli" explain warehouse/stock >explain.md
grep -q 'Model store/entity_stock.blood' explain.md
grep -q 'No repository execution call' explain.md
if grep -nE '(^|[^"a-zA-Z_])(pg\.|sql\.(pg|tx|query|exec|Db\.)|sql")' store/*.blood; then exit 1; fi
"$cli" migrate plan --json >preview.json || { cat preview.json; exit 1; }
test "$(db -c "select to_regclass('hp.bl_operations') is null")" = t
"$cli" migrate apply --json >first.json || { cat first.json; exit 1; }
"$cli" migrate apply --json >again.json || { cat again.json; exit 1; }
"$cli" migrate status --json >status.json
grep -q '"count": 0' again.json
cp "$root/tests/runtime/work_check.blood" api/
blood build api.work_check.main -o work-check
db <<'SQL'
GRANT USAGE ON SCHEMA hp TO hp_api;
GRANT SELECT, UPDATE ON hp.bl_operations, hp.entity_stock TO hp_api;
GRANT SELECT, INSERT, UPDATE ON hp.bl_outbox TO hp_api;
GRANT SELECT, INSERT ON hp.bl_receipts TO hp_api;
GRANT INSERT ON hp.bl_audit TO hp_api;
GRANT SELECT, UPDATE (lock_token) ON hp.bl_grants TO hp_api;
INSERT INTO hp.bl_operations(tenant,workspace,action,root,model,resources,policy)
VALUES ('1','shop',3,2,'stock','[2,9]',1);
INSERT INTO hp.bl_grants(tenant,workspace,action,root,actor,lane,policy,ceiling,expires,enabled)
SELECT '1','shop',3,2,n,case when n=4 then 'deliver' when n=5 then 'read' else 'write' end,1,10,4102444800,true
FROM generate_series(1,5) n;
INSERT INTO hp.entity_stock(tenant,workspace,id,units,frozen,label)
VALUES ('1','shop',2,10,false,'a'),('1','shop',9,0,false,'b'),('2','shop',9,77,false,'c');
ALTER TABLE hp.entity_stock ADD CONSTRAINT fail_last CHECK (id <> 9 OR units <> 4);
SQL
values_now() { db -c "select string_agg(units::text,',' order by tenant,id) from hp.entity_stock"; }
./work-check rollback
test "$(values_now)" = 10,0,77
test "$(db -c 'select count(*) from hp.bl_receipts')" = 0
db -c 'ALTER TABLE hp.entity_stock DROP CONSTRAINT fail_last'
./work-check reserve
test "$(values_now)" = 6,4,77
test "$(db -c "select stage from hp.bl_outbox")" = pending
db -c "UPDATE hp.bl_grants SET enabled=false WHERE actor=2"
./work-check revoked
db -c 'UPDATE hp.bl_outbox SET due=0'
./work-check restart
test "$(values_now)" = 10,0,77
test "$(db -c "select count(*) from hp.bl_audit where decision='declined'")" = 1
db <<'SQL'
TRUNCATE hp.bl_outbox,hp.bl_receipts;
UPDATE hp.bl_operations SET version=1;
UPDATE hp.bl_grants SET enabled=true WHERE actor=2;
SQL
./work-check race & first=$!
./work-check race & second=$!
wait "$first"
wait "$second"
test "$(values_now)" = 6,4,77
test "$(db -c 'select count(*) from hp.bl_receipts')" = 1
test "$(db -c 'select count(*) from hp.bl_outbox')" = 1
db <<'SQL'
INSERT INTO hp.bl_receipts
SELECT '1','shop',3,2,2,n,n,1,repeat('a',64) FROM generate_series(100,10100) n;
INSERT INTO hp.bl_outbox(tenant,workspace,action,root,business,payload,stage,confirmed)
SELECT '1','shop',3,2,n,CASE WHEN n=100 THEN 'bad' ELSE '4' END,
       CASE WHEN n<102 THEN 'ready' ELSE 'confirmed' END,n>=102 FROM generate_series(100,10100)n;
ANALYZE hp.bl_outbox;
BEGIN;
SELECT business FROM hp.bl_outbox WHERE business=11 FOR UPDATE;
\! ./work-check skip && touch skip-ok
ROLLBACK;
SQL
test -f skip-ok
test "$(db -c 'select stage from hp.bl_outbox where business=100')" = review
db -c "EXPLAIN (ANALYZE, BUFFERS, COSTS OFF) SELECT * FROM hp.bl_outbox
  WHERE tenant='1' AND workspace='shop' AND action=3 AND root=2 AND stage IN ('ready','pending')
  AND due<=10 ORDER BY due,business LIMIT 1 FOR UPDATE SKIP LOCKED" >plan.txt
grep 'bl_due' plan.txt
db <<'SQL'
UPDATE hp.bl_outbox SET stage='review' WHERE business=11;
INSERT INTO hp.bl_grants(tenant,workspace,action,root,actor,lane,policy,expires,enabled)
SELECT '1','shop',3,2,n,'review',1,4102444800,true FROM unnest(ARRAY[2,6]) n;
SQL
./work-check review
test "$(values_now)" = 10,0,77
test "$(db -c "select actor from hp.bl_audit where decision='resolved-declined'")" = 6
echo "Verified normalized Borm storage, live authorization, rollback, adapter parity, restart, compensation and concurrent replay"
