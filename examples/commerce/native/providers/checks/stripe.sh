# Reuse the synthetic provider trial against Stripe-shaped loopback responses.
kill "$mock_pid"
wait "$mock_pid" 2>/dev/null || true
mock_pid=
commerce_blood build storefront.stripe_mock.main --release -o "$work/stripe-receiver"

stripe_proof() {
    psql -Xq -v ON_ERROR_STOP=1 -v recover_reference=pi_Recover -v decline_reference=pi_Decline \
        -v retry_reference=pi_Retry -f "native/payments/checks/$1.sql"
}
stripe_fixture() {
    psql -XAtq -v ON_ERROR_STOP=1 -c "SELECT $1 FROM provider_payment.outbox
        WHERE operation='authorize'"
}

psql -Xq -v ON_ERROR_STOP=1 -c "SELECT provider_payment.enable('stripe')"
payment_phase stripe-prepare
MARKET_STRIPE_TENANT=$(stripe_fixture tenant)
MARKET_STRIPE_ORDER=$(stripe_fixture order_id)
MARKET_STRIPE_COLLECTION=$(stripe_fixture collection_id)
MARKET_STRIPE_AUTHORIZATION_KEY=$(stripe_fixture id)
export MARKET_STRIPE_ORDER MARKET_STRIPE_COLLECTION MARKET_STRIPE_AUTHORIZATION_KEY
PGPASSWORD= MARKET_MOCK_PORT="$mock_port" MARKET_STRIPE_TENANT="$MARKET_STRIPE_TENANT" \
    "$work/stripe-receiver" >"$work/stripe-requests" &
mock_pid=$!
curl -fs --retry 6 --retry-connrefused --retry-delay 1 --max-time 3 "$mock_base/ready" >/dev/null
kill -0 "$mock_pid"

(
    export MARKET_PROVIDER_TEST=true MARKET_PAYMENT_PROVIDER_KIND=stripe
    export MARKET_PAYMENT_PROVIDER_URL="$mock_base" MARKET_PAYMENT_PROVIDER_TOKEN=fixture-stripe
    psql -Xq -v ON_ERROR_STOP=1 -f native/providers/checks/stripe_authorization_fault.sql
    deliver
    payment_phase stripe-pending
    psql -Xq -v ON_ERROR_STOP=1 -c "UPDATE provider_payment.outbox
        SET available_at=clock_timestamp() WHERE operation='authorize'"
    deliver
    payment_phase stripe-pending
    psql -Xq -v ON_ERROR_STOP=1 -c "UPDATE provider_payment.outbox
        SET available_at=clock_timestamp(), first_attempt_at=clock_timestamp()-interval '25 hours'
        WHERE operation='authorize'"
    deliver
    psql -Xq -v ON_ERROR_STOP=1 -f native/providers/checks/stripe_authorization_settled.sql
    payment_phase stripe-authorized
    MARKET_PAYMENT_RECOVER_SESSION=$(payment_session pi_Recover)
    MARKET_PAYMENT_DECLINE_SESSION=$(payment_session pi_Decline)
    MARKET_PAYMENT_RETRY_SESSION=$(payment_session pi_Retry)
    export MARKET_PAYMENT_RECOVER_SESSION MARKET_PAYMENT_DECLINE_SESSION MARKET_PAYMENT_RETRY_SESSION
    stripe_proof fault
    deliver
    payment_phase interrupted
    stripe_proof reclaim_capture
    deliver
    payment_phase capture
    deliver
    payment_phase refund-interrupted
    stripe_proof reclaim_refund
    # Exercise recognition of existing effects after Stripe's replay window.
    psql -Xq -v ON_ERROR_STOP=1 -c "UPDATE provider_payment.outbox
        SET first_attempt_at=clock_timestamp()-interval '25 hours'
        WHERE operation='refund' AND payload->>'payment_reference'='pi_Recover'"
    deliver
    payment_phase settled
    stripe_proof verify
)

stripe_refund_key=$(psql -XAtq -v ON_ERROR_STOP=1 -c "SELECT id FROM provider_payment.outbox
    WHERE operation='refund' AND payload->>'payment_reference'='pi_Recover'")
stripe_capture_key=$(psql -XAtq -v ON_ERROR_STOP=1 -c "SELECT id FROM provider_payment.outbox
    WHERE operation='capture' AND payload->>'payment_reference'='pi_Recover'")
[ "$(grep -Fxc "authorize-post $MARKET_STRIPE_AUTHORIZATION_KEY" "$work/stripe-requests")" -eq 2 ]
[ "$(grep -Fxc "authorize-effect $MARKET_STRIPE_AUTHORIZATION_KEY" "$work/stripe-requests")" -eq 1 ]
grep -Fxq "authorize-search $MARKET_STRIPE_AUTHORIZATION_KEY" "$work/stripe-requests"
[ "$(grep -c '^capture-post ' "$work/stripe-requests")" -eq 1 ]
[ "$(grep -c '^refund-post ' "$work/stripe-requests")" -eq 1 ]
grep -Fxq "capture-post $stripe_capture_key" "$work/stripe-requests"
grep -Fxq "refund-post $stripe_refund_key" "$work/stripe-requests"
grep -Fxq "refund-get $stripe_refund_key" "$work/stripe-requests"
[ "$(grep -c '^intent-get pi_Recover$' "$work/stripe-requests")" -eq 5 ]
psql -Xq -v ON_ERROR_STOP=1 -f native/providers/checks/stripe.sql
echo 'Verified Stripe authorization, capture, refund and interrupted settlement on loopback'

# A second cart never reaches placement. Start a clean provider with its own
# PaymentIntent so prior capture and refund evidence remains independent.
kill "$mock_pid"
wait "$mock_pid" 2>/dev/null || true
mock_pid=
payment_phase stripe-abandon
abandoned_fixture() {
    psql -XAtq -v ON_ERROR_STOP=1 -c "SELECT $1 FROM provider_payment.outbox
        WHERE operation='authorize' AND state='pending'"
}
MARKET_STRIPE_ORDER=$(abandoned_fixture order_id)
MARKET_STRIPE_COLLECTION=$(abandoned_fixture collection_id)
MARKET_STRIPE_AUTHORIZATION_KEY=$(abandoned_fixture id)
PGPASSWORD= MARKET_MOCK_PORT="$mock_port" MARKET_STRIPE_TENANT="$MARKET_STRIPE_TENANT" \
    MARKET_STRIPE_REFERENCE=pi_Abandon "$work/stripe-receiver" >"$work/void-requests" &
mock_pid=$!
curl -fs --retry 6 --retry-connrefused --retry-delay 1 --max-time 3 "$mock_base/ready" >/dev/null
kill -0 "$mock_pid"
(
    export MARKET_PROVIDER_TEST=true MARKET_PAYMENT_PROVIDER_KIND=stripe
    export MARKET_PAYMENT_PROVIDER_URL="$mock_base" MARKET_PAYMENT_PROVIDER_TOKEN=fixture-stripe
    deliver
    stripe_proof void_request
    deliver
    stripe_proof void_unknown
    deliver
    stripe_proof void_confirmed
)
void_key=$(psql -XAtq -v ON_ERROR_STOP=1 -c "SELECT id FROM provider_payment.outbox WHERE operation='void'")
[ "$(grep -Fxc "void-post $void_key" "$work/void-requests")" -eq 1 ]
[ "$(grep -Fxc 'intent-get pi_Abandon' "$work/void-requests")" -eq 2 ]
echo 'Verified abandoned authorization cancellation after a lost response on loopback'
