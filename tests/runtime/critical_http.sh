#!/bin/sh
# Run only in the disposable Critical starter, using its restricted application role.
set -eu
root=$1
database=$2
cp "$root/tests/runtime/critical_operation.blood" hp/operation_check.blood
blood build hp.operation_check.main --dev -o operation-check
port=$(blood run "$root/tests/runtime/free_port.blood")
CRITICAL_TEST_PORT=$port ./operation-check >operation-server.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true' EXIT
trap 'exit 1' INT TERM
base="http://127.0.0.1:$port"
curl -fsS --retry 8 --retry-connrefused --retry-delay 1 --max-time 3 "$base/health" >/dev/null ||
    { cat operation-server.log; exit 1; }
kill -0 "$pid"

check_request() {
    expected=$1
    path=$2
    shift 2
    code=$(curl -sS --max-time 5 -o operation-body -w '%{http_code}' \
        -H 'Idempotency-Key: once' -H 'If-Match: "1"' -H 'Business-Id: order-17' \
        "$@" "$base/projects/item/state$path")
    [ "$code" = "$expected" ] || { echo "Expected $expected, got $code"; cat operation-body; exit 1; }
}

auth='Authorization: Bearer test-worker'
post() {
    expected_code=$1
    shift
    check_request "$expected_code" '' -H 'Content-Type: application/json' -d '{"archived":true}' "$@"
}
post 403
check_request 422 '' -H "$auth" -H 'Content-Type: application/json' -d '{"archived":true,"tenant":"other"}'
check_request 422 '/status?extra=true' -H "$auth"
check_request 413 /status -H "$auth" -X GET -d '{}'
post 200 -H "$auth"
grep -Fxq '{"result":"applied"}' operation-body
./operation-check
check_request 200 /status -H "$auth"
grep -Fxq '{"result":"confirmed"}' operation-body

# Both write replay and status must recheck grants before returning a receipt.
psql -Xq -v ON_ERROR_STOP=1 -d "$database" -c "
    UPDATE hp.grants SET enabled=false
    WHERE tenant='test' AND subject='worker' AND resource='item'
      AND permission IN ('project.state.read','project.state.write')"
post 403 -H "$auth"
check_request 403 /status -H "$auth"
echo "Verified HTTP write, worker replay, receipt status and revoked access"
