# Sourced by run.sh against its freshly seeded loopback fixture.
check() {
    expected=$1 token=$2 path=$3
    shift 3
    http_code=$(curl -sS --noproxy '*' --max-time 5 -D "$work/headers" -o "$work/body" -w '%{http_code}' \
        -H "Authorization: Bearer $token" "$@" "$base/bank/$path")
    if [ "$http_code" != "$expected" ]; then
        printf '%s expected %s, got %s\n' "$path" "$expected" "$http_code" >&2
        cat "$work/body" >&2
        exit 1
    fi
    grep -qi '^Cache-Control: no-store' "$work/headers"
}
post() { check "$1" "$2" "$3" -X POST -H "Idempotency-Key: $4"; }
balance() {
    check 200 "$BANK_MAKER" balance/alice
    [ "$(tr -d ' ' < "$work/body")" = "{\"posted\":$1,\"available\":$2}" ]
}
check 403 invalid balance/alice
check 403 "$BANK_MAKER" balance/alice -H "Authorization: Bearer $BANK_CHECKER"
check 403 "$BANK_CHECKER" balance/alice
check 403 "$BANK_MAKER" reconcile
check 422 "$BANK_MAKER" hold/alice/bob/MYR/100 -X POST
check 422 "$BANK_MAKER" hold/alice/bob/MYR/100 -X POST -H 'Idempotency-Key: a' -H 'Idempotency-Key: b'
post 422 "$BANK_MAKER" hold/alice/bob/USD/100 currency
post 422 "$BANK_MAKER" hold/alice/bob/MYR/01 decimal
post 403 "$BANK_AUDITOR" hold/alice/bob/MYR/100 role
balance 100000 100000
post 200 "$BANK_MAKER" propose/alice/bob/MYR/500 proposal
post 403 "$BANK_MAKER" transfer/proposal debit
post 403 "$BANK_MAKER" approve/proposal sign
post 200 "$BANK_CHECKER" approve/proposal sign
# A valid maker cannot spend an approval after the checker loses access.
psql -Xq -v ON_ERROR_STOP=1 -c "UPDATE controls.roles SET can_check=false WHERE actor='checker'"
post 403 "$BANK_CHECKER" approve/proposal sign
post 403 "$BANK_MAKER" transfer/proposal debit
balance 100000 100000
[ "$(psql -XAtqc "SELECT consumed FROM controls.requests WHERE request_id='proposal'")" = f ]
psql -Xq -v ON_ERROR_STOP=1 -c "UPDATE controls.roles SET can_check=true WHERE actor='checker'"
post 200 "$BANK_MAKER" transfer/proposal debit
post 200 "$BANK_MAKER" transfer/proposal debit
post 403 "$BANK_MAKER" transfer/proposal duplicate
balance 99500 99500
post 200 "$BANK_CHECKER" reverse/debit undo
post 409 "$BANK_CHECKER" reverse/debit second
balance 100000 100000
post 200 "$BANK_MAKER" hold/alice/bob/MYR/100 reserve
post 409 "$BANK_MAKER" hold/alice/bob/MYR/101 reserve
post 409 "$BANK_MAKER" hold/alice/bob/MYR/100000 over
balance 100000 99900
post 200 "$BANK_MAKER" release/reserve cancel
post 409 "$BANK_CHECKER" settle/reserve closed
post 200 "$BANK_MAKER" hold/alice/bob/MYR/900 pending
post 200 "$BANK_CHECKER" settle/pending paid
post 200 "$BANK_CHECKER" settle/pending paid
post 409 "$BANK_MAKER" release/pending late
balance 99100 99100
check 200 "$BANK_AUDITOR" reconcile
[ "$(psql -XAtqc "SELECT ledger.balance('demo','MYR','bob'),count(*) FROM ledger.journal")" = '900|4' ]

# Revoke each principal after success. Stored receipts must not bypass current access.
psql -Xq -v ON_ERROR_STOP=1 -c 'UPDATE controls.roles SET can_make=false,can_check=false'
post 403 "$BANK_MAKER" transfer/proposal debit
post 403 "$BANK_CHECKER" settle/pending paid
psql -Xq -v ON_ERROR_STOP=1 <<'SQL'
UPDATE controls.roles SET can_make=actor='maker',can_check=actor='checker';
CREATE FUNCTION banking.delay_receipt() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_sleep(3);
    RETURN NEW;
END $$;
CREATE TRIGGER delay_receipt BEFORE INSERT ON banking.receipts
    FOR EACH ROW EXECUTE FUNCTION banking.delay_receipt();
SQL
post 503 "$BANK_MAKER" hold/alice/bob/MYR/20 uncertain
[ "$(cat "$work/body")" = outcome_unknown ]
psql -Xq -v ON_ERROR_STOP=1 -c 'DROP TRIGGER delay_receipt ON banking.receipts'
balance 99100 99100
post 200 "$BANK_MAKER" hold/alice/bob/MYR/20 uncertain
balance 99100 99080

# The caller stops listening while PostgreSQL is completing a real settlement.
# Wait for its receipt before retrying so a fresh execution cannot pass this check.
psql -Xq -v ON_ERROR_STOP=1 <<'SQL'
CREATE OR REPLACE FUNCTION banking.delay_receipt() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
    PERFORM pg_sleep(0.8);
    RETURN NEW;
END $$;
CREATE TRIGGER delay_receipt BEFORE INSERT ON banking.receipts
    FOR EACH ROW EXECUTE FUNCTION banking.delay_receipt();
SQL
client_status=0
curl -s --noproxy '*' --max-time 0.3 -X POST -H "Authorization: Bearer $BANK_CHECKER" \
    -H 'Idempotency-Key: lost-reply' "$base/bank/settle/uncertain" -o /dev/null || client_status=$?
[ "$client_status" = 28 ]
psql -Xq -v ON_ERROR_STOP=1 -c 'DROP TRIGGER delay_receipt ON banking.receipts'
[ "$(psql -XAtqc "SELECT count(*) FROM banking.receipts WHERE command_key='lost-reply'")" = 1 ]
balance 99080 99080
post 200 "$BANK_CHECKER" settle/uncertain lost-reply
balance 99080 99080
[ "$(psql -XAtqc "SELECT ledger.balance('demo','MYR','bob'),count(*) FROM ledger.journal")" = '920|5' ]
check 200 "$BANK_AUDITOR" reconcile
echo 'Banking wire checks passed'
