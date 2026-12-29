# Sourced at the end of the disposable native trial, after provider checks.
commerce_blood build storefront.recovery.main --release -o "$work/recover"
(
    recovery_password=$(openssl rand -hex 24)
    psql -Xq -v ON_ERROR_STOP=1 <<SQL
CREATE ROLE recovery_operator LOGIN PASSWORD '$recovery_password';
GRANT USAGE ON SCHEMA place_order TO recovery_operator;
GRANT EXECUTE ON FUNCTION place_order.recovery_state(text,text,text,bigint),
    place_order.claim(text,text,text,bigint),
    place_order.finish_recovery(text,text,text,bigint,uuid) TO recovery_operator;
SQL
    recovery_fixture() {
        psql -XqAt -F ' ' -v ON_ERROR_STOP=1 -v reference="$1" <<'SQL'
SELECT e.tenant, e.actor, e.cart_id, e.revision
FROM place_order.execution e JOIN provider_payment.outbox q
    ON (e.tenant,e.cart_id) = (q.tenant,q.order_id)
WHERE q.operation = 'capture' AND q.payload->>'payment_reference' = :'reference';
SQL
    }
    run_recovery() {
        PGPASSWORD= MARKET_RECOVERY_URL="postgresql://recovery_operator:$recovery_password@127.0.0.1:$PGPORT/postgres?sslmode=disable" \
        MARKET_RECOVERY_TENANT="$tenant" MARKET_RECOVERY_ACTOR="$actor" MARKET_RECOVERY_CART="$cart" \
        MARKET_RECOVERY_REVISION="$revision" "$work/recover"
    }
    read -r tenant actor cart revision <<EOF_CASE
$(recovery_fixture retry)
EOF_CASE
    [ "$(run_recovery)" = reconcile-payment ]
    read -r tenant actor cart revision <<EOF_CASE
$(recovery_fixture decline)
EOF_CASE
    [ "$(run_recovery)" = compensated ]
    [ "$(run_recovery)" = unavailable ]
    psql -Xq -v ON_ERROR_STOP=1 -f native/workflow/operator.sql
)
echo 'Verified operator recovery, unresolved payment deferral and stale replay'
