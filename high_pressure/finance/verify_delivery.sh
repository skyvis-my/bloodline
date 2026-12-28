#!/bin/sh
# Called inside verify.sh's disposable cluster. Use a separate consumer database
# so an acknowledgement cannot roll back together with an outbox update.
set -eu
ledger() { psql -XqAt -v ON_ERROR_STOP=1 -d delivery_test "$@"; }
consumer() { psql -XqAt -v ON_ERROR_STOP=1 -d consumer_test "$@"; }
createdb -T postgres delivery_test
createdb consumer_test
consumer -c 'CREATE TABLE accepted (tenant text, instruction text, PRIMARY KEY (tenant,instruction))'
[ "$(ledger -c "SELECT hp.approve('t','i','checker')")" = approved ]
[ "$(ledger -c "SELECT hp.post('t','i','maker','delivery')")" = posted ]

send_once() {
    job=$(ledger -v token="$1" -v seconds="$2" <<'SQL'
SET ROLE hp_worker;
SELECT * FROM hp.claim(:'token', :seconds);
SQL
    )
    [ "$job" = 't|i' ] || return 1
    consumer -v tenant="${job%|*}" -v instruction="${job#*|}" <<'SQL'
WITH applied AS (
    INSERT INTO accepted VALUES (:'tenant', :'instruction')
    ON CONFLICT DO NOTHING RETURNING 1
) SELECT count(*) FROM applied;
SQL
}

# The first process exits after the remote commit, without calling finish.
rc=0
(
    [ "$(send_once initial 1)" = 1 ] || exit 1
    exit 75
) || rc=$?
[ "$rc" = 75 ]
tries=0
until [ "$(ledger -c 'SELECT lease_until <= clock_timestamp() FROM hp.outbox')" = t ]; do
    tries=$((tries + 1))
    [ "$tries" -lt 50 ] || exit 1
    sleep 0.1
done
[ "$(send_once replacement 30)" = 0 ]
[ "$(ledger -c "SET ROLE hp_worker; SELECT hp.finish('t','i','initial')")" = f ]
[ "$(ledger -c "SET ROLE hp_worker; SELECT hp.finish('t','i','replacement')")" = t ]
[ "$(ledger -c 'SELECT attempts, generation, delivered_at IS NOT NULL FROM hp.outbox')" = '2|2|t' ]
[ "$(consumer -c 'SELECT count(*) FROM accepted')" = 1 ]
dropdb consumer_test
dropdb delivery_test
echo 'Worker exit after acknowledgement verified with two claims and one consumer effect'
