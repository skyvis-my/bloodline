# Sourced from the native verifier in a fresh cluster. No real provider
# credentials or remote hosts are used by any of these processes.
mock_port=${MARKET_MOCK_PORT:-18662}
check_port MARKET_MOCK_PORT "$mock_port"
mock_base="http://127.0.0.1:$mock_port"
commerce_blood build storefront.mock_provider.main --release -o "$work/receiver"
PGPASSWORD= MARKET_MOCK_PORT="$mock_port" "$work/receiver" >"$work/requests" &
mock_pid=$!
curl -fs --retry 6 --retry-connrefused --retry-delay 1 --max-time 3 "$mock_base/ready" >/dev/null
kill -0 "$mock_pid"

provider_proof() {
    psql -Xq -v ON_ERROR_STOP=1 -f "native/worker/checks/$1.sql"
}
deliver() {
    PGPASSWORD= MARKET_WORKER_URL="$worker_url" MARKET_WORKER_PHASE=deliver "$work/worker"
}
# Only explicit loopback test mode may relax HTTPS and global-address policy.
if PGPASSWORD= MARKET_WORKER_URL="$worker_url" MARKET_WORKER_PHASE=validate \
    MARKET_EMAIL_PROVIDER_URL="$mock_base/email" MARKET_EMAIL_PROVIDER_TOKEN=fixture-email \
    "$work/worker" >"$work/invalid-provider" 2>&1; then
    echo 'Unexpected cleartext endpoint outside test mode' >&2
    exit 1
fi
grep -q 'Invalid EMAIL provider configuration' "$work/invalid-provider"
if PGPASSWORD= MARKET_WORKER_URL="$worker_url" MARKET_WORKER_PHASE=validate \
    MARKET_EMAIL_PROVIDER_KIND=resend MARKET_EMAIL_FROM=orders@example.invalid \
    MARKET_EMAIL_PROVIDER_URL=https://example.invalid/emails MARKET_EMAIL_PROVIDER_TOKEN=fixture-resend \
    "$work/worker" >"$work/invalid-provider" 2>&1; then
    echo 'Unexpected custom Resend origin' >&2
    exit 1
fi
grep -q 'Invalid EMAIL provider configuration' "$work/invalid-provider"
validate_stripe() {
    PGPASSWORD= MARKET_WORKER_URL="$worker_url" MARKET_WORKER_PHASE=validate \
        MARKET_PAYMENT_PROVIDER_KIND=stripe MARKET_PAYMENT_PROVIDER_URL="$1" \
        MARKET_PAYMENT_PROVIDER_TOKEN="$2" "$work/worker"
}
validate_stripe https://api.stripe.com sk_test_fixture
validate_stripe https://api.stripe.com rk_test_fixture
if validate_stripe https://api.stripe.com sk_live_fixture >"$work/invalid-provider" 2>&1 ||
    validate_stripe https://example.invalid sk_test_fixture >"$work/invalid-provider" 2>&1; then
    echo 'Unexpected live Stripe key or untrusted Stripe origin' >&2
    exit 1
fi
grep -q 'Invalid PAYMENT provider configuration' "$work/invalid-provider"
provider_proof provider
provider_proof provider_prepare
deliver
provider_proof provider_disabled
(
    export MARKET_PROVIDER_TEST=true
    export MARKET_EMAIL_PROVIDER_URL="$mock_base/email" MARKET_EMAIL_PROVIDER_TOKEN=fixture-email
    export MARKET_WEBHOOK_PROVIDER_URL="$mock_base/webhook" MARKET_WEBHOOK_PROVIDER_TOKEN=fixture-webhook
    deliver
    provider_proof provider_verify
    deliver
    provider_proof provider_retried
)
(
    export MARKET_PROVIDER_TEST=true MARKET_EMAIL_PROVIDER_KIND=resend MARKET_EMAIL_FROM=orders@example.invalid
    export MARKET_EMAIL_PROVIDER_URL="$mock_base/emails" MARKET_EMAIL_PROVIDER_TOKEN=fixture-resend
    provider_proof resend_prepare
    deliver
    provider_proof resend_verify
)
echo 'Verified Resend and generic notification provider delivery on loopback'

commerce_blood build storefront.provider_payment_trial.main --release -o "$work/payment-test"
payment_phase() {
    PGPASSWORD= MARKET_PAYMENT_PHASE="$1" "$work/payment-test"
}
payment_proof() {
    psql -Xq -v ON_ERROR_STOP=1 -f "native/payments/checks/$1.sql"
}
payment_session() {
    psql -XAtq -v ON_ERROR_STOP=1 -v ref="$1" <<'SQL'
SELECT session_id FROM provider_payment.outbox
WHERE operation='capture' AND payload->>'payment_reference'=:'ref';
SQL
}
(
    payment_phase disabled
    export MARKET_PROVIDER_TEST=true
    export MARKET_PAYMENT_PROVIDER_URL="$mock_base/payment" MARKET_PAYMENT_PROVIDER_TOKEN=fixture-payment
    psql -Xq -v ON_ERROR_STOP=1 -c 'SELECT provider_payment.enable()'
    payment_phase stripe-disabled
    payment_phase prepare
    MARKET_PAYMENT_RECOVER_SESSION=$(payment_session recover)
    MARKET_PAYMENT_DECLINE_SESSION=$(payment_session decline)
    MARKET_PAYMENT_RETRY_SESSION=$(payment_session retry)
    export MARKET_PAYMENT_RECOVER_SESSION MARKET_PAYMENT_DECLINE_SESSION MARKET_PAYMENT_RETRY_SESSION
    payment_proof fault
    deliver
    payment_phase interrupted
    payment_proof reclaim_capture
    deliver
    payment_phase capture
    deliver
    payment_phase refund-interrupted
    payment_proof reclaim_refund
    deliver
    payment_phase settled
    payment_proof verify
    psql -XqAt -v ON_ERROR_STOP=1 -f native/payments/reconciliation/monitor.sql
    psql -Xq -v ON_ERROR_STOP=1 -f native/payments/reconciliation/check.sql
)
psql -Xq -v ON_ERROR_STOP=1 -f native/checks/storage.sql
blood run checks/provider_keys.blood -- "$work/requests"
. ./native/providers/checks/stripe.sh
